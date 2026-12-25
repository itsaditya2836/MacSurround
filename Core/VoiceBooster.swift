import Foundation

/// Makes speech stand out from music and effects.
///
/// Films put speech in the middle, equally in left and right, and spread music and effects to the sides. In each band
/// of the voice range this compares the middle with the sides, lifts the middle where it leads and lowers the rest.
/// Music that is also dead centre is lifted too: this cannot tell it from speech.
struct VoiceBooster {
    private struct Band {
        var middle: Biquad, side: Biquad
        var middlePower = 0.0, sidePower = 0.0
        var voice = 0.0
    }
    private struct Strength {
        /// Gain changes for the middle where it leads, for the middle elsewhere, and for the sides.
        var lift: Double, cut: Double, side: Double
    }

    private var bands: [Band]
    private var on: Glide
    private var strength = Strength(lift: 0, cut: 0, side: 0)
    private let follow: Double, rise: Double, fall: Double, ease: Double
    /// Neighbouring bands overlap, so each one gives a share.
    private static let share = 0.52

    init(sampleRate: Double) {
        let centres = [250, 370, 550, 815, 1_210, 1_790, 2_650, 3_930]
        bands = centres.map { f in
            let filter = Biquad(.bandPass, frequency: Double(f), q: 1.8, sampleRate: sampleRate)
            return Band(middle: filter, side: filter)
        }
        on = Glide(seconds: 0.08, sampleRate: sampleRate)
        follow = smoothing(0.025, sampleRate)
        rise = smoothing(0.015, sampleRate)
        fall = smoothing(0.12, sampleRate)
        ease = smoothing(0.03, sampleRate)
    }

    var isIdle: Bool { on.value == 0 }

    /// How strongly each band sounds like speech, from 0 to 1.
    var voices: [Double] { bands.map(\.voice) }
    /// Used by tests, to put speech and background separately through the gains that their mixture gets.
    var imitated: [Double]?

    mutating func process(_ left: inout Double, _ right: inout Double, _ setting: SoundSettings.Voices) {
        let target: Strength
        switch setting {
        case .off: target = strength
        case .low: target = Strength(lift: 0.3, cut: -0.25, side: -0.45)
        case .high: target = Strength(lift: 0.55, cut: -0.6, side: -0.85)
        }
        strength.lift += (target.lift - strength.lift) * ease
        strength.cut += (target.cut - strength.cut) * ease
        strength.side += (target.side - strength.side) * ease
        let amount = on.move(to: setting == .off ? 0 : 1)

        let middle = (left + right) / 2, side = (left - right) / 2
        var newMiddle = middle, newSide = side
        for i in bands.indices {
            let m = bands[i].middle.process(middle), s = bands[i].side.process(side)
            bands[i].middlePower += (m * m - bands[i].middlePower) * follow
            bands[i].sidePower += (s * s - bands[i].sidePower) * follow
            let total = bands[i].middlePower + bands[i].sidePower
            // Half means evenly spread. Hiss and silence are left alone.
            let lead = total > 1e-9 ? bands[i].middlePower / total : 0
            let voice = min(max((lead - 0.6) / 0.25, 0), 1)
            bands[i].voice += (voice - bands[i].voice) * (voice > bands[i].voice ? rise : fall)
            let v = imitated?[i] ?? bands[i].voice
            newMiddle += m * VoiceBooster.share * amount * (strength.cut + (strength.lift - strength.cut) * v)
            newSide += s * VoiceBooster.share * amount * strength.side
        }
        // With nothing switched on this adds exactly nothing.
        left = newMiddle + newSide
        right = newMiddle - newSide
    }
}
