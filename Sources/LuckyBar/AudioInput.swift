import AudioToolbox
import CoreAudio
import Foundation

/// Reads, sets and observes the volume of the default input (microphone) device.
/// Same shape as AudioVolume with the input scope swapped in.
final class AudioInput {
    var onChange: (() -> Void)?

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var observedDevice = AudioObjectID(kAudioObjectUnknown)
    private var defaultDevice = audioAddress(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
    private var deviceList = audioAddress(kAudioHardwarePropertyDevices)
    private var volume = audioAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeInput)
    private var mute = audioAddress(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)

    private lazy var deviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.observeCurrentDevice()
        self?.onChange?()
    }
    private lazy var levelListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.onChange?()
    }

    init() {
        AudioObjectAddPropertyListenerBlock(system, &defaultDevice, .main, deviceListener)
        AudioObjectAddPropertyListenerBlock(system, &deviceList, .main, levelListener)
        observeCurrentDevice()
    }

    /// False when no input device exists (some desktops without a microphone).
    var hasDevice: Bool { currentDevice != kAudioObjectUnknown }

    /// 0...1, or nil when the input has no software volume.
    var level: Double? {
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(currentDevice, &volume, 0, nil, &size, &value) == noErr else { return nil }
        return Double(value)
    }

    var isMuted: Bool {
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(currentDevice, &mute, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    func setLevel(_ level: Double) {
        var value = Float32(min(max(level, 0), 1))
        AudioObjectSetPropertyData(currentDevice, &volume, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        if value > 0, isMuted { setMuted(false) }
    }

    func setMuted(_ muted: Bool) {
        var value = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(currentDevice, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    var currentDevice: AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &defaultDevice, 0, nil, &size, &device)
        return device
    }

    private func observeCurrentDevice() {
        let device = currentDevice
        guard device != observedDevice else { return }
        if observedDevice != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(observedDevice, &volume, .main, levelListener)
            AudioObjectRemovePropertyListenerBlock(observedDevice, &mute, .main, levelListener)
        }
        observedDevice = device
        guard device != kAudioObjectUnknown else { return }
        AudioObjectAddPropertyListenerBlock(device, &volume, .main, levelListener)
        AudioObjectAddPropertyListenerBlock(device, &mute, .main, levelListener)
    }
}
