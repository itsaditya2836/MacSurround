import Foundation

/// A second-order filter for one channel. Works in double precision, because low notes at high sample rates need it.
struct Biquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var z1 = 0.0, z2 = 0.0

    enum Kind { case lowPass, highPass, bandPass }

    init(_ kind: Kind, frequency: Double, q: Double, sampleRate: Double) {
        let w = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let alpha = sin(w) / (2 * q), c = cos(w), a0 = 1 + alpha
        switch kind {
        case .lowPass: (b0, b1, b2) = ((1 - c) / 2, 1 - c, (1 - c) / 2)
        case .highPass: (b0, b1, b2) = ((1 + c) / 2, -(1 + c), (1 + c) / 2)
        case .bandPass: (b0, b1, b2) = (alpha, 0, -alpha)
        }
        b0 /= a0; b1 /= a0; b2 /= a0
        a1 = -2 * c / a0
        a2 = (1 - alpha) / a0
    }

    @inline(__always) mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        // Silence would otherwise leave ever smaller numbers behind, which are slow to calculate with.
        if abs(z1) < 1e-18 { z1 = 0 }
        if abs(z2) < 1e-18 { z2 = 0 }
        return y
    }
}

/// Splits sound into a deep and a high part. Played together, the two parts sound as loud as the original at every pitch.
struct Crossover {
    private var low1: Biquad, low2: Biquad, high1: Biquad, high2: Biquad

    init(frequency: Double, sampleRate: Double) {
        let q = 0.5.squareRoot()
        low1 = Biquad(.lowPass, frequency: frequency, q: q, sampleRate: sampleRate)
        low2 = low1
        high1 = Biquad(.highPass, frequency: frequency, q: q, sampleRate: sampleRate)
        high2 = high1
    }

    @inline(__always) mutating func process(_ x: Double) -> (low: Double, high: Double) {
        (low2.process(low1.process(x)), high2.process(high1.process(x)))
    }
}

/// How far a feature is switched on, from 0 to 1. Moves in a straight line, so switching never clicks.
struct Glide {
    private(set) var value: Double
    private let step: Double

    init(_ value: Double = 0, seconds: Double, sampleRate: Double) {
        self.value = value
        step = 1 / (seconds * sampleRate)
    }

    @inline(__always) mutating func move(to target: Double) -> Double {
        if value < target { value = min(target, value + step) } else if value > target { value = max(target, value - step) }
        return value
    }
}

/// The share of the way to go each sample, for smoothing over a time.
func smoothing(_ seconds: Double, _ sampleRate: Double) -> Double { 1 - exp(-1 / (seconds * sampleRate)) }
