import Foundation

/// A command you say at the end of a session to finish it without a key: Koe's name, then what to do, then a pause.
public enum VoiceCommand: String, CaseIterable, Codable, Sendable {
    /// Finish, copy and press ⌘V in the app in front, even with "Paste for you" off.
    case paste
    /// Finish and copy only.
    case copy
    /// Throw the recording away.
    case discard

    /// The phrase as you say it, and as the settings show it.
    public var phrase: String {
        switch self {
        case .paste: "Koe, paste"
        case .copy: "Koe, copy"
        case .discard: "Koe, discard"
        }
    }

    /// How quiet the end must stay after the command: long enough that the phrase mid-sentence, with more words
    /// right after it, stays prose.
    public static let pause: AudioTime = 0.8
    /// Models time a word's end a little before its sound fades, so the quiet is read from this far past it.
    public static let tail: AudioTime = 0.2

    /// The command the transcript ends with, said and followed by `pause` of quiet in `levels`. Nil while you are
    /// still talking, before the quiet is long enough, or when the words end any other way.
    public static func heard(_ words: [TimedWord], levels: LevelTrack,
                             enabled: Set<VoiceCommand> = Set(allCases)) -> VoiceCommandMatch? {
        guard let match = trailing(words, enabled: enabled),
              levels.duration >= match.end + pause,
              let peak = levels.peak(from: match.end + tail, to: match.end + pause - LevelTrack.step / 2)
        else { return nil }
        return peak <= levels.noiseFloor + TranscriptCleanup.silenceMargin ? match : nil
    }

    /// The command the words end with, pause or not: Koe's name then a command's verb, as the last words.
    public static func trailing(_ words: [TimedWord],
                                enabled: Set<VoiceCommand> = Set(allCases)) -> VoiceCommandMatch? {
        guard let verbWord = words.last,
              let command = enabled.first(where: { $0.verbKey == CustomDictionary.soundKey(verbWord.text) })
        else { return nil }
        let before = words.dropLast()
        for name in names {
            guard before.count >= name.count else { continue }
            let heard = before.suffix(name.count)
            if heard.map({ letters($0.text) }) == name, let first = heard.first {
                return VoiceCommandMatch(command: command, start: first.start, end: verbWord.end)
            }
        }
        return nil
    }

    private var verbKey: String { CustomDictionary.soundKey(rawValue) }

    /// How speech models spell "Koe", longest first: Coe, Koi, Kway, Cool, and "Co a" in two words.
    static let names: [[String]] = [["co", "a"], ["ko", "a"]]
        + ["koe", "koi", "coe", "coy", "kway", "kwe", "kowe", "kohe", "ko", "co", "cool", "kou", "quay"].map { [$0] }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter }
    }
}

/// Where a voice command was said: from the first sound of Koe's name to the end of the verb.
public struct VoiceCommandMatch: Sendable, Equatable {
    public var command: VoiceCommand
    public var start: AudioTime
    public var end: AudioTime

    public init(command: VoiceCommand, start: AudioTime, end: AudioTime) {
        self.command = command
        self.start = start
        self.end = end
    }
}
