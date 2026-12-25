import Foundation

/// Keeps one Mac's sound from going over full level when a feature has made it louder.
struct Limiter {
    private static let ceiling: Float = 0.89

    private var gain: Float = 1
    /// How far it is switched on. The highest level allowed moves from 1 to `ceiling` with it.
    private var on: Float = 0

    var isIdle: Bool { on == 0 && gain > 0.9999 }

    /// `sound` is interleaved stereo. Looks ahead within it, so the gain is usually down before a peak arrives.
    mutating func process(_ sound: inout [Float], active: Bool, sampleRate: Double) {
        let frames = sound.count / 2
        guard frames > 0 else { return }
        let glide = 1 / Float(0.06 * sampleRate)
        let recover = Float(smoothing(0.15, sampleRate))
        let fall = 1 / Float(0.0015 * sampleRate)
        // Keeps the last part of the recovery from taking forever.
        let finish = 1 / Float(2 * sampleRate)

        var top = [Float](repeating: 1, count: frames)
        var wanted = [Float](repeating: 1, count: frames)
        for i in 0..<frames {
            on = active ? min(1, on + glide) : max(0, on - glide)
            top[i] = 1 - (1 - Limiter.ceiling) * on
            let peak = max(abs(sound[i * 2]), abs(sound[i * 2 + 1]))
            if peak > top[i] { wanted[i] = top[i] / peak }
        }
        // Start turning down early enough to arrive in time.
        for i in stride(from: frames - 2, through: 0, by: -1) { wanted[i] = min(wanted[i], wanted[i + 1] + fall) }
        for i in 0..<frames {
            if wanted[i] < gain {
                gain = max(wanted[i], gain - fall)
            } else {
                gain += min(wanted[i] - gain, max((1 - gain) * recover, finish))
            }
            sound[i * 2] = soften(sound[i * 2] * gain, top[i])
            sound[i * 2 + 1] = soften(sound[i * 2 + 1] * gain, top[i])
        }
        if on == 0, gain > 0.9999 { gain = 1 }
    }

    /// Rounds off what is left of a peak that came right at the start of a block.
    private func soften(_ x: Float, _ top: Float) -> Float {
        let over = abs(x) - top, room = 1 - top
        guard over > 0 else { return x }
        guard room > 0.0001 else { return x < 0 ? -1 : 1 }
        return (x < 0 ? -1 : 1) * (top + room * tanh(over / room))
    }
}
