import Foundation

/// The test sound: each Mac plays its own chirp once a second, half a second apart, and a microphone records both.
/// The source's chirp rises and the speaker's falls, so the recording shows which is which. Offsets up to 0.3 seconds
/// can be told apart, enough for Bluetooth.
public enum SyncTest {
    public struct Result: Equatable {
        /// Positive means the speaker Mac is late.
        public var offsetMs: Double
        /// How much the measurements moved around, from smallest to largest.
        public var spreadMs: Double
        /// The speaker's lateness for each chirp, in order.
        public var offsetsMs: [Double]
        /// How far each Mac's own chirps moved from a steady one per second. Shows which Mac is shifting.
        public var sourceSpreadMs: Double
        public var speakerSpreadMs: Double

        /// False when the chirps disagree, so the middle value cannot be trusted.
        public var isSteady: Bool { spreadMs < 2 }
    }

    public enum Chirp { case source, speaker }

    static func template(_ chirp: Chirp, sampleRate: Double) -> [Float] {
        let length = 0.008
        let count = Int(length * sampleRate)
        let sweep = 6_000.0 / length
        let from = chirp == .source ? 2_000.0 : 8_000.0
        let direction = chirp == .source ? 0.5 : -0.5
        var shape = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let cycles: Double = from * t + direction * sweep * t * t
            let window: Double = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(count - 1))
            shape[i] = Float(sin(2 * Double.pi * cycles) * window)
        }
        return shape
    }

    /// One block of the test sound, stereo.
    public static func block(_ index: Int64, _ chirp: Chirp, sampleRate: Double) -> [Int16] {
        let second = Int64(sampleRate)
        let start = chirp == .source ? 0 : second / 2
        let shape = template(chirp, sampleRate: sampleRate)
        var out = [Int16](repeating: 0, count: framesPerBlock * 2)
        for i in 0..<framesPerBlock {
            let frame = (index * Int64(framesPerBlock) + Int64(i)) % second - start
            guard frame >= 0, frame < Int64(shape.count) else { continue }
            let v = Int16(shape[Int(frame)] * 0.6 * 32_767)
            out[i * 2] = v
            out[i * 2 + 1] = v
        }
        return out
    }

    /// Finds both chirps in a mono recording. Nil if either Mac was not heard clearly.
    public static func analyze(_ recording: [Float], sampleRate: Double) -> Result? {
        let rate = Int(sampleRate)
        guard recording.count > rate * 5 else { return nil }
        let source = match(recording, template(.source, sampleRate: sampleRate))
        let speaker = match(recording, template(.speaker, sampleRate: sampleRate))

        // A loud chirp also partly matches the other Mac's template, so a much quieter Mac could be mistaken for
        // an echo of the loud one. Find the louder Mac first, then look for the other only in the gaps between.
        let sourceIsLouder = source.max()! >= speaker.max()!
        let loud = sourceIsLouder ? source : speaker
        let quiet = sourceIsLouder ? speaker : source

        let loudest = loud.indices.max { loud[$0] < loud[$1] }!
        let loudTimes = peaks(loud, near: stride(from: loudest % rate, to: loud.count, by: rate), slack: rate / 50)
        let gaps = loudTimes.compactMap { peak(quiet, near: $0 + rate / 2, slack: rate * 3 / 10) }
        guard let best = gaps.max(by: { quiet[$0] < quiet[$1] }) else { return nil }
        let quietTimes = peaks(quiet, near: stride(from: best % rate, to: quiet.count, by: rate), slack: rate / 50)

        var offsets: [Double] = []
        for a in loudTimes {
            guard let b = quietTimes.min(by: { abs($0 - a - rate / 2) < abs($1 - a - rate / 2) }) else { continue }
            let gap = Double(b - a) / sampleRate - 0.5
            if abs(gap) < 0.3 { offsets.append((sourceIsLouder ? gap : -gap) * 1000) }
        }
        guard offsets.count >= 4 else { return nil }
        func spread(_ times: [Int]) -> Double {
            let phases = times.map { t -> Double in
                let moved = Double(t - times[0]) / sampleRate
                return (moved - moved.rounded()) * 1000
            }
            return phases.max()! - phases.min()!
        }
        let sorted = offsets.sorted()
        return Result(offsetMs: sorted[sorted.count / 2], spreadMs: sorted.last! - sorted.first!, offsetsMs: offsets,
                      sourceSpreadMs: spread(sourceIsLouder ? loudTimes : quietTimes),
                      speakerSpreadMs: spread(sourceIsLouder ? quietTimes : loudTimes))
    }

    /// How strongly the recording matches the chirp at each moment.
    private static func match(_ x: [Float], _ shape: [Float]) -> [Float] {
        let n = x.count - shape.count
        var score = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { x in
            shape.withUnsafeBufferPointer { h in
                for i in 0..<n {
                    var sum: Float = 0
                    for j in 0..<h.count { sum += x[i + j] * h[j] }
                    score[i] = abs(sum)
                }
            }
        }
        return score
    }

    private static func peaks(_ score: [Float], near times: StrideTo<Int>, slack: Int) -> [Int] {
        times.compactMap { peak(score, near: $0, slack: slack) }
    }

    /// The first clear match around a moment, if it stands well clear of the surrounding noise.
    ///
    /// Sound bouncing off a wall can be louder than sound coming straight from the speaker, but it always arrives
    /// later. So this takes the earliest strong match, not the strongest.
    private static func peak(_ score: [Float], near centre: Int, slack: Int) -> Int? {
        let low = max(0, centre - slack), high = min(score.count, centre + slack)
        guard high - low > slack else { return nil }
        let best = (low..<high).max { score[$0] < score[$1] }!
        let average = score[low..<high].reduce(0, +) / Float(high - low)
        guard score[best] > average * 5 else { return nil }
        let first = (low...best).first { score[$0] > score[best] * 0.4 }!
        // Step from the edge of that match to its peak, about half a millisecond away at most.
        let nearby = min(score.count, first + 24)
        return (first..<nearby).max { score[$0] < score[$1] }
    }
}
