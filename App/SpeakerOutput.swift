import CoreAudio
import Foundation

/// Plays a `Player` through this Mac's current sound output.
final class SpeakerOutput {
    private let player: Player
    /// Converts this Mac's clock to the source Mac's clock. Nil means "not known yet".
    private let toSourceTime: (Int64) -> Int64?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let scratch: UnsafeMutablePointer<Float>
    private static let maxFrames = 8_192

    init(player: Player, toSourceTime: @escaping (Int64) -> Int64?) {
        self.player = player
        self.toSourceTime = toSourceTime
        scratch = .allocate(capacity: SpeakerOutput.maxFrames * 2)
        scratch.initialize(repeating: 0, count: SpeakerOutput.maxFrames * 2)
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    func start() throws {
        stop()
        let device = try AudioObjectID.defaultOutput()
        let rate = try device.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        let latency = try device.outputLatencyNs()
        let player = self.player, toSourceTime = self.toSourceTime, scratch = self.scratch

        // Runs on the audio thread, so it must not wait for anything or allocate memory.
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, _, _, output, outputTime in
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), SpeakerOutput.maxFrames)
            let heard = Int64(AudioConvertHostTimeToNanos(outputTime.pointee.mHostTime)) + latency
            player.render(into: scratch, frames: frames, deviceRate: rate, sourceTime: toSourceTime(heard))

            var channel = 0
            for buffer in buffers {
                let count = Int(buffer.mNumberChannels)
                guard count > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = min(frames, Int(buffer.mDataByteSize) / (4 * count))
                for c in 0..<count {
                    let from = channel + c
                    for i in 0..<n { data[i * count + c] = from < 2 ? scratch[i * 2 + from] : 0 }
                }
                channel += count
            }
        }, "Opening the sound output")
        self.device = device
        self.proc = proc
        do {
            try check(AudioDeviceStart(device, proc), "Starting the sound output")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
    }
}

/// Calls back when the Mac's sound output is switched, or the current output changes its sample rate.
final class OutputWatcher {
    private var block: AudioObjectPropertyListenerBlock?
    private var rateBlock: AudioObjectPropertyListenerBlock?
    private var device = AudioObjectID(kAudioObjectUnknown)

    init(_ changed: @escaping () -> Void) {
        rateBlock = { _, _ in changed() }
        watchRate()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.watchRate()
            changed()
        }
        self.block = block
        var where_ = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(.system, &where_, .main, block)
    }

    private func watchRate() {
        unwatchRate()
        guard let rateBlock, let now = try? AudioObjectID.defaultOutput() else { return }
        var where_ = address(kAudioDevicePropertyNominalSampleRate)
        AudioObjectAddPropertyListenerBlock(now, &where_, .main, rateBlock)
        device = now
    }

    private func unwatchRate() {
        guard let rateBlock, device != kAudioObjectUnknown else { return }
        var where_ = address(kAudioDevicePropertyNominalSampleRate)
        AudioObjectRemovePropertyListenerBlock(device, &where_, .main, rateBlock)
        device = AudioObjectID(kAudioObjectUnknown)
    }

    deinit {
        unwatchRate()
        guard let block else { return }
        var where_ = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(.system, &where_, .main, block)
    }
}
