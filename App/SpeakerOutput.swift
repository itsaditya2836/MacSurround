import CoreAudio
import Foundation

/// Plays a `Player` through one of this Mac's sound outputs.
final class SpeakerOutput {
    private let player: Player
    /// Converts this Mac's clock to the source Mac's clock. Nil means "not known yet".
    private let toSourceTime: (Int64) -> Int64?
    private let device: Outputs.Device
    /// One number, read by the audio thread while the main thread may replace it.
    private let latency: UnsafeMutablePointer<Int64>
    private var proc: AudioDeviceIOProcID?
    private let scratch: UnsafeMutablePointer<Float>
    private static let maxFrames = 8_192

    init(player: Player, device: Outputs.Device, toSourceTime: @escaping (Int64) -> Int64?) {
        self.player = player
        self.device = device
        latency = .allocate(capacity: 1)
        latency.initialize(to: device.latencyNs)
        self.toSourceTime = toSourceTime
        scratch = .allocate(capacity: SpeakerOutput.maxFrames * 2)
        scratch.initialize(repeating: 0, count: SpeakerOutput.maxFrames * 2)
    }

    deinit {
        stop()
        scratch.deallocate()
        latency.deallocate()
    }

    /// Whether this can carry on with the device as it is now. A new latency is taken over at once.
    func fits(_ now: Outputs.Device) -> Bool {
        guard now.object == device.object, now.uid == device.uid, now.rate == device.rate else { return false }
        latency.pointee = now.latencyNs
        return true
    }

    func start() throws {
        stop()
        let device = self.device.object, rate = self.device.rate, latency = self.latency
        let player = self.player, toSourceTime = self.toSourceTime, scratch = self.scratch

        // Runs on the audio thread, so it must not wait for anything or allocate memory.
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, _, _, output, outputTime in
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), SpeakerOutput.maxFrames)
            let heard = Int64(AudioConvertHostTimeToNanos(outputTime.pointee.mHostTime)) + latency.pointee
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
            AudioDeviceStop(device.object, proc)
            AudioDeviceDestroyIOProcID(device.object, proc)
        }
        proc = nil
    }
}
