import CoreAudio
import Foundation

/// Captures everything other apps play and silences them on this Mac, so this app can replay it in time.
final class SystemTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "capture", qos: .userInteractive)
    private(set) var sampleRate = 0.0

    deinit { stop() }

    /// `SpeakerOutput` must already be running, because macOS only knows about apps that are using sound.
    func start(_ received: @escaping (UnsafeBufferPointer<Float>, Int64) -> Void) throws {
        do {
            try open(received)
        } catch {
            stop()
            throw error
        }
    }

    private func open(_ received: @escaping (UnsafeBufferPointer<Float>, Int64) -> Void) throws {
        // Leaving ourselves out matters: otherwise the app would capture its own playback and feed back.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [try ownProcess()])
        description.uuid = UUID()
        description.name = "MacSurround"
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "Capturing sound")

        let format = try tap.read(kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32, format.mChannelsPerFrame == 2 else {
            throw AppError("macOS supplied sound in an unexpected format.")
        }
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0

        let output = try AudioObjectID.defaultOutput().readString(kAudioDevicePropertyDeviceUID)
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MacSurround capture",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            // Run all the time, not only while something is playing, so the test sounds always work.
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate), "Setting up capture")
        sampleRate = try aggregate.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        guard sampleRate >= 8_000, sampleRate <= 192_000 else { throw AppError("The capture sample rate is not usable.") }

        var joined: [Float] = []
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, queue) { _, input, inputTime, _, _ in
            // If the output device also has a microphone, its buffers come first. The tap is always last.
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let time = Int64(AudioConvertHostTimeToNanos(inputTime.pointee.mHostTime))
            if interleaved {
                guard let last = buffers.last, last.mNumberChannels == 2,
                      let data = last.mData?.assumingMemoryBound(to: Float.self) else { return }
                received(UnsafeBufferPointer(start: data, count: Int(last.mDataByteSize) / 8 * 2), time)
            } else {
                guard buffers.count >= 2,
                      let left = buffers[buffers.count - 2].mData?.assumingMemoryBound(to: Float.self),
                      let right = buffers[buffers.count - 1].mData?.assumingMemoryBound(to: Float.self) else { return }
                let frames = Int(buffers[buffers.count - 1].mDataByteSize) / 4
                joined.removeAll(keepingCapacity: true)
                for i in 0..<frames {
                    joined.append(left[i])
                    joined.append(right[i])
                }
                joined.withUnsafeBufferPointer { received($0, time) }
            }
        }, "Opening capture")
        try check(AudioDeviceStart(aggregate, proc), "Starting capture")
    }

    func stop() {
        if let proc {
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        proc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func ownProcess() throws -> AudioObjectID {
        var where_ = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(.system, &where_, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &id), "Finding this app")
        guard id != kAudioObjectUnknown else { throw AppError("macOS has not registered this app's sound yet. Try again.") }
        return id
    }
}
