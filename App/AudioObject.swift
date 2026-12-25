import CoreAudio
import Foundation

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func check(_ status: OSStatus, _ doing: String) throws {
    guard status == noErr else { throw AppError("\(doing) failed (Core Audio error \(status)).") }
}

/// This Mac's clock in nanoseconds. Core Audio timestamps use the same clock.
func nowNs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    func read<T>(_ selector: AudioObjectPropertySelector,
                 _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                 initial: T) throws -> T {
        var where_ = address(selector, scope)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(self, &where_, 0, nil, &size, $0)
        }
        try check(status, "Reading an audio setting")
        return value
    }

    func readString(_ selector: AudioObjectPropertySelector) throws -> String {
        var where_ = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(self, &where_, 0, nil, &size, $0)
        }
        try check(status, "Reading an audio device name")
        guard let value else { throw AppError("An audio device has no name.") }
        return value.takeRetainedValue() as String
    }

    static func defaultOutput() throws -> AudioObjectID {
        let id = try system.read(kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(kAudioObjectUnknown))
        guard id != kAudioObjectUnknown else { throw AppError("This Mac has no sound output.") }
        return id
    }

    /// A list of devices, streams or other numbers.
    func objects(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var where_ = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &where_, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(self, &where_, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Time between Core Audio's output timestamp and the sound leaving the device.
    func outputLatencyNs() throws -> Int64 {
        let rate = try read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        guard rate > 0 else { throw AppError("The sound output has no sample rate.") }
        var frames = (try? read(kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput, initial: UInt32(0))) ?? 0
        if let first = objects(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput).first {
            frames += (try? first.read(kAudioStreamPropertyLatency, initial: UInt32(0))) ?? 0
        }
        return Int64(Double(frames) / rate * 1e9)
    }
}
