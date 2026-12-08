import Foundation

/// The last few seconds of standby audio, with the time of each sample, so a wake decode can read a stretch of it
/// and a session can take what came after the phrase.
public struct AudioRing: Sendable {
    public let rate: Double
    public let capacity: Int

    private var storage: [Float]
    /// Samples written since the ring started; the newest sample is number `written - 1`.
    private var written = 0
    /// The time of sample number 0.
    private var origin: AudioTime = 0

    public init(seconds: AudioTime, rate: Double) {
        self.rate = rate
        capacity = max(1, Int(seconds * rate))
        storage = Array(repeating: 0, count: capacity)
    }

    /// The time just past the newest sample.
    public var end: AudioTime { origin + Double(written) / rate }
    /// The time of the oldest sample still held.
    public var start: AudioTime { origin + Double(max(0, written - capacity)) / rate }

    /// Adds samples that start at `time`. A jump in time (the device restarted) starts the ring again there.
    public mutating func append(_ samples: [Float], at time: AudioTime) {
        if written == 0 || abs(time - end) > 1 / rate * 2 {
            written = 0
            origin = time
        }
        for sample in samples {
            storage[written % capacity] = sample
            written += 1
        }
    }

    /// The samples held from `from` up to `to` (the newest when nil), cut to what the ring still holds.
    public func samples(from start: AudioTime, to stop: AudioTime? = nil) -> [Float] {
        let oldest = max(0, written - capacity)
        let first = min(written, max(oldest, Int(((start - origin) * rate).rounded())))
        let last = min(written, max(first, Int((((stop ?? end) - origin) * rate).rounded())))
        return (first..<last).map { storage[$0 % capacity] }
    }

    public mutating func clear() {
        written = 0
    }
}
