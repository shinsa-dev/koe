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

    /// How long the end must stay quiet after the command: long enough that the phrase mid-sentence, with more words
    /// right after it, stays prose.
    public static let pause: AudioTime = 0.8
    /// Models time a word's end a little before its sound fades, so the quiet is counted from this far past it, and a
    /// command acts `tail + pause` after its last word ends.
    public static let tail: AudioTime = 0.2

    /// The command the transcript ends with, said and followed by `pause` of quiet in `levels`. Nil while you are
    /// still talking, before the quiet is long enough, or when the words end any other way.
    public static func heard(_ words: [TimedWord], levels: LevelTrack,
                             enabled: Set<VoiceCommand> = Set(allCases)) -> VoiceCommandMatch? {
        guard let match = trailing(words, enabled: enabled),
              levels.duration >= match.end + tail + pause,
              let peak = levels.peak(from: match.end + tail, to: match.end + tail + pause - LevelTrack.step / 2)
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

    /// Every place in a finished transcript where a session would have stopped for a command, or would have but for
    /// the pause: what `--bench --commands` counts, read as each word arrived. A match at the very end is one too.
    public static func scan(_ words: [TimedWord], levels: LevelTrack,
                            enabled: Set<VoiceCommand> = Set(allCases)) -> [VoiceCommandHit] {
        words.indices.compactMap { index in
            let said = Array(words[...index])
            guard let match = trailing(said, enabled: enabled) else { return nil }
            return VoiceCommandHit(match: match, wordIndex: index,
                                   acted: heard(said, levels: levels, enabled: enabled) != nil)
        }
    }

    /// Whether a word is one of the ways a model spells Koe's name on its own.
    public static func isName(_ word: String) -> Bool {
        names.contains([letters(word)])
    }

    private var verbKey: String { CustomDictionary.soundKey(rawValue) }

    /// How speech models spell "Koe", longest first: Coe, Koi, Kway, and "Co a" in two words. Never an everyday word
    /// such as "cool", "coy" or "quay": "that's cool, copy" must stay prose.
    public static let names: [[String]] = [["co", "a"], ["ko", "a"]]
        + ["koe", "koi", "coe", "kway", "kwe", "kowe", "kohe", "ko", "co", "kou"].map { [$0] }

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

/// A command `VoiceCommand.scan` found in a transcript: where, at which word, and whether its pause followed, so a
/// session would have acted on it.
public struct VoiceCommandHit: Sendable, Equatable {
    public var match: VoiceCommandMatch
    public var wordIndex: Int
    public var acted: Bool

    public init(match: VoiceCommandMatch, wordIndex: Int, acted: Bool) {
        self.match = match
        self.wordIndex = wordIndex
        self.acted = acted
    }
}
