import AVFoundation

final class MicrophoneRecorder {
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private let lock = Lock()

    func record(seconds: Double, done: @escaping (Result<([Float], Double), Error>) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                guard allowed else {
                    done(.failure(AppError("Measuring needs the microphone. Allow it in System Settings > Privacy & Security > Microphone.")))
                    return
                }
                self.begin(seconds, done)
            }
        }
    }

    private func begin(_ seconds: Double, _ done: @escaping (Result<([Float], Double), Error>) -> Void) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            done(.failure(AppError("This Mac has no microphone. Measure from a MacBook or iMac, or plug one in.")))
            return
        }
        lock.sync { samples.removeAll() }
        input.installTap(onBus: 0, bufferSize: 4_096, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let part = UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
            self.lock.sync { self.samples.append(contentsOf: part) }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            done(.failure(error))
            return
        }
        self.engine = engine
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            input.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
            done(.success((self.lock.sync { self.samples }, format.sampleRate)))
        }
    }
}
