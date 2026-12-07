import Foundation
import KoeCore

/// `Koe --bench --commands [count | audio files…]`: looks for voice commands where nobody said one, and checks the
/// ones you did say are heard. For every recorded session on this Mac (or the newest `count`, or the files named, such
/// as `scripts/corpus.sh`'s clips) it replays the words the session was copied with a word at a time against its
/// levels. A file with no saved words streams through the standard model as a session would, and is checked after
/// every pass with only the audio heard so far, as a session checks. Every command it finds is printed, as a trigger
/// when the pause after it would have ended the session. Nothing leaves the Mac.
@MainActor
enum CommandBench {
    private struct Totals {
        var recordings = 0
        var words = 0
        var names: [String: Int] = [:]
        var phrases = 0
        var triggers = 0
        var audio: Double = 0
    }

    private struct Found {
        var hit: VoiceCommandHit
        var context: [String]
    }

    static func run(_ files: [URL]) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard !files.isEmpty else {
            print("No recordings to read.")
            return 1
        }
        var reader: WindowedTranscriber?
        var totals = Totals()
        for file in files {
            do {
                let samples = RecordingGain.apply(try SampleBuffer.read(file))
                let levels = LevelTrack(samples: samples, rate: WindowedTranscriber.rate)
                let words: [TimedWord]
                let found: [Found]
                if let saved = TailBench.savedWords(in: file.deletingLastPathComponent()) {
                    words = saved
                    found = VoiceCommand.scan(saved, levels: levels).map { Found(hit: $0, context: context(saved, at: $0.wordIndex)) }
                } else {
                    if reader == nil { reader = WindowedTranscriber.parakeet(TranscriptionModel.standard.id, store: ModelStore()) }
                    guard let reader else {
                        print("skip \(file.path): it has no saved words, and \(TranscriptionModel.standard.name) isn't downloaded.")
                        continue
                    }
                    (words, found) = try await live(samples, levels: levels, decoder: reader.decoder)
                }
                totals.recordings += 1
                totals.words += words.count
                for word in words where VoiceCommand.isName(word.text) {
                    totals.names[word.text.lowercased().filter(\.isLetter), default: 0] += 1
                }
                totals.phrases += found.count
                totals.triggers += found.count(where: \.hit.acted)
                totals.audio += Double(samples.count) / WindowedTranscriber.rate
                for item in found {
                    print("\(item.hit.acted ? "TRIGGER" : "prose  ") \(file.deletingLastPathComponent().lastPathComponent) "
                        + "at \(String(format: "%.1f s", item.hit.match.start)): …\(item.context.joined(separator: " "))…")
                }
            } catch {
                print("skip \(file.path): \(error.localizedDescription)")
            }
        }
        print("\n\(totals.recordings) recordings, \(totals.words) words, \(String(format: "%.1f min", totals.audio / 60)) of audio")
        let spellings = totals.names.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        print("Koe's name heard on its own: \(totals.names.values.reduce(0, +)) times"
            + (spellings.isEmpty ? "" : " (" + spellings.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ")"))
        print("A command as the last words so far: \(totals.phrases) times")
        print("Triggers, a command followed by its pause: \(totals.triggers)")
        return 0
    }

    /// Streams a recording as a session hears it and checks for a command after every pass, with the levels of only
    /// the audio fed so far. A command acted on ends the replay there, as it ends the session.
    private static func live(_ samples: [Float], levels: LevelTrack, decoder: any WindowDecoder) async throws
        -> ([TimedWord], [Found]) {
        var found: [Found] = []
        var stopped = false
        let (transcript, _) = try await TailBench.replay(samples, decoder: decoder) { transcript, heardUpTo in
            guard !stopped else { return }
            let said = transcript.words + transcript.pending
            let soFar = LevelTrack(peaks: Array(levels.peaks.prefix(Int(heardUpTo / LevelTrack.step))))
            guard let match = VoiceCommand.trailing(said) else { return }
            let acted = VoiceCommand.heard(said, levels: soFar) != nil
            let hit = VoiceCommandHit(match: match, wordIndex: said.count - 1, acted: acted)
            if let index = found.firstIndex(where: { abs($0.hit.match.start - match.start) < 0.3 }) {
                found[index].hit.acted = found[index].hit.acted || acted
            } else {
                found.append(Found(hit: hit, context: context(said, at: said.count - 1)))
            }
            stopped = acted
        }
        return (transcript.words + transcript.pending, found)
    }

    private static func context(_ words: [TimedWord], at index: Int) -> [String] {
        words[max(0, index - 6)...min(words.count - 1, index + 3)].map(\.text)
    }
}
