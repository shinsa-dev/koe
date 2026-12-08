import Foundation
import KoeCore
import Testing

struct WakeGateTests {
    private let quiet: Float = 0.1
    private let loud: Float = 0.6

    /// Feeds levels a step at a time from `start`, and returns every decode the gate asked for.
    private func run(_ levels: [Float], gate: inout WakeGate, from start: AudioTime = 0) -> [WakeDecode] {
        levels.enumerated().compactMap { index, level in
            gate.hear(level, at: start + Double(index) * LevelTrack.step)
        }
    }

    private func steps(_ seconds: AudioTime) -> Int { Int((seconds / LevelTrack.step).rounded()) }

    private func room(_ seconds: AudioTime) -> [Float] { Array(repeating: quiet, count: steps(seconds)) }
    private func speech(_ seconds: AudioTime) -> [Float] { Array(repeating: loud, count: steps(seconds)) }

    @Test func aShortPhraseIsReadOnceItEnds() {
        var gate = WakeGate()
        let decodes = run(room(2) + speech(0.6) + room(1), gate: &gate)
        #expect(decodes.count == 1)
        let decode = try? #require(decodes.first)
        #expect(abs((decode?.start ?? 0) - (2 - WakeGate.lead)) < 0.001)
        #expect((decode?.end ?? 0) > 2.6)
        #expect((decode?.end ?? 0) <= 2 + WakeGate.window)
    }

    @Test func longSpeechIsReadOnceAtTheWindow() {
        var gate = WakeGate()
        let decodes = run(room(2) + speech(8) + room(1), gate: &gate)
        #expect(decodes == [WakeDecode(start: 2 - WakeGate.lead, end: 2 + WakeGate.window)])
    }

    @Test func eachUtteranceAfterQuietIsReadAgain() {
        var gate = WakeGate()
        let decodes = run(room(2) + speech(0.6) + room(1) + speech(0.6) + room(1), gate: &gate)
        #expect(decodes.count == 2)
    }

    @Test func aShortGapInsideSpeechIsTheSameUtterance() {
        var gate = WakeGate()
        let decodes = run(room(2) + speech(0.5) + room(0.2) + speech(3) + room(1), gate: &gate)
        #expect(decodes.count == 1)
    }

    @Test func clicksAndAQuietRoomAreNeverRead() {
        var gate = WakeGate()
        #expect(run(room(10), gate: &gate).isEmpty)
        #expect(run(room(1) + speech(0.1) + room(1) + speech(0.15) + room(2), gate: &gate, from: 10).isEmpty)
    }

    @Test func aLoudRoomRaisesTheBar() {
        var gate = WakeGate()
        let hum: [Float] = Array(repeating: 0.5, count: steps(5))
        let barelyOver: [Float] = Array(repeating: 0.6, count: steps(1))
        #expect(run(hum + barelyOver + hum, gate: &gate).isEmpty)
        #expect(gate.floor == 0.5)
        let decodes = run(Array(repeating: 0.8, count: steps(0.6)) + hum, gate: &gate, from: 11)
        #expect(decodes.count == 1)
    }

    @Test func nothingIsReadBeforeTheFloorIsKnown() {
        var gate = WakeGate()
        #expect(run(speech(0.4) + room(1), gate: &gate).isEmpty)
    }
}
