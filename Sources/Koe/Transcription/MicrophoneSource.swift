@preconcurrency import AVFoundation
import KoeCore
import os

/// The default input device, through AVAudioEngine's input tap. When the device changes mid-session (AirPods
/// connect, a mic is unplugged) the engine stops; the source picks up the new device and records on.
final class MicrophoneSource: AudioSource, @unchecked Sendable {
    // Creating the input node takes about 0.4 s and starting the device about as long again, so one engine is kept,
    // made ready at launch (`prewarm`), on its own queue: the session and the pill start the moment you ask and the
    // audio follows. Every engine call goes through `queue`, in order. The engine runs while a session or standby
    // ("Hey Koe") wants audio, and `MicrophoneTap` sends each buffer to whichever has it.
    //
    // A Bluetooth headset drops to call quality as soon as an input node exists for it, running or not, and stays
    // there until the engine is gone. So with one as the input the engine only lives while it runs.
    private static let queue = DispatchQueue(label: "studio.overclock.koe.microphone", qos: .userInteractive)
    nonisolated(unsafe) private static var kept: AVAudioEngine?
    nonisolated(unsafe) private static var tapped = false
    nonisolated(unsafe) private static var paused = false
    nonisolated(unsafe) private static var observer: NSObjectProtocol?
    private static let tap = MicrophoneTap.shared
    private static let log = Logger(subsystem: "studio.overclock.koe", category: "microphone")

    private let stream = CaptureStream()
    /// The standby time this session's audio starts from: a voice start keeps what you said after the phrase.
    private let preroll: AudioTime?

    init(preroll: AudioTime? = nil) {
        self.preroll = preroll
    }

    /// Builds the input node and readies the engine, so the first session only has to start the device.
    static func prewarm() {
        queue.async { rest() }
    }

    /// The default input became a Bluetooth headset or stopped being one: lets go of an idle engine or readies one.
    static func inputChanged() {
        queue.async {
            guard !tapped else { return }
            rest()
        }
    }

    /// Keeps the engine running between sessions and hands its audio to `listener`, or closes it again with nil.
    static func standby(_ listener: (@Sendable ([Float], AudioTime) -> Void)?) {
        queue.async {
            tap.setStandby(listener)
            if let error = follow() {
                log.error("Could not listen for the wake phrase: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    var currentTime: AudioTime { stream.currentTime }
    var level: Float { stream.level }
    var levels: LevelTrack { stream.levels }

    func start(recordingTo recording: URL?) throws {
        guard InputDevice.isPresent || Self.tap.isFed else { throw AudioSourceError.noMicrophone }
        try stream.open(recording: recording)
        let stream = stream
        let preroll = preroll
        Self.queue.async {
            guard !stream.isStopped else { return }
            Self.tap.handOver(to: stream, from: preroll)
            if let error = Self.follow() {
                Self.log.error("Could not open the microphone: \(error.localizedDescription, privacy: .public)")
                Self.tap.release(stream)
                stream.stop()
                return
            }
            LatencyLog.shared.mark(.deviceStarted)
        }
    }

    /// Runs the engine while anyone wants its audio and stops it once nobody does. On `queue`.
    private static func follow() -> (any Error)? {
        guard !tap.isFed else { return nil }
        let wanted = tap.wantsAudio
        do {
            if wanted, !tapped {
                try startEngine()
            } else if wanted, !paused, let kept, !kept.isRunning {
                try kept.start()
            } else if !wanted {
                stopEngine()
            }
        } catch {
            if !tapped { rest() }
            return error
        }
        return nil
    }

    // With no input device the node's output format is still a 44.1 kHz placeholder; only the hardware side reads
    // zero. While a headset changes quality the two sides can differ. A tap installed in either state raises an
    // exception Swift can't catch.
    private static func hasDevice(_ input: AVAudioInputNode) -> Bool {
        let hardware = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        return hardware.sampleRate > 0 && hardware.channelCount > 0 && format.sampleRate == hardware.sampleRate
            && format.channelCount > 0
    }

    private static func engine() -> AVAudioEngine {
        if let kept { return kept }
        let engine = AVAudioEngine()
        kept = engine
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in queue.async { deviceChanged() } }
        return engine
    }

    private static func forget() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        kept = nil
    }

    /// A new engine for a changed device, as the old one keeps the formats it first read. The old one lives until
    /// the new one has its input node, so a headset is held at call quality throughout and doesn't swing back.
    private static func renew() {
        let old = kept
        forget()
        _ = engine().inputNode
        withExtendedLifetime(old) {}
    }

    /// What an idle engine does: stays prepared, or goes away while the input is a Bluetooth headset.
    private static func rest() {
        if InputDevice.defaultIsBluetooth {
            forget()
        } else if InputDevice.isPresent {
            let engine = engine()
            guard hasDevice(engine.inputNode) else { return }
            engine.prepare()
        }
    }

    private static func startEngine() throws {
        let engine = engine()
        let input = engine.inputNode
        guard hasDevice(input) else { throw AudioSourceError.noMicrophone }
        let inputFormat = input.outputFormat(forBus: 0)
        guard let converter = AudioConversion.toCapture(from: inputFormat) else { throw AudioSourceError.unconvertible }
        let tap = tap
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            guard let converted = AudioConversion.convert(buffer, with: converter, to: CaptureStream.format) else { return }
            tap.deliver(converted)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        tapped = true
    }

    private static func stopEngine() {
        halt()
        // Stopping frees what `prepare` allocated; ready it again so the next session only starts the device.
        rest()
    }

    private static func halt() {
        guard tapped, let engine = kept else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tapped = false
    }

    // A session that starts while a headset is still on its way back from call quality gets a change a moment
    // later. Until the new format is there the device reads as missing, so a failed restart tries again.
    private static func deviceChanged(attempt: Int = 0) {
        guard tap.wantsAudio, !tap.isFed, attempt > 0 ? !tapped : true else { return }
        if attempt == 0 { log.info("Input device changed; restarting the microphone") }
        halt()
        renew()
        do {
            try startEngine()
        } catch {
            guard attempt < 20 else {
                log.error("Could not restart the microphone: \(error.localizedDescription, privacy: .public)")
                return
            }
            queue.asyncAfter(deadline: .now() + .milliseconds(100)) { deviceChanged(attempt: attempt + 1) }
        }
    }

    func attach(format: AVAudioFormat, deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
                finish: @escaping @Sendable () -> Void) {
        stream.attach(format: format, deliver: deliver, finish: finish)
    }

    func detach() { stream.detach() }

    func pause() {
        stream.pause()
        Self.queue.async {
            Self.paused = true
            if Self.tapped { Self.kept?.pause() }
        }
    }

    func resume() {
        stream.resume()
        Self.queue.async {
            Self.paused = false
            guard Self.tapped, let engine = Self.kept else { return }
            do {
                try engine.start()
            } catch {
                Self.log.error("Could not resume the microphone: \(error.localizedDescription, privacy: .public)")
                Self.deviceChanged()
            }
        }
    }

    /// Ends the recording at once; the engine winds down on its queue, or goes back to standby.
    func stop() {
        stream.stop()
        let stream = stream
        Self.queue.async {
            Self.tap.release(stream)
            Self.paused = false
            if let error = Self.follow() {
                Self.log.error("Could not go back to standby: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// Where the one input tap sends its audio: the open session's capture, or, between sessions while "Hey Koe" listens,
/// a ring of the last seconds and the wake listener. Audio between sessions is only held in memory and read once by
/// the wake listener; nothing of it is written anywhere.
final class MicrophoneTap: @unchecked Sendable {
    static let shared = MicrophoneTap()
    static let ringSeconds: AudioTime = 10
    private static let rate = CaptureStream.format.sampleRate

    private let lock = NSLock()
    private var session: CaptureStream?
    private var standby: (@Sendable ([Float], AudioTime) -> Void)?
    private var ring = AudioRing(seconds: ringSeconds, rate: rate)
    /// Standby seconds: how much audio standby has heard.
    private var clock: AudioTime = 0
    private var feed: Task<Void, Never>?

    var wantsAudio: Bool { lock.withLock { session != nil || standby != nil } }
    /// A recording plays into the tap instead of the microphone (`--wake-file`).
    var isFed: Bool { lock.withLock { feed != nil } }

    func deliver(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let heard = lock.withLock { () -> (() -> Void)? in
            if let session {
                session.ingest(buffer)
                return nil
            }
            guard let standby else { return nil }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            let time = clock
            ring.append(samples, at: time)
            clock += Double(samples.count) / Self.rate
            return { standby(samples, time) }
        }
        heard?()
    }

    /// Sends the audio to `stream` from now on, after what standby heard from `start` on, in one step, so no buffer
    /// falls between the two.
    func handOver(to stream: CaptureStream, from start: AudioTime?) {
        lock.withLock {
            if let start, let buffer = Self.buffer(ring.samples(from: start)) { stream.ingest(buffer) }
            ring.clear()
            session = stream
        }
    }

    func release(_ stream: CaptureStream) {
        lock.withLock { if session === stream { session = nil } }
    }

    func setStandby(_ listener: (@Sendable ([Float], AudioTime) -> Void)?) {
        lock.withLock {
            standby = listener
            if listener == nil { ring.clear() }
        }
    }

    /// Standby audio between two standby times, as far as the ring still holds it.
    func samples(from start: AudioTime, to end: AudioTime) -> [Float] {
        lock.withLock { ring.samples(from: start, to: end) }
    }

    /// `--wake-file`: plays a recording into the tap at its own pace, then silence, as the microphone would.
    func feed(_ url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        guard let converter = AudioConversion.toCapture(from: file.processingFormat) else {
            throw AudioSourceError.unconvertible
        }
        let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        let task = Task.detached { [self] in
            while let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
                  (try? file.read(into: buffer, frameCount: chunk)) != nil, buffer.frameLength > 0 {
                if let converted = AudioConversion.convert(buffer, with: converter, to: CaptureStream.format) {
                    deliver(converted)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            while !Task.isCancelled, let silence = Self.buffer(Array(repeating: 0, count: 1600)) {
                deliver(silence)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        lock.withLock { feed = task }
    }

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: CaptureStream.format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        return buffer
    }
}
