import Foundation
import KoeCore
import os

/// Runs one dictation session at a time. Recording starts the moment you ask: the microphone opens at once and the
/// model catches up on what it missed. Finishing waits for the last words within the 50 ms budget, copies what has been
/// heard, and refines the copy if they settle later.
@MainActor
@Observable
final class SessionController {
    private(set) var phase: RecorderPhase = .idle {
        didSet {
            guard phase != oldValue else { return }
            Self.log.info("Session phase: \(String(describing: self.phase), privacy: .public)")
            onPhaseChange?(phase)
        }
    }
    /// What this session holds so far: comments, screenshots, clips and files, in the order you added them.
    private(set) var attachments: [Annotation] = []
    var annotationCount: Int { attachments.count }
    /// What the pill says for a few seconds instead of the waveform: a copy, a discard, a capture that failed.
    private(set) var notice: PillNotice?
    @ObservationIgnored private var noticeDismissal: Task<Void, Never>?

    @ObservationIgnored private static let log = Logger(subsystem: "studio.overclock.koe", category: "session")
    @ObservationIgnored var onPhaseChange: ((RecorderPhase) -> Void)?
    /// The session ended before the model had any words; they are copied once they arrive.
    @ObservationIgnored var onCopyPending: (() -> Void)?
    /// A notice that came after the session ended, such as nothing heard once the model settled.
    @ObservationIgnored var onLateNotice: (() -> Void)?
    /// A session that ended, with the folder its files are in and the voice command that ended it, if one did.
    @ObservationIgnored var onFinish: ((Session, URL, VoiceCommand?) -> Void)?
    /// The voice commands that end a session; one left out is ordinary speech.
    @ObservationIgnored var voiceCommands: () -> Set<VoiceCommand> = { [] }
    /// A voice command was heard and is about to act.
    @ObservationIgnored var onVoiceCommand: ((VoiceCommand) -> Void)?
    /// The same session once its last words settled, when they differ from what was copied.
    @ObservationIgnored var onRefine: ((Session, URL) -> Void)?
    /// A session you discarded, so its open tools close.
    @ObservationIgnored var onCancel: (() -> Void)?

    @ObservationIgnored private let transcriber: any Transcriber
    @ObservationIgnored private let makeSource: () -> any AudioSource
    @ObservationIgnored private var take: Take?
    @ObservationIgnored private let archive: SessionArchive
    @ObservationIgnored private var dismissal: Task<Void, Never>?

    /// How long a failure stays in the pill before it goes away by itself.
    @ObservationIgnored var failureDisplay: Duration = .seconds(6)
    /// How long a finished session waits for the model's words before it is copied with what there is.
    @ObservationIgnored var settleLimit: Duration = .seconds(10)

    init(transcriber: any Transcriber, sessionsRoot: URL = SessionController.defaultRoot,
         makeSource: @escaping () -> any AudioSource) {
        self.transcriber = transcriber
        archive = SessionArchive(root: sessionsRoot)
        self.makeSource = makeSource
    }

    /// `~/Library/Application Support/Koe/Sessions`: one folder per session for its audio, screenshots and files.
    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Koe/Sessions", directoryHint: .isDirectory)
    }

    /// Seconds of the session's audio, pauses left out: what the clock shows and every annotation is stamped with.
    var currentTime: AudioTime { take?.source.currentTime ?? 0 }

    /// How loud the microphone is right now, 0...1. Read by the pill's waveform on each frame.
    var level: Float { phase == .recording ? take?.source.level ?? 0 : 0 }

    func toggle() {
        switch phase.toggleIntent {
        case .start: start()
        case .stop: finish()
        case .ignore: break
        }
    }

    /// Starts a session, from `source` when given (a voice start's, holding what you said after the phrase).
    func start(from source: (any AudioSource)? = nil) {
        guard !phase.isActive else { return }
        dismissal?.cancel()
        // A new session goes straight to its waveform, whatever the last one left in the pill.
        noticeDismissal?.cancel()
        notice = nil
        let take = Take(source: source ?? makeSource(), root: archive.root)
        do {
            try FileManager.default.createDirectory(at: take.folder.url, withIntermediateDirectories: true)
            try take.source.start(recordingTo: take.audioURL)
        } catch {
            try? FileManager.default.removeItem(at: take.folder.url)
            fail(error)
            return
        }
        self.take = take
        attachments = []
        phase = .recording
        saveDraft(take)
        listenForCommands(take)
        let events = transcriber.transcribe(take.source)
        take.transcription = Task { [weak self] in
            var failure: (any Error)?
            do {
                for try await event in events {
                    if case .update(let update) = event {
                        take.transcript.apply(update)
                        self?.checkForCommand(take)
                    }
                }
            } catch {
                failure = error
            }
            self?.transcriptEnded(take, failure: failure)
        }
    }

    func pause() {
        guard phase == .recording, let take else { return }
        take.source.pause()
        phase = .paused
    }

    func resume() {
        guard phase == .paused, let take else { return }
        take.source.resume()
        phase = .recording
    }

    /// Stops recording and copies. Waits briefly for the last words, and longer only for a tool still open or for
    /// the very first words.
    func finish() {
        guard phase.isOpen, let take else { return }
        phase = .finishing
        take.stoppedAt = ProcessInfo.processInfo.systemUptime
        take.listening?.cancel()
        take.source.stop()
        deliverIfReady()
    }

    /// Stops recording and throws the session away: nothing is copied and its folder goes.
    func cancel() {
        guard phase.isActive, let take else { return }
        take.cancelled = true
        take.listening?.cancel()
        take.source.stop()
        take.transcription?.cancel()
        try? FileManager.default.removeItem(at: take.folder.url)
        self.take = nil
        attachments = []
        // The notice goes up before the phase changes, so the pill stays to show it.
        post(PillNotice(kind: .neutral, title: "Recording thrown away", detail: "Nothing was copied or kept",
                        icon: .trash))
        onCancel?()
        phase = .idle
    }

    /// What you said inside `span`, as far as the model has heard it.
    func spoken(in span: VoiceSpan) -> String {
        take?.transcript.text(in: span) ?? ""
    }

    /// Stamps the moment a tool starts with the session's audio time. Nil when no session is open.
    func openTicket() -> AnnotationLedger.Ticket? {
        guard phase.isOpen, let take else { return nil }
        return take.ledger.open(at: currentTime)
    }

    /// Hands back a tool's annotation, or nil when you cancelled it. A session that stopped meanwhile is copied now.
    func close(_ ticket: AnnotationLedger.Ticket, with annotation: Annotation?) {
        guard let take, take.ledger.close(ticket, with: annotation) else { return }
        annotationClosed(take)
    }

    /// Hands back a clip and the frames picked from it, each stamped some seconds after the ticket's time.
    func close(_ ticket: AnnotationLedger.Ticket, with annotations: [(annotation: Annotation, after: AudioTime)]) {
        guard let take, take.ledger.close(ticket, with: annotations) else { return }
        annotationClosed(take)
    }

    /// Takes an attachment out of the session, as from the pill's list, and deletes the file Koe kept for it.
    func remove(_ id: UUID) {
        guard let take, let annotation = take.ledger.annotations.first(where: { $0.id == id }),
              take.ledger.remove(id) else { return }
        if let url = annotation.asset?.url, url.path.hasPrefix(take.folder.url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        attachments = take.ledger.annotations
        saveDraft(take)
    }

    private func annotationClosed(_ take: Take) {
        attachments = take.ledger.annotations
        saveDraft(take)
        deliverIfReady()
    }

    func post(notice: String) {
        post(PillNotice(kind: .neutral, title: notice))
    }

    func post(_ notice: PillNotice) {
        self.notice = notice
        noticeDismissal?.cancel()
        noticeDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func dismissFailure() {
        dismissal?.cancel()
        if case .failed = phase { phase = .idle }
    }

    private func transcriptEnded(_ take: Take, failure: (any Error)?) {
        take.transcriptDone = true
        if let failure, !(failure is CancellationError) {
            take.failure = failure
            Self.log.error("Transcription stopped: \(failure.localizedDescription, privacy: .public)")
        }
        guard !take.cancelled else { return }
        if take.awaitingWords, take.delivered == nil {
            deliver(take)
            return
        }
        if let delivered = take.delivered {
            let settled = take.snapshot()
            if settled.words != delivered.words || settled.annotations != delivered.annotations {
                onRefine?(settled, take.folder.url)
            }
            return
        }
        guard take === self.take else { return }
        if phase.isOpen {
            // The audio ended by itself (a played file ran out): that finishes the session. A model that failed
            // leaves the recording running; the audio is attached when you finish.
            if take.failure == nil { finish() }
        } else {
            deliverIfReady()
        }
    }

    private func deliverIfReady() {
        guard phase == .finishing, let take else { return }
        let decision = Delivery.decide(openTools: take.ledger.openCount,
                                       hasContent: !take.transcript.isEmpty || !take.ledger.annotations.isEmpty,
                                       transcriptDone: take.transcriptDone,
                                       waitedForWords: take.finalWaitOver)
        switch decision {
        case .wait:
            return
        case .waitForWords:
            waitForLastWords(on: take)
        case .deliver:
            self.take = nil
            // The notice goes up before the phase changes, so the pill stays to show it.
            deliver(take)
            phase = .idle
        case .whenSettled:
            // Never hold the pill for the model: the session ends now and is copied once its words arrive.
            take.awaitingWords = true
            self.take = nil
            // The notice goes up before the phase changes, so the pill goes straight to it.
            onCopyPending?()
            phase = .idle
            giveUpWaiting(on: take)
        }
    }

    private func deliver(_ take: Take) {
        let session = take.snapshot()
        if session.words.isEmpty, session.annotations.isEmpty {
            take.transcription?.cancel()
            if take.command != nil {
                try? FileManager.default.removeItem(at: take.folder.url)
                post(PillNotice(kind: .neutral, title: "Nothing to copy",
                                detail: "You said the command and nothing before it"))
                if take.awaitingWords { onLateNotice?() }
                return
            }
            switch EmptyEnding.decide(modelSettled: !take.gaveUp, modelFailed: take.failure != nil) {
            case .discard:
                try? FileManager.default.removeItem(at: take.folder.url)
                post(PillNotice(kind: .neutral, title: "We couldn't hear you",
                                detail: "Check your microphone and try again", icon: .muted))
            case .keep:
                saveDraft(take)
                post(PillNotice(kind: .neutral, title: "Recording kept", detail: "Koe transcribes it the next time it opens"))
            }
            if take.awaitingWords { onLateNotice?() }
        } else {
            take.delivered = session
            onFinish?(session, take.folder.url, take.command)
        }
    }

    private func saveDraft(_ take: Take) {
        var draft = take.session
        draft.annotations = take.ledger.annotations
        try? archive.saveDraft(draft, in: take.folder.url)
    }

    private func fail(_ error: any Error) {
        Self.log.error("Could not start: \(error.localizedDescription, privacy: .public)")
        phase = .failed(error.localizedDescription)
        let display = failureDisplay
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: display)
            guard !Task.isCancelled else { return }
            self?.dismissFailure()
        }
    }
}

extension SessionController {
    func clipURL() throws -> URL {
        try reserveFile { $0.nextClip() }
    }

    func frameURL(_ index: Int, of clip: URL) throws -> URL {
        try reserveFile { $0.frame(index, of: clip) }
    }

    /// Where the session's next screenshot goes; the folder exists once this returns.
    func screenshotURL() throws -> URL {
        try reserveFile { $0.nextScreenshot() }
    }

    /// Where a dropped file is copied to, keeping its name.
    func fileURL(named name: String) throws -> URL {
        try reserveFile { $0.reserve(name) }
    }

    private func reserveFile(_ pick: (inout SessionFolder) -> URL) throws -> URL {
        guard let take else { throw CocoaError(.fileNoSuchFile) }
        let url = pick(&take.folder)
        try FileManager.default.createDirectory(at: take.folder.attachments, withIntermediateDirectories: true)
        return url
    }
}

private extension SessionController {
    func listenForCommands(_ take: Take) {
        take.listening = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, take === self.take else { return }
                checkForCommand(take)
            }
        }
    }

    /// Acts on a voice command said as the last words and followed by a pause. Not while a tool is open, as what you
    /// say then is the tool's note.
    func checkForCommand(_ take: Take) {
        guard phase == .recording, take === self.take, take.ledger.openCount == 0 else { return }
        let enabled = voiceCommands()
        let window = VoiceCommand.window
        let tail = Array((take.transcript.words.suffix(window) + take.transcript.pending.suffix(window)).suffix(window))
        guard !enabled.isEmpty, let match = VoiceCommand.heard(tail, levels: take.source.levels, enabled: enabled) else { return }
        take.command = match.command
        take.session.endWithCommand(at: match.start)
        onVoiceCommand?(match.command)
        guard match.command != .discard else { return cancel() }
        finish()
        // After the clock starts, so the disk write isn't in the 50 ms; recovery needs `commandAt` if Koe quits now.
        if take.delivered == nil, FileManager.default.fileExists(atPath: take.folder.url.path) { saveDraft(take) }
    }

    /// Waits once for the last words, for what is left of the budget; then the copy is made and refined later.
    func waitForLastWords(on take: Take) {
        guard !take.finalWaitStarted else { return }
        take.finalWaitStarted = true
        let elapsed = take.stoppedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        let wait = Duration.seconds(Delivery.lastWordsWait(after: elapsed))
        Task { [weak self] in
            try? await Task.sleep(for: wait, tolerance: .zero)
            take.finalWaitOver = true
            guard let self, take === self.take else { return }
            deliverIfReady()
        }
    }

    /// A model that never settles still gets the session copied, with the words it has, after `settleLimit`.
    func giveUpWaiting(on take: Take) {
        let limit = settleLimit
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, take.delivered == nil, !take.cancelled, !take.transcriptDone else { return }
            Self.log.error("The model did not settle; copying what it has")
            take.transcription?.cancel()
            take.gaveUp = true
            take.transcriptDone = true
            deliver(take)
            // The cancelled transcription ends after this; it must not deliver the session a second time.
            take.awaitingWords = false
        }
    }
}
