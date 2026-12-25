import Foundation

/// Softens loud scenes and lifts quiet ones, with one gain for both channels so nothing moves in the room.
struct NightMode {
    /// Louder than this is turned down, to a quarter of the difference.
    private static let threshold = -24.0
    private static let mostLift = 9.0

    private var left: Biquad, right: Biquad
    private var power = 0.0
    private var gainDb = 0.0
    private var on: Glide
    private let powerUp: Double, powerDown: Double, down: Double, up: Double

    init(sampleRate: Double) {
        // Deep bass takes a lot of power without sounding loud, so it does not count.
        left = Biquad(.highPass, frequency: 100, q: 0.707, sampleRate: sampleRate)
        right = left
        on = Glide(seconds: 0.08, sampleRate: sampleRate)
        powerUp = smoothing(0.015, sampleRate)
        powerDown = smoothing(0.12, sampleRate)
        down = smoothing(0.012, sampleRate)
        // Decibels per sample when recovering.
        up = 10 / sampleRate
    }

    var isIdle: Bool { on.value == 0 }

    /// The change in decibels for sound of this level.
    static func change(for level: Double) -> Double {
        if level > threshold { return (threshold - level) * 0.75 }
        let lift = min((threshold - level) * 0.6, mostLift)
        // Fades out towards silence, so hiss is not brought up.
        return lift * min(max((level + 60) / 10, 0), 1)
    }

    mutating func process(_ l: inout Double, _ r: inout Double, enabled: Bool) {
        let a = left.process(l), b = right.process(r)
        let now = (a * a + b * b) / 2
        power += (now - power) * (now > power ? powerUp : powerDown)
        let level = 10 * log10(power + 1e-12)
        let target = NightMode.change(for: level)
        // Quick when it gets loud, slow when it gets quiet.
        if target < gainDb, level > -45 {
            gainDb += (target - gainDb) * down
        } else {
            gainDb += min(max(target - gainDb, -up), up)
        }
        let amount = on.move(to: enabled ? 1 : 0)
        guard amount > 0 else { return }
        let g = pow(10, gainDb * amount / 20)
        l *= g
        r *= g
    }
}
