import AppKit
import KoeCore
import os
import SwiftUI

/// Runs the tools you use while talking: a comment pinned on anything, a screenshot of a region or window, a clip of a
/// region you review slowed down, and files dropped on the pill. The pill asks what to do while one is open, and a
/// note is what you say, never typed. Each is stamped with the session's audio time at the moment you
/// start it, and starts a session when none is running.
@MainActor
final class ToolCoordinator {
    let sessions: SessionController
    let permissions: PermissionCenter
    /// Starts a session when none runs (or opens setup when it can't) and says whether one is running now.
    let ensureSession: () -> Bool
    let presentSetup: () -> Void
    private var overlay: [ToolPanel] = []
    /// A screenshot's freeze is under way: its overlay isn't up yet, but a second press must not start another.
    var freezing = false
    /// Comments being saved right now, which the session doesn't list yet.
    var savingComments = 0
    /// The comment left with ⌘⇧-click that is being said: no overlay, the screen stays yours.
    var quick: QuickComment?
    /// Where the ⌘⇧-clicks before the open one pinned, in Quartz space; a plain click elsewhere forgets them.
    var quickTrail: [CGPoint] = []
    var quickLeaving: ToolPanel?
    /// What the pill asks while a tool is open.
    let status = ToolStatus()
    /// The setting: hold the screen still while you pick. Off, the screen keeps moving under the picker.
    var freezesScreen: () -> Bool = { true }
    private lazy var clips = ClipTool(sessions: sessions, status: status, pickRegion: { [weak self] preset, done in
        guard let self else { return done(nil) }
        pickClipRegion(preset: preset, done: done)
    })
    static let log = Logger(subsystem: "studio.overclock.koe", category: "tools")

    /// Where a screenshot taken outside a session gets a folder of its own, as a session with nothing said.
    var sessionsRoot = SessionController.defaultRoot
    /// A screenshot taken outside a session opened its picker, so the pill shows to say what to do.
    var onShotOpened: (() -> Void)?
    /// A screenshot taken outside a session is saved in its folder, or nil when it was cancelled or failed.
    var onShot: ((_ shot: (session: Session, folder: URL)?) -> Void)?

    /// Replaces the live screen capture for `--backdrop`, so captures of Koe show a known image, not your screen.
    var backdrop: CGImage?
    /// Stands in for every recorded clip with `--clip-file`, so the review can be tried and captured without
    /// recording the screen.
    var clipFile: URL? {
        get { clips.clipFile }
        set { clips.clipFile = newValue }
    }

    init(sessions: SessionController, permissions: PermissionCenter, ensureSession: @escaping () -> Bool,
         presentSetup: @escaping () -> Void) {
        self.sessions = sessions
        self.permissions = permissions
        self.ensureSession = ensureSession
        self.presentSetup = presentSetup
    }

    var isBusy: Bool { freezing || quick != nil || !overlay.isEmpty || clips.isBusy }
    var isRecordingClip: Bool { clips.isRecording }

    // MARK: Screenshot

    /// Freezes the screen to pin a comment on whatever you click: the window there, or the area around the spot,
    /// with a pin on it. What you say next is the comment, until you add it.
    func comment(at spot: CGPoint? = nil, note: String? = nil, talk: AudioTime? = nil, holds: Bool = true) {
        screenshot(note: note, talk: talk, holds: holds, purpose: .comment, spot: spot)
    }

    func screenshot(preset: CGRect? = nil, note: String? = nil, talk: AudioTime? = nil, holds: Bool = true,
                    purpose: RegionPicker.Purpose = .screenshot, spot: CGPoint? = nil) {
        guard !isBusy else { return }
        permissions.refresh()
        guard backdrop != nil || permissions.checklist.status(of: .screenRecording) == .granted else {
            presentSetup()
            return
        }
        guard ensureSession(), let ticket = sessions.openTicket() else { return }
        freezing = true
        Task { [self] in
            let freeze: Freeze
            do {
                freeze = try await self.freeze()
            } catch {
                freezing = false
                Self.log.error("Freeze failed: \(error.localizedDescription, privacy: .public)")
                sessions.post(notice: error.localizedDescription)
                sessions.close(ticket, with: nil)
                return
            }
            freezing = false
            let before = commentsSoFar
            let picker = RegionPicker(freeze: freeze, purpose: purpose, commentsBefore: before)
            let voice = VoiceNote { [sessions] in sessions.currentTime }
            follow(picker, voice: voice, ticket: ticket)
            showOverlay(for: picker)
            if let preset { picker.preset(preset, note: note) }
            if let spot { picker.preset(click: spot, note: note) }
            if preset != nil || spot != nil, !holds {
                if let talk {
                    if !voice.isListening { voice.begin() }
                    try? await Task.sleep(for: .seconds(talk))
                } else {
                    try? await Task.sleep(for: .milliseconds(600))
                }
                picker.submit(voice: voice.span())
            }
        }
    }

    /// Saves what the picker picks on its ticket. Each comment made in one go closes its own and opens the next.
    func follow(_ picker: RegionPicker, voice: VoiceNote, ticket: AnnotationLedger.Ticket) {
        let pending = Pending(ticket)
        prompt(picker, voice: voice)
        picker.onCommit = { [weak self] choice in
            guard let self else { return }
            var choice = choice
            choice.voice = voice.span()
            save(choice, ticket: pending.ticket)
            voice.reset()
            if let next = sessions.openTicket() { pending.ticket = next } else { picker.cancel() }
        }
        picker.onFinish = { [weak self] choice in
            self?.status.clear()
            self?.closeOverlay()
            self?.save(choice, ticket: pending.ticket)
        }
    }

    func freeze() async throws -> Freeze {
        if let backdrop { return Freeze.backdrop(backdrop) }
        var freeze = try await ScreenFreezer.freeze()
        freeze.isLive = !freezesScreen()
        return freeze
    }

    /// The screen a choice is cut from: the frozen one, or the screen as it is now when it wasn't held still.
    private func picture(for choice: RegionChoice, live: Bool) async -> FrozenScreen {
        guard live, let fresh = try? await ScreenFreezer.freeze() else { return choice.screen }
        return fresh.screens.first { $0.screen == choice.screen.screen } ?? choice.screen
    }

    func showOverlay(for picker: RegionPicker) {
        overlay = picker.freeze.screens.indices.map { index in
            let panel = ToolPanel(frame: picker.freeze.screens[index].screen.frame, level: .screenSaver)
            panel.host(RegionPickerView(picker: picker, index: index))
            panel.onCancel = { picker.cancel() }
            panel.onSubmit = { [weak self] in self?.status.onConfirm?() }
            return panel
        }
        let underMouse = picker.freeze.screens.firstIndex { NSMouseInRect(NSEvent.mouseLocation, $0.screen.frame, false) } ?? 0
        for (index, panel) in overlay.enumerated() where index != underMouse { panel.orderFrontRegardless() }
        overlay[safe: underMouse]?.present()
    }

    func closeOverlay() {
        overlay.forEach { $0.close() }
        overlay = []
    }

    private func save(_ choice: RegionChoice?, ticket: AnnotationLedger.Ticket) {
        guard let choice else {
            sessions.close(ticket, with: nil)
            return
        }
        let note = choice.note
        let voice = choice.voice
        let source = choice.source
        let counted = choice.pin != nil
        if counted { savingComments += 1 }
        Task {
            defer { if counted { savingComments -= 1 } }
            guard let crop = await cut(choice), let url = try? sessions.screenshotURL() else {
                sessions.close(ticket, with: nil)
                return
            }
            do {
                try await Task.detached { try PNG.write(crop, to: url) }.value
                sessions.close(ticket, with: Annotation(time: ticket.time, kind: .screenshot(Asset(url: url)),
                                                        note: note, source: source, voice: voice,
                                                        comment: choice.pin != nil,
                                                        pin: choice.pin.flatMap {
                                                            PinMark.place(of: $0, in: choice.region, number: choice.number)
                                                        }))
            } catch {
                sessions.post(notice: "Koe couldn't save the screenshot.")
                sessions.close(ticket, with: nil)
            }
        }
    }

    /// The picture of a choice, cut from its screen, with the comment's pin drawn on when it has one.
    func cut(_ choice: RegionChoice) async -> CGImage? {
        let screen = await picture(for: choice, live: choice.live)
        guard let pixels = ScreenGeometry.pixelRect(
                  of: choice.region, screenSize: screen.frame.size,
                  imageSize: CGSize(width: screen.image.width, height: screen.image.height)
              ),
              let cut = screen.image.cropping(to: pixels)
        else { return nil }
        let scale = CGFloat(screen.image.width) / max(1, screen.frame.width)
        return choice.pin
            .flatMap { PinMark.location(of: $0, in: choice.region, scale: scale) }
            .flatMap { PinMark.draw(on: cut, at: $0, radius: 9 * scale, number: choice.number) } ?? cut
    }

    // MARK: Clip

    /// Picks a region to record, or stops the clip that is recording.
    func clip(preset: ClipScript? = nil) {
        if clips.isRecording {
            clips.stopRecording()
            return
        }
        guard !isBusy else { return }
        permissions.refresh()
        guard clipFile != nil || backdrop != nil || permissions.checklist.status(of: .screenRecording) == .granted else {
            presentSetup()
            return
        }
        guard ensureSession(), let ticket = sessions.openTicket() else { return }
        clips.begin(ticket: ticket, preset: preset)
    }

    /// Freezes the screen for you to pick the region a clip records, and hands it on, or nil when you cancel.
    private func pickClipRegion(preset: CGRect?, done: @escaping (RegionChoice?) -> Void) {
        Task { [self] in
            let freeze: Freeze
            do {
                freeze = try await self.freeze()
            } catch {
                sessions.post(notice: error.localizedDescription)
                done(nil)
                return
            }
            let picker = RegionPicker(freeze: freeze, purpose: .clip)
            status.prompt = ToolPrompt(stage: .picking, icon: .video, title: "Drag over what to record, or click a window",
                                       detail: nil, confirm: "Record", canTalk: false)
            status.onCancel = { picker.cancel() }
            picker.onHover = { [weak self] label in self?.status.prompt?.detail = label }
            picker.onFinish = { choice in
                self.status.clear()
                self.closeOverlay()
                done(choice)
            }
            if let preset {
                status.clear()
                picker.preset(preset, note: nil)
            } else {
                showOverlay(for: picker)
            }
        }
    }
}

extension ToolCoordinator {
    /// Closes every tool open on a session you discarded; what they would have added goes with it.
    func sessionCancelled() {
        overlay.first?.onCancel?()
        if quick != nil { status.onCancel?() }
        status.clear()
        closeOverlay()
        clips.discard()
    }

    /// The session is finishing: nothing waits for another click. What is picked is attached with what you said,
    /// a clip still recording stops, and a clip in review attaches with the frames picked so far.
    func sessionStopping() {
        if let confirm = status.onConfirm {
            confirm()
        } else if !overlay.isEmpty {
            overlay.first?.onCancel?()
        }
        clips.sessionStopping()
    }

    // MARK: Drop

    /// Files dropped on the pill, copied into the session's folder so the bundle still has them if the originals move.
    func drop(_ urls: [URL]) {
        guard !urls.isEmpty, ensureSession() else { return }
        for url in urls {
            guard let ticket = sessions.openTicket() else { return }
            guard let copy = try? sessions.fileURL(named: url.lastPathComponent) else {
                sessions.close(ticket, with: nil)
                continue
            }
            Task {
                do {
                    try await Task.detached { try FileManager.default.copyItem(at: url, to: copy) }.value
                    sessions.close(ticket, with: Annotation(time: ticket.time, kind: .file(Asset(url: copy))))
                } catch {
                    Self.log.error("Copy failed: \(error.localizedDescription, privacy: .public)")
                    sessions.post(notice: "Koe couldn't attach \(url.lastPathComponent).")
                    sessions.close(ticket, with: nil)
                }
            }
        }
    }
}

/// The ticket the open comment or screenshot closes: each comment made in one go takes the next.
@MainActor
private final class Pending {
    var ticket: AnnotationLedger.Ticket
    init(_ ticket: AnnotationLedger.Ticket) { self.ticket = ticket }
}

extension Freeze {
    /// One screen showing `image`, for `--backdrop`, with the stand-in windows of `--backdrop-windows` on it.
    @MainActor
    static func backdrop(_ image: CGImage) -> Freeze {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.screens[0]
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let frame = ScreenGeometry.flip(screen.frame, mainScreenHeight: mainHeight)
        let windows = WindowInfo.list(Launch.value(after: "--backdrop-windows") ?? "").map {
            WindowInfo(app: $0.app, frame: $0.frame.offsetBy(dx: frame.minX, dy: frame.minY))
        }
        return Freeze(
            screens: [FrozenScreen(screen: screen, image: image, frame: frame)],
            windows: windows, frontApp: "Acme Studio"
        )
    }
}

extension ToolCoordinator {
    /// Keeps the pill in step with the picker: what to do while picking, then attach, or listen for a comment.
    private func prompt(_ picker: RegionPicker, voice: VoiceNote) {
        let comment = picker.purpose == .comment
        let picking = ToolPrompt(
            stage: .picking, icon: comment ? .comment : .screenCapture,
            title: comment ? "Click anything to comment on it" : "Drag over a region, or click a window",
            detail: nil, confirm: comment ? "Add comment" : "Attach", canTalk: false
        )
        status.prompt = picking
        status.onCancel = { picker.cancel() }
        status.onConfirm = nil
        status.onTalk = nil
        picker.onHover = { [weak self] label in self?.status.prompt?.detail = label }
        picker.onClickAttach = { [weak self] in self?.status.onConfirm?() }
        // A screenshot listens from the press, so what you say while dragging is its note. A comment listens once
        // you click, as before.
        let pickingAloud = ToolPrompt(
            stage: .listening, icon: .screenCapture, title: "Talk about it as you pick",
            detail: nil, confirm: "Attach", canTalk: false
        )
        let choosing: () -> Void = { [weak self] in
            guard let self else { return }
            let detail = status.prompt?.detail
            status.prompt = voice.isListening ? pickingAloud : picking
            status.prompt?.detail = detail
            status.onConfirm = nil
        }
        picker.onPress = comment ? nil : {
            voice.begin()
            if picker.stage == .choosing { choosing() }
        }
        picker.onPressEnded = comment ? nil : { picked in
            guard !picked else { return }
            voice.reset()
            choosing()
        }
        picker.onChoosing = choosing
        picker.onPicked = { [weak self] in
            guard let self else { return }
            status.onConfirm = { picker.submit(voice: voice.span()) }
            status.onTalk = { [weak self] in
                voice.begin()
                self?.status.prompt?.stage = .listening
                self?.status.prompt?.title = Self.title(comment: comment, listening: true, number: picker.commentNumber)
            }
            // Whatever you pick, what you say next is about it: it listens the moment you pick.
            voice.begin()
            status.prompt = ToolPrompt(
                stage: voice.isListening ? .listening : .confirming, icon: comment ? .comment : .screenCapture,
                title: Self.title(comment: comment, listening: voice.isListening, number: picker.commentNumber),
                detail: picker.sourceLabel,
                confirm: comment ? "Add comment" : "Attach"
            )
        }
    }

    private static func title(comment: Bool, listening: Bool, number: Int) -> String {
        if comment { return "Say comment \(number)" }
        return listening ? "Talk about it, or just attach" : "Attach this screenshot?"
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
