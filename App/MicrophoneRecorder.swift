import AVFoundation
import CoreAudio

/// Records with the Mac's built-in microphone, whatever the input in macOS is. Opening a Bluetooth headset's microphone
/// would drop its sound to call quality.
final class MicrophoneRecorder {
    private var samples: [Float] = []
    private let lock = Lock()

    /// Nil on a Mac without one, such as a Mac mini.
    static var builtIn: AudioObjectID? {
        AudioObjectID.system.objects(kAudioHardwarePropertyDevices).first {
            (try? $0.read(kAudioDevicePropertyTransportType, initial: UInt32(0))) == kAudioDeviceTransportTypeBuiltIn
                && !$0.objects(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty
        }
    }

    func record(seconds: Double, done: @escaping (Result<([Float], Double), Error>) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                guard allowed else {
                    done(.failure(AppError("Measuring needs the microphone. Allow it in System Settings > Privacy & Security > Microphone.")))
                    return
                }
                do { try self.begin(seconds, done) } catch { done(.failure(error)) }
            }
        }
    }

    private func begin(_ seconds: Double, _ done: @escaping (Result<([Float], Double), Error>) -> Void) throws {
        guard let device = Self.builtIn else { throw AppError("This Mac has no built-in microphone. Set Timing by ear.") }
        let rate = try device.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        lock.sync { samples.removeAll() }
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, DispatchQueue(label: "microphone")) { [weak self] _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let self, let first = buffers.first, first.mNumberChannels > 0,
                  let data = first.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = Int(first.mNumberChannels)
            self.lock.sync {
                for i in stride(from: 0, to: Int(first.mDataByteSize) / 4, by: channels) { self.samples.append(data[i]) }
            }
        }, "Opening the microphone")
        func close() {
            guard let proc else { return }
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        do { try check(AudioDeviceStart(device, proc), "Starting the microphone") } catch {
            close()
            throw error
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            close()
            done(.success((self.lock.sync { self.samples }, rate)))
        }
    }
}
