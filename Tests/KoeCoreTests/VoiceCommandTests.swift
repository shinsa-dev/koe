import Foundation
import KoeCore
import Testing

struct VoiceCommandTests {
    /// Words 0.6 s apart, each half a second long, so no pause sits between them.
    private func words(_ text: String, from start: AudioTime = 0) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { index, word in
            let begin = start + Double(index) * 0.6
            return TimedWord(String(word), start: begin, end: begin + 0.5)
        }
    }

    /// Loud through `speech` seconds, then quiet until `total`.
    private func levels(speech: AudioTime, total: AudioTime) -> LevelTrack {
        let steps = Int((total / LevelTrack.step).rounded())
        return LevelTrack(peaks: (0..<steps).map { Double($0) * LevelTrack.step < speech ? 0.8 : 0.05 })
    }

    @Test(arguments: ["Koe, paste.", "Koi paste", "Coe, paste!", "Kway paste", "Co. paste.", "Co a paste"])
    func hearsTheNameHoweverTheModelSpellsIt(_ ending: String) {
        let said = words("fix the header " + ending)
        let match = VoiceCommand.trailing(said)
        #expect(match?.command == .paste)
        #expect(match?.start == said[3].start)
        #expect(match?.end == said.last?.end)
    }

    @Test func eachVerbIsItsOwnCommand() {
        #expect(VoiceCommand.trailing(words("done Koe, copy."))?.command == .copy)
        #expect(VoiceCommand.trailing(words("never mind Koe discard"))?.command == .discard)
        #expect(VoiceCommand.trailing(words("Koe paste"))?.command == .paste)
    }

    @Test func otherEndingsAreProse() {
        #expect(VoiceCommand.trailing(words("then paste")) == nil)
        #expect(VoiceCommand.trailing(words("Koe, paste it here")) == nil)
        #expect(VoiceCommand.trailing(words("Koe, sandwich")) == nil)
        #expect(VoiceCommand.trailing(words("paste")) == nil)
        #expect(VoiceCommand.trailing([]) == nil)
    }

    @Test(arguments: ["that's cool, copy.", "looks cool paste", "don't be coy, paste", "meet at the quay, discard"])
    func everydayWordsBeforeAVerbStayProse(_ said: String) {
        #expect(VoiceCommand.trailing(words(said)) == nil)
        #expect(!VoiceCommand.isName(said.split(separator: " ").dropLast().last.map(String.init) ?? ""))
    }

    @Test func theNameListHoldsNoEverydayWord() {
        let everyday: Set = ["cool", "coy", "quay", "cow", "go", "call", "coal", "a", "okay", "core", "key", "qa", "kuwait"]
        #expect(VoiceCommand.names.allSatisfy { $0.count > 1 || !everyday.contains($0[0]) })
        #expect(VoiceCommand.everydayNames.contains(["cool"]))
    }

    /// How Fluid Speech Pro, Whisper and Apple's model wrote "Koe, complete", "Koe copy" and "Koe, cancel" in your own
    /// recordings.
    @Test(arguments: [
        ("Koei, complete.", VoiceCommand.paste), ("kue complete", .paste), ("Koe, compete.", .paste), ("coe done", .paste),
        ("Kui cancel", .discard), ("Koei copy", .copy), ("Kwee, never mind.", .discard), ("Koi, send it.", .paste),
        ("Kore, scratch that.", .discard), ("Koey, copy that.", .copy), ("Ko e, delete it", .discard),
    ])
    func hearsYourOwnSpellingsAndOtherVerbs(_ ending: String, _ command: VoiceCommand) {
        let said = words("fix the header. " + ending)
        #expect(VoiceCommand.trailing(said)?.command == command)
        #expect(VoiceCommand.trailing(said)?.start == said[3].start)
    }

    @Test(arguments: [
        ("Cool, complete.", VoiceCommand.paste), ("Kuwait copy.", .copy), ("QA copy", .copy),
        ("Core, paste it.", .paste),
    ])
    func everydaySpellingsCountAtTheStartOfASentence(_ ending: String, _ command: VoiceCommand) {
        #expect(VoiceCommand.trailing(words("Fix the header. " + ending))?.command == command)
        #expect(VoiceCommand.trailing(words(ending))?.command == command)
        #expect(VoiceCommand.trailing(words("fix the header " + ending)) == nil)
    }

    @Test(arguments: [
        "Who will cancel?", "Who will cancel.", "Is that clear? Cool, clear.", "QA done.", "Core done.",
        "Who will send it?", "Key, stop.", "Cue. Stop.", "Kay, keep it.", "Cool, cancel.", "Key, delete it.",
        "Queue, never mind.", "Cool, done.", "Koe, paste?", "Kui, cancel?", "Cool, copy?",
    ])
    func everydayProseNeverActs(_ said: String) {
        #expect(VoiceCommand.trailing(words(said)) == nil)
        #expect(VoiceCommand.trailing(words("Fix the header. " + said)) == nil)
    }

    @Test func theNameItselfStillTakesEveryVerb() {
        #expect(VoiceCommand.trailing(words("Fix it. Kui, cancel."))?.command == .discard)
        #expect(VoiceCommand.trailing(words("Fix it. Koe, done."))?.command == .paste)
        #expect(VoiceCommand.trailing(words("Fix it. Kue, stop."))?.command == .copy)
    }

    @Test func everydaySpellingsCountAfterAPause() {
        var said = [TimedWord("header", start: 0, end: 0.5), TimedWord("cool", start: 0.6, end: 0.9),
                TimedWord("complete", start: 1, end: 1.5)]
        #expect(VoiceCommand.trailing(said) == nil)
        said[1] = TimedWord("cool", start: 0.9, end: 1.2)
        said[2] = TimedWord("complete", start: 1.3, end: 1.8)
        #expect(VoiceCommand.trailing(said)?.command == .paste)
    }

    @Test func noVerbBelongsToTwoCommands() {
        let keys = VoiceCommand.allCases.map { Set($0.verbs.map { $0.map(CustomDictionary.soundKey) }) }
        #expect(keys[0].isDisjoint(with: keys[1]) && keys[0].isDisjoint(with: keys[2]) && keys[1].isDisjoint(with: keys[2]))
    }

    @Test func everyVerbAndAlternativeActs() {
        for command in VoiceCommand.allCases {
            for verb in command.verbs.map({ $0.joined(separator: " ") }) + command.alternatives {
                #expect(VoiceCommand.trailing(words("all set. Koe, " + verb + "."))?.command == command, "\(verb)")
            }
            #expect(command.verbs.first == [command.rawValue])
        }
    }

    @Test func theWindowHoldsTheLongestCommandAndTheWordBefore() {
        let said = words("Fix it. Co e, throw it away.")
        #expect(VoiceCommand.window >= 6)
        #expect(VoiceCommand.trailing(Array(said.suffix(VoiceCommand.window)))?.command == .discard)
    }

    @Test func aCommandTurnedOffIsOrdinarySpeech() {
        #expect(VoiceCommand.trailing(words("Koe, discard"), enabled: [.paste, .copy]) == nil)
        #expect(VoiceCommand.trailing(words("Koe, paste"), enabled: [.paste])?.command == .paste)
    }

    @Test func actsOnlyOnceTheQuietAfterItIsLongEnough() {
        let said = words("fix it Koe paste")
        let end = said.last!.end
        let acts = end + VoiceCommand.tail + VoiceCommand.pause
        #expect(VoiceCommand.heard(said, levels: levels(speech: end, total: end + VoiceCommand.pause)) == nil)
        #expect(VoiceCommand.heard(said, levels: levels(speech: end, total: acts - 0.1)) == nil)
        #expect(VoiceCommand.heard(said, levels: levels(speech: end, total: acts))?.command == .paste)
    }

    @Test func theWholePauseMustBeQuietNotJustItsStart() {
        let said = words("fix it Koe paste")
        let end = said.last!.end
        // Quiet for 0.6 s after the tail, then you speak again: still short of the 0.8 s pause.
        let speaksAgain = end + VoiceCommand.tail + 0.6
        let peaks = (0..<Int(((end + 2) / LevelTrack.step).rounded())).map { index -> Float in
            let time = Double(index) * LevelTrack.step
            return time < end || (time >= speaksAgain && time < speaksAgain + 0.3) ? 0.8 : 0.05
        }
        #expect(VoiceCommand.heard(said, levels: LevelTrack(peaks: peaks)) == nil)
    }

    @Test func soundRightAfterTheCommandKeepsItProse() {
        let said = words("fix it Koe paste")
        let end = said.last!.end
        #expect(VoiceCommand.heard(said, levels: levels(speech: end + 0.5, total: end + 1.5)) == nil)
    }

    @Test func noLevelsYetIsNoCommand() {
        #expect(VoiceCommand.heard(words("Koe paste"), levels: LevelTrack()) == nil)
    }

    @Test func everyCommandHasAPhraseWithKoesName() {
        for command in VoiceCommand.allCases {
            #expect(command.phrase.hasPrefix("Koe, "))
            #expect(VoiceCommand.trailing(words(command.phrase))?.command == command)
        }
    }

    @Test func settingsKeepAnOnOffForEachCommand() {
        #expect(KoeSettings().voiceCommands == Set(VoiceCommand.allCases))
        var settings = KoeSettings()
        settings.voiceCommands = [.paste, .copy]
        #expect(settings.values["voiceCommand.discard"] as? Bool == false)
        #expect(KoeSettings(values: settings.values).voiceCommands == [.paste, .copy])
        #expect(KoeSettings(values: ["voiceCommand.paste": "yes"]).voiceCommands == Set(VoiceCommand.allCases))
    }

    @Test func aScanFindsEachCommandAsItArrivesAndWhetherItsPauseFollowed() {
        let said = words("Koe paste the link then Koe copy")
        // Speech runs on to the second command, then stays quiet.
        let quietAfter = levels(speech: said.last!.end, total: said.last!.end + 2)
        let hits = VoiceCommand.scan(said, levels: quietAfter)
        #expect(hits.map(\.wordIndex) == [1, 6])
        #expect(hits.map(\.match.command) == [.paste, .copy])
        #expect(hits.map(\.acted) == [false, true])
        #expect(VoiceCommand.scan(said, levels: quietAfter, enabled: [.paste]).map(\.acted) == [false])
        #expect(VoiceCommand.scan(words("nothing to see here"), levels: quietAfter).isEmpty)
    }

    @Test func knowsTheNameOnItsOwnButNotOtherWords() {
        #expect(VoiceCommand.isName("Koi,"))
        #expect(VoiceCommand.isName("Kway"))
        #expect(!VoiceCommand.isName("paste"))
        #expect(!VoiceCommand.isName("cool,"))
        #expect(!VoiceCommand.isName("Coy"))
    }
}
