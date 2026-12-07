import Foundation
import KoeCore
import Testing

struct VoiceCommandTests {
    /// Words a second apart, each half a second long.
    private func words(_ text: String, from start: AudioTime = 0) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { index, word in
            let begin = start + Double(index)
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
        #expect(VoiceCommand.trailing(words("Koe, send")) == nil)
        #expect(VoiceCommand.trailing(words("paste")) == nil)
        #expect(VoiceCommand.trailing([]) == nil)
    }

    @Test(arguments: ["that's cool, copy.", "looks cool paste", "don't be coy, paste", "meet at the quay, discard"])
    func everydayWordsBeforeAVerbStayProse(_ said: String) {
        #expect(VoiceCommand.trailing(words(said)) == nil)
        #expect(!VoiceCommand.isName(said.split(separator: " ").dropLast().last.map(String.init) ?? ""))
    }

    @Test func theNameListHoldsNoEverydayWord() {
        let everyday: Set = ["cool", "coy", "quay", "cow", "go", "call", "coal", "a", "okay"]
        #expect(VoiceCommand.names.allSatisfy { $0.count > 1 || !everyday.contains($0[0]) })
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
