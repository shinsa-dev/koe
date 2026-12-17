import CoreAudio
import Foundation

/// Whether the default input is a Bluetooth device. Opening a headset's microphone drops it to call quality for as
/// long as it stays open, so "Hey Koe" doesn't listen through one (`WakePlan.bluetooth`) and `MicrophoneSource`
/// keeps no engine for one between sessions.
@MainActor @Observable
final class InputDevice {
    static let shared = InputDevice()

    private(set) var isBluetooth = false
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var watching = false

    private static let defaultInput = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Reads the default input now and again whenever it changes, such as AirPods connecting.
    func watch() {
        guard !watching else { return }
        watching = true
        read()
        var address = Self.defaultInput
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { InputDevice.shared.read() }
        }
    }

    private func read() {
        let next = Self.transport(of: Self.defaultDevice()).map(Self.isBluetooth) ?? false
        guard next != isBluetooth else { return }
        isBluetooth = next
        MicrophoneSource.inputChanged()
        onChange?()
    }

    nonisolated static func isBluetooth(_ transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Whether there is any input to record from. A Mac with no built-in microphone has none until one is connected.
    nonisolated static var isPresent: Bool { defaultDevice() != nil }

    private nonisolated static func defaultDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// The same answer as `isBluetooth`, read now, for the microphone's own queue.
    nonisolated static var defaultIsBluetooth: Bool { transport(of: defaultDevice()).map(isBluetooth) ?? false }

    private nonisolated static func transport(of device: AudioDeviceID?) -> UInt32? {
        guard let device else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        return status == noErr ? transport : nil
    }
}
