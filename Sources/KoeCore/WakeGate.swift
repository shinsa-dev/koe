import Foundation

/// Decides, from levels alone, when standby audio is worth one short decode: an utterance that rises `rise` over the
/// room's floor gets its first `window` read once, and nothing else is ever read. Speech that runs on (a call, a
/// video) costs one decode until it falls quiet again.
public struct WakeGate: Sendable {
    /// 10 dB on `AudioLevel.normalized`'s 50 dB scale.
    public static let rise: Float = 0.2
    /// How much of an utterance is read: "Hey Koe" and a little after it.
    public static let window: AudioTime = 1.5
    /// Read from this far before the onset, as a word's first sound is quieter than the level that tripped the gate.
    public static let lead: AudioTime = 0.2
    /// Quiet this long ends an utterance, so the next one can be read.
    public static let endQuiet: AudioTime = 0.4
    /// Less loud time than this in an utterance is a click or a knock, not a phrase.
    public static let minSpeech: AudioTime = 0.25
    /// The floor is the low end of this much recent level.
    public static let floorSpan: AudioTime = 10
    /// No onset until this much level has been heard, so the floor means something.
    public static let warmUp: AudioTime = 0.5

    private struct Utterance {
        var onset: AudioTime
        var lastLoud: AudioTime
        var loud: AudioTime
        var decoded = false
    }

    private var recent: [Float] = []
    private var heard: AudioTime = 0
    private var utterance: Utterance?

    public init() {}

    /// The room's background: the 10th percentile of the last `floorSpan`.
    public var floor: Float {
        guard !recent.isEmpty else { return 0 }
        let sorted = recent.sorted()
        return sorted[Int(Double(sorted.count - 1) * 0.1)]
    }

    /// Whether an utterance is under way.
    public var isSpeaking: Bool { utterance != nil }

    /// Takes the level of the `LevelTrack.step` stretch that starts at `time`, and returns the stretch to decode
    /// when this level completes one: `window` after the onset, or earlier when the utterance ends short.
    public mutating func hear(_ level: Float, at time: AudioTime) -> WakeDecode? {
        let threshold = floor + Self.rise
        remember(level)
        guard heard >= Self.warmUp else { return nil }
        let loud = level >= threshold
        guard var current = utterance else {
            if loud { utterance = Utterance(onset: time, lastLoud: time, loud: LevelTrack.step) }
            return nil
        }
        if loud {
            current.lastLoud = time
            current.loud += LevelTrack.step
        }
        let end = time + LevelTrack.step
        let ended = !loud && end - (current.lastLoud + LevelTrack.step) >= Self.endQuiet
        var decode: WakeDecode?
        if !current.decoded, current.loud >= Self.minSpeech, ended || end - current.onset >= Self.window {
            current.decoded = true
            decode = WakeDecode(start: max(0, current.onset - Self.lead),
                                end: min(end, current.onset + Self.window))
        }
        utterance = ended ? nil : current
        return decode
    }

    private mutating func remember(_ level: Float) {
        recent.append(level)
        heard += LevelTrack.step
        let keep = Int(Self.floorSpan / LevelTrack.step)
        if recent.count > keep { recent.removeFirst(recent.count - keep) }
    }
}

/// A stretch of standby audio to read for the wake phrase, in standby seconds.
public struct WakeDecode: Sendable, Equatable {
    public var start: AudioTime
    public var end: AudioTime

    public init(start: AudioTime, end: AudioTime) {
        self.start = start
        self.end = end
    }
}
