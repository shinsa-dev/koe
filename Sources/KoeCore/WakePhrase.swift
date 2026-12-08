import Foundation

/// "Hey Koe" as the first words of a short decode, however the model spells them, and where the phrase ends, so the
/// session keeps only what you said after it.
public enum WakePhrase {
    public static let phrase = "Hey Koe"

    /// How models write "hey" before a name.
    public static let greetings: Set<String> = ["hey", "hay", "hei", "heh", "he", "hi", "hej"]

    /// Where the phrase ends when the words start with it, in the words' own time; nil otherwise.
    public static func end(of words: [TimedWord]) -> AudioTime? {
        guard let first = words.first else { return nil }
        let heard = words.map { letters($0.text) }
        if greetings.contains(heard[0]) {
            let rest = Array(heard.dropFirst())
            for name in VoiceCommand.names where rest.count >= name.count && Array(rest.prefix(name.count)) == name {
                return words[name.count].end
            }
        }
        return joined.contains(heard[0]) ? first.end : nil
    }

    /// The phrase run together into one word, as "Heiko" or "Heykoe".
    private static let joined: Set<String> = Set(greetings.flatMap { greeting in
        VoiceCommand.names.map { greeting + $0.joined() }
    })

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter }
    }
}
