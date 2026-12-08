import Foundation
import KoeCore
import Testing

struct TranscriptRunTests {
    @Test func splitsARunIntoWordsSharingItsTimeByLength() {
        var words: [TimedWord] = []
        words.appendRun("hi there", start: 0, end: 7)
        #expect(words == [TimedWord("hi", start: 0, end: 2), TimedWord("there", start: 2, end: 7)])
    }

    @Test func punctuationJoinsThePreviousWordAcrossRuns() {
        var words: [TimedWord] = []
        words.appendRun("done", start: 0, end: 1)
        words.appendRun(" .", start: 1, end: 1.2)
        #expect(words == [TimedWord("done.", start: 0, end: 1.2)])
        #expect(words[0].endsSentence)
    }

    @Test func leadingPunctuationWithNoWordBeforeItStaysAWord() {
        var words: [TimedWord] = []
        words.appendRun("…", start: 0, end: 1)
        #expect(words.map(\.text) == ["…"])
    }

    @Test func blankRunsAddNothing() {
        var words: [TimedWord] = []
        words.appendRun("   ", start: 0, end: 1)
        #expect(words.isEmpty)
    }

    @Test func sessionAppendsTranscriptAndAnnotations() {
        var session = Session()
        session.appendTranscript("look here", start: 0, end: 2)
        session.add(Annotation(time: 5, kind: .note, note: "later"))
        #expect(session.words.map(\.text) == ["look", "here"])
        #expect(session.duration == 5)
    }
}

struct TimedWordTests {
    @Test func sentenceEndsSeeThroughClosingQuotes() {
        #expect(TimedWord("done.\u{201D}", start: 0, end: 1).endsSentence)
        #expect(TimedWord("why?)", start: 0, end: 1).endsSentence)
        #expect(!TimedWord("so,", start: 0, end: 1).endsSentence)
        #expect(!TimedWord("\"", start: 0, end: 1).endsSentence)
    }

    @Test func endNeverPrecedesStart() {
        #expect(TimedWord("x", start: 2, end: 1).end == 2)
    }
}

struct AnnotationTests {
    @Test func assetKindComesFromTheExtension() {
        #expect(Asset(url: URL(fileURLWithPath: "/a/shot.PNG")).kind == .image)
        #expect(Asset(url: URL(fileURLWithPath: "/a/clip.mov")).kind == .video)
        #expect(Asset(url: URL(fileURLWithPath: "/a/spec.pdf")).kind == .file)
        #expect(Asset(url: URL(fileURLWithPath: "/a/raw"), kind: .image).kind == .image)
    }

    @Test func notesAreTrimmedAndBlankOnesAreNil() {
        #expect(Annotation(time: 0, kind: .note, note: " hi \n").trimmedNote == "hi")
        #expect(Annotation(time: 0, kind: .note, note: " \n").trimmedNote == nil)
        #expect(Annotation(time: 0, kind: .note).asset == nil)
    }

    @Test func timeNeverGoesNegative() {
        #expect(Annotation(time: -1, kind: .note).time == 0)
    }

    @Test func sessionRoundTripsThroughJSON() throws {
        let session = Session(
            startedAt: Date(timeIntervalSince1970: 1_000),
            words: [TimedWord("hi", start: 0, end: 1)],
            annotations: [
                Annotation(time: 0.5, kind: .screenshot(Asset(url: URL(fileURLWithPath: "/tmp/a.png"))),
                           note: "n", source: CaptureSource(app: "Safari", window: "Home")),
                Annotation(time: 0.7, kind: .note, note: "x"),
            ]
        )
        let decoded = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        #expect(decoded == session)
    }
}

struct JoiningRunTests {
    @Test func aRunStartingMidWordContinuesTheLastWord() {
        var words = [TimedWord("don", start: 0, end: 0.2)]
        words.appendRun("'t go", start: 0.2, end: 0.6, joiningPrevious: true)
        #expect(words.map(\.text) == ["don't", "go"])
        #expect(words[0].end > 0.2)
    }

    @Test func aRunStartingWithSpaceStaysItsOwnWordEvenWhenJoining() {
        var words = [TimedWord("look", start: 0, end: 0.2)]
        words.appendRun(" here", start: 0.2, end: 0.5, joiningPrevious: true)
        #expect(words.map(\.text) == ["look", "here"])
    }
}

struct SessionVoiceCommandTests {
    private let said = [TimedWord("Fix", start: 0, end: 0.4), TimedWord("it,", start: 0.5, end: 0.9),
                        TimedWord("Koe,", start: 1.0, end: 1.3), TimedWord("paste.", start: 1.4, end: 1.8)]

    @Test func endingWithACommandTakesItsWordsAndTheLeadingCommaOut() {
        var session = Session(words: said)
        session.endWithCommand(at: 1.0)
        #expect(session.words.map(\.text) == ["Fix", "it"])
        #expect(session.commandAt == 1.0)
    }

    @Test func wordsGivenLaterAreCutToo() {
        let session = Session(words: said, commandAt: 1.0)
        #expect(session.words.map(\.text) == ["Fix", "it"])
        #expect(session.beforeCommand(said).count == 2)
        #expect(Session(words: said).beforeCommand(said) == said)
    }

    @Test func aCommandAloneLeavesNoWords() {
        let session = Session(words: Array(said.suffix(2)), commandAt: 1.0)
        #expect(session.words.isEmpty)
    }

    @Test func theCutIsSavedWithTheSession() throws {
        let session = Session(words: said, commandAt: 1.0)
        let decoded = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        #expect(decoded == session)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Session(words: said))) as? [String: Any]
        old?.removeValue(forKey: "commandAt")
        let legacy = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: old ?? [:]))
        #expect(legacy.commandAt == nil)
    }
}
