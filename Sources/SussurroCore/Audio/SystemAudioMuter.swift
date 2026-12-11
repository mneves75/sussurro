#if os(macOS)
import CoreAudio
import Foundation

/// Sub-millisecond CoreAudio output mute controller that mutes system playback while dictating
/// and restores the user's prior mute state safely on stop, cancel, or capture failure.
@MainActor
public final class SystemAudioMuter {
    private var activeDeviceID: AudioDeviceID?
    private var previouslyMuted: Bool?
    private var didMute = false

    public init() {}

    nonisolated public static func shouldUnmuteOnRestore(previouslyMuted: Bool?) -> Bool {
        previouslyMuted != true
    }

    public func muteIfNeeded(enabled: Bool) {
        guard enabled, !didMute else { return }
        guard let deviceID = Self.defaultOutputDeviceID() else { return }
        let priorMute = Self.readMuteState(deviceID: deviceID)
        // If already muted by the user, remember that and leave it untouched.
        if priorMute == true {
            previouslyMuted = true
            activeDeviceID = deviceID
            didMute = true
            return
        }
        if Self.writeMuteState(true, deviceID: deviceID) {
            previouslyMuted = priorMute
            activeDeviceID = deviceID
            didMute = true
        }
    }

    public func restoreIfNeeded() {
        guard didMute else { return }
        let prior = previouslyMuted
        let targetDevice = activeDeviceID
        didMute = false
        previouslyMuted = nil
        activeDeviceID = nil

        guard Self.shouldUnmuteOnRestore(previouslyMuted: prior) else { return }
        if let targetDevice, Self.writeMuteState(false, deviceID: targetDevice) {
            return
        }
        if let currentDefault = Self.defaultOutputDeviceID() {
            _ = Self.writeMuteState(false, deviceID: currentDefault)
        }
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private static func mutePropertyAddress(deviceID: AudioDeviceID) -> AudioObjectPropertyAddress? {
        for element in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1)] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &addr) {
                return addr
            }
        }
        return nil
    }

    private static func readMuteState(deviceID: AudioDeviceID) -> Bool? {
        guard var addr = mutePropertyAddress(deviceID: deviceID) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted)
        guard status == noErr else { return nil }
        return muted != 0
    }

    private static func writeMuteState(_ muted: Bool, deviceID: AudioDeviceID) -> Bool {
        guard var addr = mutePropertyAddress(deviceID: deviceID) else { return false }
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue else {
            return false
        }
        var value: UInt32 = muted ? 1 : 0
        let status = AudioObjectSetPropertyData(
            deviceID,
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
        return status == noErr
    }
}
#endif
