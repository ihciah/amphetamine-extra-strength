import AudioToolbox
import CoreAudio
import Foundation
import os

enum SpeakerControlError: LocalizedError {
    case builtInSpeakersUnavailable
    case notControllable
    case readFailed(OSStatus)
    case writeFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .builtInSpeakersUnavailable:
            return "Built-in speakers that can be muted separately from headphones are unavailable"
        case .notControllable:
            return "The built-in speakers cannot be muted"
        case .readFailed:
            return "Built-in speaker volume could not be read"
        case .writeFailed:
            return "Built-in speaker volume could not be changed"
        }
    }
}

/// Exposes the built-in speakers as a level for `LevelGuard`: the level is 0
/// while they are muted and their volume otherwise. Zeroing mutes them and
/// leaves the volume untouched; a device without a mute control falls back to
/// volume 0. Restoring reapplies the saved volume and unmutes.
///
/// Like the display and keyboard services, this targets one fixed built-in
/// device regardless of the current default output, so headphones, AirPods,
/// and external displays are never written to. Only a dedicated speaker
/// endpoint qualifies: on models where the speakers and the headphone jack
/// share one device (Intel), the route can switch between checking and
/// writing, so those speakers are reported as unavailable instead.
final class SystemSpeakerService: LevelControlling {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.eflyn.AmphetamineExtraStrength",
        category: "speakers"
    )

    func currentLevel() throws -> Float {
        let speakers = try BuiltInSpeakers.find()
        let isMuted = try speakers.isMuted()
        if isMuted == true {
            return 0
        }
        if let volume = try speakers.volume() {
            return volume
        }
        guard isMuted != nil else {
            throw SpeakerControlError.notControllable
        }
        // Unmuted, with a mute control but no volume control.
        return 1
    }

    func setLevel(_ level: Float) throws {
        let speakers = try BuiltInSpeakers.find()
        let clampedLevel = min(max(level, 0), 1)
        let canMute = speakers.canSetMute
        let canSetVolume = speakers.canSetVolume
        guard canMute || canSetVolume else {
            throw SpeakerControlError.notControllable
        }

        if clampedLevel == 0 {
            if canMute {
                try speakers.setMuted(true)
            } else {
                try speakers.setVolume(0)
            }
        } else {
            // Apply the volume before unmuting so the speakers never play at a
            // stale level.
            if canSetVolume, let volume = try speakers.volume(),
                abs(volume - clampedLevel) > 0.001
            {
                try speakers.setVolume(clampedLevel)
            }
            if canMute, try speakers.isMuted() == true {
                try speakers.setMuted(false)
            }
        }

        logger.info(
            "Changed built-in speakers (device \(speakers.id, privacy: .public)) level to \(clampedLevel, privacy: .public); mute control: \(canMute, privacy: .public)"
        )
    }
}

private struct BuiltInSpeakers {
    let id: AudioObjectID

    private static let internalSpeakerDataSource: UInt32 = 0x6973_706B  // 'ispk'

    private static let muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static let volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Finds the built-in output device whose only data source is the internal
    /// speaker. Apple silicon exposes the speakers and the headphone jack as
    /// separate devices; a device that also lists other data sources is shared
    /// with the jack and does not qualify.
    static func find() throws -> BuiltInSpeakers {
        let speakerID = allDeviceIDs().first { id in
            let transportType: UInt32? = try? read(id, globalAddress(kAudioDevicePropertyTransportType))
            return transportType == kAudioDeviceTransportTypeBuiltIn
                && hasOutputStreams(id)
                && dataSources(of: id) == [internalSpeakerDataSource]
        }
        guard let speakerID else {
            throw SpeakerControlError.builtInSpeakersUnavailable
        }
        return BuiltInSpeakers(id: speakerID)
    }

    var canSetMute: Bool { Self.isSettable(id, Self.muteAddress) }
    var canSetVolume: Bool { Self.isSettable(id, Self.volumeAddress) }

    /// `nil` when the device has no mute control.
    func isMuted() throws -> Bool? {
        let value: UInt32? = try Self.read(id, Self.muteAddress)
        return value.map { $0 != 0 }
    }

    /// `nil` when the device has no volume control.
    func volume() throws -> Float? {
        let value: Float32? = try Self.read(id, Self.volumeAddress)
        return value.map { min(max($0, 0), 1) }
    }

    func setMuted(_ muted: Bool) throws {
        try Self.write(id, Self.muteAddress, UInt32(muted ? 1 : 0))
    }

    func setVolume(_ volume: Float) throws {
        try Self.write(id, Self.volumeAddress, Float32(volume))
    }

    // MARK: - CoreAudio helpers

    private static func globalAddress(
        _ selector: AudioObjectPropertySelector
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func outputAddress(
        _ selector: AudioObjectPropertySelector
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func allDeviceIDs() -> [AudioObjectID] {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = globalAddress(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr
        else {
            return []
        }
        var ids = [AudioObjectID](
            repeating: AudioObjectID(kAudioObjectUnknown),
            count: Int(size) / MemoryLayout<AudioObjectID>.size
        )
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &ids) == noErr
        else {
            return []
        }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Empty when the list is absent or cannot be read, which never qualifies.
    private static func dataSources(of id: AudioObjectID) -> [UInt32] {
        var address = outputAddress(kAudioDevicePropertyDataSources)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else {
            return []
        }
        var sources = [UInt32](repeating: 0, count: Int(size) / MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &sources) == noErr else {
            return []
        }
        return Array(sources.prefix(Int(size) / MemoryLayout<UInt32>.size))
    }

    private static func hasOutputStreams(_ id: AudioObjectID) -> Bool {
        var address = outputAddress(kAudioDevicePropertyStreams)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Returns `nil` when the object does not have the property.
    private static func read<Value>(
        _ id: AudioObjectID,
        _ propertyAddress: AudioObjectPropertyAddress
    ) throws -> Value? {
        var address = propertyAddress
        guard AudioObjectHasProperty(id, &address) else {
            return nil
        }
        var size = UInt32(MemoryLayout<Value>.size)
        let pointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        guard status == noErr else {
            throw SpeakerControlError.readFailed(status)
        }
        return pointer.pointee
    }

    private static func write<Value>(
        _ id: AudioObjectID,
        _ propertyAddress: AudioObjectPropertyAddress,
        _ value: Value
    ) throws {
        var address = propertyAddress
        let status = withUnsafePointer(to: value) { pointer in
            AudioObjectSetPropertyData(
                id,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<Value>.size),
                pointer
            )
        }
        guard status == noErr else {
            throw SpeakerControlError.writeFailed(status)
        }
    }

    private static func isSettable(
        _ id: AudioObjectID,
        _ propertyAddress: AudioObjectPropertyAddress
    ) -> Bool {
        var address = propertyAddress
        guard AudioObjectHasProperty(id, &address) else {
            return false
        }
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(id, &address, &settable)
        return status == noErr && settable.boolValue
    }
}
