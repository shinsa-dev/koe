import Foundation
import KoeCore
import Testing

struct WakePhraseTests {
    private func words(_ text: String) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { index, word in
            TimedWord(String(word), start: Double(index) * 0.4, end: Double(index) * 0.4 + 0.3)
        }
    }

    @Test(arguments: ["Hey Koe", "Hey, Koe.", "Hey Koi", "Hey, Co. Fix", "Hay Coe", "Hey co a", "Hey Koei", "Hey kue", "Hi Kui"])
    func hearsThePhraseHoweverTheModelSpellsIt(_ said: String) {
        let heard = words(said)
        let nameWords = said.lowercased().hasSuffix("co a") ? 2 : 1
        #expect(WakePhrase.end(of: heard) == heard[nameWords].end)
    }

    @Test(arguments: ["Heiko", "Heykoe,", "Haykoi"])
    func hearsThePhraseRunTogether(_ said: String) {
        let heard = words(said + " open the logs")
        #expect(WakePhrase.end(of: heard) == heard[0].end)
    }

    @Test func endsWhereTheNameEndsSoTheRestIsKept() {
        let heard = words("Hey Koe, open the logs")
        #expect(WakePhrase.end(of: heard) == heard[1].end)
    }

    @Test func onlyAtTheStart() {
        #expect(WakePhrase.end(of: words("so I said hey Koe")) == nil)
        #expect(WakePhrase.end(of: words("okay hey Koe")) == nil)
    }

    @Test func proseThatIsntThePhrase() {
        #expect(WakePhrase.end(of: words("Hey could you")) == nil)
        #expect(WakePhrase.end(of: words("Hey, cool")) == nil)
        #expect(WakePhrase.end(of: words("Hey")) == nil)
        #expect(WakePhrase.end(of: words("Koe paste")) == nil)
        #expect(WakePhrase.end(of: words("Hello Koe")) == nil)
        #expect(WakePhrase.end(of: []) == nil)
    }
}
