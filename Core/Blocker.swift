import Foundation

/// Cuts captured audio into numbered blocks and gives each one a steady timestamp.
public final class Blocker {
    public let session: UInt32
    public let sampleRate: Double
    private var index: Int64 = 0
    private var pending: [Float] = []
    /// Smoothed capture time of `pending`'s first frame.
    private var time: Double?
    private var origin: Int64 = 0

    public init(session: UInt32, sampleRate: Double) {
        self.session = session
        self.sampleRate = sampleRate
        pending.reserveCapacity(16_384)
    }

    /// Adds interleaved stereo captured at `hostTime`. Calls `emit` with each full block and its capture time.
    public func push(_ samples: UnsafeBufferPointer<Float>, hostTime: Int64, emit: (Int64, Int64, ArraySlice<Float>) -> Void) {
        if time == nil { origin = hostTime }
        let perFrame = 1e9 / sampleRate
        let measured = Double(hostTime - origin) - Double(pending.count / 2) * perFrame
        if let t = time, abs(measured - t) < 10_000_000 {
            // Hardware timestamps wobble slightly. Follow them slowly so the speakers do not.
            time = t + (measured - t) * 0.02
        } else {
            time = measured
        }

        pending.append(contentsOf: samples)
        let size = framesPerBlock * 2
        var start = 0
        while pending.count - start >= size {
            emit(index, origin + Int64(time!), pending[start..<(start + size)])
            index += 1
            start += size
            time! += Double(framesPerBlock) * perFrame
        }
        pending.removeFirst(start)
    }
}
