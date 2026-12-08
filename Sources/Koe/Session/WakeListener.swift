import Foundation
import KoeCore
import os

/// Listens to standby audio for "Hey Koe": `WakeGate` picks the utterances worth reading from their level alone, the
/// live model reads the first 1.5 s of each one once, and a match asks for a session that starts where the phrase
/// ended. Audio arrives on the tap's thread; the match is reported on the main actor.
final class WakeListener: @unchecked Sendable {
    private static let log = Logger(subsystem: "studio.overclock.koe", category: "wake")
    private static let chunk = Int(CaptureStream.format.sampleRate * LevelTrack.step)

    private let lock = NSLock()
    private var gate = WakeGate()
    private var pending: [Float] = []
    private var pendingStart: AudioTime = 0
    private var decoding = false
    /// Bumped by `reset`, so a decode that was under way when a session started can't start another.
    private var generation = 0
    private(set) var decodes = 0

    private let read: @Sendable ([Float]) async -> [TimedWord]?
    private let audio: @Sendable (AudioTime, AudioTime) -> [Float]
    private let heard: @MainActor @Sendable (AudioTime) -> Void

    /// `read` decodes gained samples with the live model, `audio` gives standby audio between two times, and `heard`
    /// gets the standby time the phrase ended at.
    init(read: @escaping @Sendable ([Float]) async -> [TimedWord]?,
         audio: @escaping @Sendable (AudioTime, AudioTime) -> [Float],
         heard: @escaping @MainActor @Sendable (AudioTime) -> Void) {
        self.read = read
        self.audio = audio
        self.heard = heard
    }

    /// Takes standby samples that start at `time`, and reads an utterance once the gate asks for it.
    func hear(_ samples: [Float], at time: AudioTime) {
        let asks = lock.withLock { () -> [WakeDecode] in
            if pending.isEmpty { pendingStart = time }
            pending.append(contentsOf: samples)
            var asks: [WakeDecode] = []
            while pending.count >= Self.chunk {
                let level = AudioLevel.normalized(rms: AudioLevel.rms(pending[..<Self.chunk]))
                if let ask = gate.hear(level, at: pendingStart) { asks.append(ask) }
                pending.removeFirst(Self.chunk)
                pendingStart += LevelTrack.step
            }
            return asks
        }
        for ask in asks { decode(ask) }
    }

    /// Forgets the room and any utterance under way: standby starts again after a session.
    func reset() {
        lock.withLock {
            gate = WakeGate()
            pending = []
            generation += 1
        }
    }

    private func decode(_ ask: WakeDecode) {
        let generation = lock.withLock { () -> Int? in
            // One utterance at a time: the gate never asks twice for the same one, and an ask that comes while a
            // decode runs is dropped rather than queued behind it.
            guard !decoding else { return nil }
            decoding = true
            decodes += 1
            return self.generation
        }
        guard let generation else { return }
        let samples = RecordingGain.apply(audio(ask.start, ask.end))
        Task.detached(priority: .userInitiated) { [self] in
            let words = await read(samples)
            let current = lock.withLock { () -> Bool in
                decoding = false
                return self.generation == generation
            }
            guard current, let words else { return }
            guard let end = WakePhrase.end(of: words) else {
                Self.log.debug("Not the wake phrase: \(words.map(\.text).joined(separator: " "), privacy: .private)")
                return
            }
            Self.log.info("Heard the wake phrase")
            await heard(ask.start + end)
        }
    }
}
