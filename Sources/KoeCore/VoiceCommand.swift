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

    /// The command the words end with, pause or not: Koe's name then one of a command's verbs, as the last words. A
    /// spelling of the name that is also an everyday word ("cool", "core") only counts as the first word of a sentence,
    /// and only before the plain verbs (`plainVerbs`), never a discard. A question is never a command.
    public static func trailing(_ words: [TimedWord],
                                enabled: Set<VoiceCommand> = Set(allCases)) -> VoiceCommandMatch? {
        guard let last = words.last, last.text.last != "?" else { return nil }
        let keys = words.suffix(window).map { CustomDictionary.soundKey($0.text) }
        let heard = words.suffix(window).map { letters($0.text) }
        for command in allCases where enabled.contains(command) {
            for verb in command.verbKeys where keys.count > verb.count && Array(keys.suffix(verb.count)) == verb {
                let before = Array(heard.dropLast(verb.count))
                let plain = command.plainVerbs.map { $0.map(CustomDictionary.soundKey) }.contains(verb)
                guard let nameLength = name(endingAt: before, inWords: words.dropLast(verb.count), everyday: plain)
                else { continue }
                let first = words[words.count - verb.count - nameLength]
                return VoiceCommandMatch(command: command, start: first.start, end: words[words.count - 1].end)
            }
        }
        return nil
    }

    /// How long a pause before an everyday spelling of the name makes it the name: you stop before you address Koe.
    public static let nameGap: AudioTime = 0.3

    /// How many of the last words are enough to find any command: the word before the name, the name and the verb.
    public static let window = 1 + (names + everydayNames).map(\.count).max()! + allCases.flatMap(\.verbs).map(\.count).max()!

    /// How many words Koe's name takes at the end of `heard`, or nil when they don't end with it.
    private static func name(endingAt heard: [String], inWords words: ArraySlice<TimedWord>, everyday: Bool) -> Int? {
        if let name = names.first(where: { heard.count >= $0.count && Array(heard.suffix($0.count)) == $0 }) {
            return name.count
        }
        guard everyday, let name = everydayNames.first(where: { heard.count >= $0.count && Array(heard.suffix($0.count)) == $0 })
        else { return nil }
        guard let before = words.dropLast(name.count).last else { return name.count }
        let gap = words[words.endIndex - name.count].start - before.end
        return before.text.last.map { ".?!".contains($0) } ?? true || gap >= nameGap ? name.count : nil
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

    /// Whether a word is one of the ways a model spells Koe's name on its own, not counting the everyday words.
    public static func isName(_ word: String) -> Bool {
        names.contains([letters(word)])
    }

    /// The ways a command is said after Koe's name, the one in `phrase` first, and the spellings models give them.
    public var verbs: [[String]] {
        let said: [String] = switch self {
        case .paste:
            ["paste", "paste it", "paste that", "complete", "completed", "done", "all done", "send", "send it", "submit",
             "enter", "insert", "finish", "finished", "go ahead", "paced", "pasted", "taste", "compete", "competed"]
        case .copy:
            ["copy", "copy it", "copy that", "clipboard", "to clipboard", "save", "save it", "keep", "keep it", "stop",
             "hold", "hold it", "coffee", "copied", "kopi"]
        case .discard:
            ["discard", "discard it", "cancel", "cancel it", "cancelled", "delete", "delete it", "delete that", "scrap",
             "scrap it", "scrap that", "scratch that", "trash", "trash it", "throw it away", "throw away", "never mind",
             "nevermind", "abort", "forget it", "forget that", "erase", "erase it", "clear", "discord", "this card",
             "the card", "council", "counsel"]
        }
        return said.map { $0.split(separator: " ").map(String.init) }
    }

    /// The verbs an everyday spelling of the name ("Cool, complete.") may come before: only the ones that are hardly
    /// ever said after "cool" or "key" in a sentence, and none for discard, so prose never throws a recording away.
    public var plainVerbs: [[String]] {
        switch self {
        case .paste: [["paste"], ["paste", "it"], ["paste", "that"], ["complete"]]
        case .copy: [["copy"], ["copy", "it"], ["copy", "that"]]
        case .discard: []
        }
    }

    /// A few of the other ways to say it, for the settings.
    public var alternatives: [String] {
        switch self {
        case .paste: ["complete", "done", "send"]
        case .copy: ["copy that", "save", "stop"]
        case .discard: ["cancel", "delete", "never mind"]
        }
    }

    private var verbKeys: [[String]] {
        verbs.map { $0.map(CustomDictionary.soundKey) }.sorted { $0.count > $1.count }
    }

    /// How speech models spell "Koe", however you say it (Koe, Koi, Koei, Kwee), longest first. Never an everyday
    /// word: those are `everydayNames`.
    public static let names: [[String]] = [
        ["co", "a"], ["ko", "a"], ["co", "e"], ["ko", "e"], ["co", "ee"], ["ko", "ee"], ["koh", "ee"], ["co", "ey"],
        ["ko", "ey"], ["ko", "i"], ["co", "i"], ["kuh", "way"],
    ] + [
        "koe", "koi", "koei", "koey", "koee", "koie", "koy", "coe", "coei", "coey", "coie", "kway", "kwe", "kwee", "kwei",
        "kwi", "kwai", "kwey", "kue", "kui", "kuei", "kueh", "kuee", "kuey", "kuy", "kowe", "kowi", "kowee", "kohe", "kohi",
        "koh", "ko", "co", "kou", "kore", "korey", "koree", "quoi", "kuoi", "coy", "quay", "kuwait", "kuwae", "kuwe",
    ].filter { !everyday.contains($0) }.map { [$0] }

    /// Spellings of the name that are also everyday words: they count only as the first word of a sentence, or after a
    /// short pause, so "Cool, complete." pastes and "that's cool, copy" stays prose.
    public static let everydayNames: [[String]] = [["coo", "ee"]] + everyday.sorted().map { [$0] }

    private static let everyday: Set<String> = ["cool", "core", "coy", "quay", "kuwait", "key", "cue", "queue", "kay", "qa"]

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
