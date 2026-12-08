import Foundation
import KoeCore

/// One recording: its audio source, the transcript as it settles, the tools still open on it and its folder.
/// It outlives the session in the pill: once copied it keeps transcribing until the last words settle.
@MainActor
final class Take {
    var session = Session()
    var transcript = LiveTranscript()
    var ledger = AnnotationLedger()
    var folder: SessionFolder
    let source: any AudioSource
    var transcription: Task<Void, Never>?
    /// Checks for a voice command while the session records: the pause after one is only seen as time passes.
    var listening: Task<Void, Never>?
    /// The voice command that ended the session.
    var command: VoiceCommand?
    var transcriptDone = false
    var failure: (any Error)?
    var delivered: Session?
    var cancelled = false
    /// Finished before the model heard anything: copied as soon as the transcript settles.
    var awaitingWords = false
    /// The model never settled within `settleLimit`, so silence in the transcript proves nothing.
    var gaveUp = false
    /// When finishing began (system uptime), and whether the wait for the last words has begun and is over.
    var stoppedAt: TimeInterval?
    var finalWaitStarted = false, finalWaitOver = false

    init(source: any AudioSource, root: URL) {
        self.source = source
        folder = SessionFolder(url: root.appending(
            path: SessionFolder.name(startedAt: session.startedAt, id: session.id), directoryHint: .isDirectory
        ))
    }

    var audioURL: URL { folder.url.appending(path: SessionArchive.audioName) }

    /// The session as it stands: every word heard so far, the model's latest guess included. When the model failed
    /// and heard nothing, the recording itself is attached so nothing you said is lost.
    func snapshot() -> Session {
        var session = session
        session.words = TranscriptCleanup.apply(words: transcript.words, pending: transcript.pending, levels: source.levels)
        session.words = session.beforeCommand(session.words)
        session.annotations = ledger.annotations
        if failure != nil, session.words.isEmpty {
            session.annotations.append(Annotation(
                time: 0, kind: .file(Asset(url: audioURL, kind: .file)),
                note: "Koe couldn't transcribe this, so the recording is attached."
            ))
        }
        return session
    }
}
