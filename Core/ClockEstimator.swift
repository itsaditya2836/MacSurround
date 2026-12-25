import Foundation

/// Works out how far the source Mac's clock is from this Mac's clock.
///
/// Each ping gives one estimate, and Wi-Fi makes most of them wrong by a varying amount. Pings that came back
/// fastest were delayed least, so they count for most, and a line through them also captures the clocks' drift.
public final class ClockEstimator: @unchecked Sendable {
    private struct Sample {
        var local: Int64
        var offset: Int64
        var roundTrip: Int64
    }

    private struct Model {
        var local: Int64
        var offset: Double
        var slope: Double
        func offset(at t: Int64) -> Int64 { Int64((offset + slope * Double(t - local)).rounded()) }
    }

    private static let window: Int64 = 60_000_000_000

    /// Guards `model` and `bestRoundTrip` only, so the audio thread never waits for the calculation.
    private let lock = Lock()
    /// Guards `samples`. Never taken on the audio thread.
    private let work = Lock()
    private var samples: [Sample] = []
    private var model: Model?
    private var bestRoundTrip: Int64 = 0

    public init() {}

    public func reset() {
        work.sync {
            samples.removeAll()
            lock.sync { model = nil }
        }
    }

    /// `t1` and `t4` are this Mac's clock at send and receive; `t2` and `t3` are the source's.
    public func add(t1: Int64, t2: Int64, t3: Int64, t4: Int64) {
        let roundTrip = (t4 - t1) - (t3 - t2)
        guard t4 >= t1, t3 >= t2, roundTrip >= 0, roundTrip < 1_000_000_000 else { return }
        let sample = Sample(local: t1 + (t4 - t1) / 2, offset: ((t2 - t1) + (t3 - t4)) / 2, roundTrip: roundTrip)

        work.sync {
            // A Mac's clock pauses during sleep. A jump bigger than the network could cause means starting again.
            if let m = lock.sync({ model }), abs(sample.offset - m.offset(at: sample.local)) > roundTrip / 2 + 20_000_000 {
                samples.removeAll()
                lock.sync { model = nil }
            }
            samples.append(sample)
            samples.removeAll { sample.local - $0.local > ClockEstimator.window }
            fit()
        }
    }

    /// Source clock minus local clock, or nil until there are enough pings.
    public func offset(atLocal t: Int64) -> Int64? {
        lock.sync { model?.offset(at: t) }
    }

    public var roundTripMs: Float { lock.sync { Float(bestRoundTrip) / 1e6 } }

    private func fit() {
        guard samples.count >= 5 else { return }
        let base = samples.min { $0.roundTrip < $1.roundTrip }!

        // A ping can be wrong by up to half of its extra round-trip time, so trust falls quickly as that grows.
        var total = 0.0, mx = 0.0, my = 0.0
        let points = samples.map { s -> (x: Double, y: Double, w: Double) in
            let extra = Double(s.roundTrip - base.roundTrip) + 200_000
            return (Double(s.local - base.local), Double(s.offset - base.offset), 1 / (extra * extra))
        }
        for p in points {
            total += p.w
            mx += p.w * p.x
            my += p.w * p.y
        }
        mx /= total
        my /= total

        var slope = 0.0
        if samples.last!.local - samples.first!.local > 8_000_000_000 {
            var num = 0.0, den = 0.0
            for p in points {
                num += p.w * (p.x - mx) * (p.y - my)
                den += p.w * (p.x - mx) * (p.x - mx)
            }
            // Mac clocks differ by well under 200 parts per million.
            slope = min(max(num / den, -200e-6), 200e-6)
        }
        let fitted = Model(local: base.local + Int64(mx), offset: Double(base.offset) + my, slope: slope)
        lock.sync {
            model = fitted
            bestRoundTrip = base.roundTrip
        }
    }
}
