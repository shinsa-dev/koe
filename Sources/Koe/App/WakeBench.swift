import Foundation
import KoeCore

/// `Koe --bench --wake [count | audio files…]`: plays recordings into standby as the microphone would and counts what
/// "Hey Koe" costs and how often it would start a session nobody asked for. Every recorded session on this Mac is
/// speech meant for the clipboard, not for Koe, so any wake in one is a false one; a file named on purpose (such as a
/// clip that says the phrase) prints its wakes the same way. Levels drive `WakeGate` exactly as `WakeListener` does,
/// and each stretch it asks for is read once with the standard model. Nothing leaves the Mac.
@MainActor
enum WakeBench {
    private struct Totals {
        var recordings = 0
        var audio: Double = 0
        var decodes = 0
        var decodeTime: [Double] = []
        var wakes = 0
    }

    static func run(_ files: [URL]) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard !files.isEmpty else {
            print("No recordings to read.")
            return 1
        }
        guard let reader = WindowedTranscriber.parakeet(TranscriptionModel.standard.id, store: ModelStore()) else {
            print("\(TranscriptionModel.standard.name) isn't downloaded, and the wake phrase needs it.")
            return 1
        }
        do {
            try await reader.load()
        } catch {
            print("\(TranscriptionModel.standard.name) didn't load: \(error.localizedDescription)")
            return 1
        }
        var totals = Totals()
        for file in files {
            do {
                let samples = try SampleBuffer.read(file)
                totals.recordings += 1
                totals.audio += Double(samples.count) / WindowedTranscriber.rate
                for ask in asks(samples) {
                    let from = Int(ask.start * WindowedTranscriber.rate)
                    let until = min(samples.count, Int(ask.end * WindowedTranscriber.rate))
                    guard from < until else { continue }
                    let clock = ContinuousClock.now
                    let words = try await reader.words(in: RecordingGain.apply(Array(samples[from..<until])))
                    totals.decodeTime.append((ContinuousClock.now - clock) / .milliseconds(1))
                    totals.decodes += 1
                    guard let end = WakePhrase.end(of: words) else { continue }
                    totals.wakes += 1
                    print("WAKE \(file.deletingLastPathComponent().lastPathComponent) at "
                        + "\(String(format: "%.1f s", ask.start + end)): \(words.map(\.text).joined(separator: " "))")
                }
            } catch {
                print("skip \(file.path): \(error.localizedDescription)")
            }
        }
        let minutes = totals.audio / 60
        let sorted = totals.decodeTime.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        print("\n\(totals.recordings) recordings, \(String(format: "%.1f min", minutes)) of audio")
        print("Decodes: \(totals.decodes), \(String(format: "%.1f", minutes > 0 ? Double(totals.decodes) / minutes : 0)) a minute"
            + " of audio, median \(String(format: "%.0f ms", median)), worst \(String(format: "%.0f ms", sorted.last ?? 0))")
        print("Wakes: \(totals.wakes)")
        return 0
    }

    /// The stretches `WakeGate` asks to read, from the recording's own levels as standby measures them.
    static func asks(_ samples: [Float]) -> [WakeDecode] {
        let chunk = Int(WindowedTranscriber.rate * LevelTrack.step)
        var gate = WakeGate()
        var asks: [WakeDecode] = []
        var start = 0
        while start + chunk <= samples.count {
            let level = AudioLevel.normalized(rms: AudioLevel.rms(samples[start..<start + chunk]))
            if let ask = gate.hear(level, at: Double(start) / WindowedTranscriber.rate) { asks.append(ask) }
            start += chunk
        }
        return asks
    }
}
