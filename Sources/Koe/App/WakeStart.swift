import AVFoundation
import KoeCore

/// Starting a session by saying "Hey Koe": standby keeps the microphone open between sessions while the switch is on
/// and the plan allows it, and a match starts a session from the audio after the phrase.
extension AppDelegate {
    /// `--wake-file <path>`: plays a recording into standby instead of the microphone, for the sandbox.
    static let wakeFile = Launch.value(after: "--wake-file").map { URL(fileURLWithPath: $0) }

    func makeWakeListener() -> WakeListener {
        WakeListener(
            read: { [transcriber] in await transcriber.words(in: $0) },
            audio: { MicrophoneTap.shared.samples(from: $0, to: $1) },
            heard: { [weak self] in self?.wakePhraseHeard(at: $0) }
        )
    }

    var wakePlan: WakePlan {
        WakePlan.decide(
            enabled: library.settings.wakePhrase, sessionOpen: sessions.phase.isActive,
            microphone: Self.wakeFile == nil ? permissions.checklist.status(of: .microphone) : .granted,
            bluetooth: false, route: transcriber.currentRoute
        )
    }

    /// Opens or closes standby to match the plan. Called on every change the plan reads.
    func followWake() {
        let plan = wakePlan
        if !plan.isListening { wakeListener.reset() }
        // Through a session standby stays open, so the engine runs on and the next start needs no device restart.
        let standby = plan.isListening || plan == .session && wakeStandby
        guard standby != wakeStandby else { return }
        wakeStandby = standby
        // The recording takes the microphone's place before standby asks for the engine.
        if standby, let file = Self.wakeFile, !MicrophoneTap.shared.isFed {
            do {
                try MicrophoneTap.shared.feed(file)
            } catch {
                FileHandle.standardError.write(Data("Could not play \(file.path): \(error.localizedDescription)\n".utf8))
            }
        }
        let listener = wakeListener
        let hear: @Sendable ([Float], AudioTime) -> Void = { listener.hear($0, at: $1) }
        MicrophoneSource.standby(standby ? hear : nil)
    }

    private func wakePhraseHeard(at end: AudioTime) {
        guard wakePlan.isListening else { return }
        LatencyLog.shared.mark(.startPressed)
        if Launch.has("--print-session") { FileHandle.standardOutput.write(Data("Wake phrase heard\n".utf8)) }
        sessions.start(from: MicrophoneSource(preroll: end))
    }
}
