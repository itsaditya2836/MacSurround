import Foundation

/// The choices in the "Sound" section.
public struct SoundSettings: Equatable, Sendable {
    public enum Voices: String, Codable, CaseIterable, Sendable { case off, low, high }

    public var voices: Voices
    public var nightMode: Bool
    /// Takes the deep part out of the sound, for one Mac to play.
    public var splitsDeep: Bool

    public init(voices: Voices = .off, nightMode: Bool = false, splitsDeep: Bool = false) {
        self.voices = voices
        self.nightMode = nightMode
        self.splitsDeep = splitsDeep
    }
}

/// One block, ready for each Mac's `Mixer`.
public struct ProcessedSound {
    /// Interleaved stereo.
    public var main: ArraySlice<Float>
    /// The deep part of both channels together, one value per frame. Empty when nothing is split off.
    public var deep: [Float]
    public var sampleRate: Double
    /// False when `main` is exactly what was captured.
    public var isProcessed: Bool
}

/// Changes the captured sound once, before each Mac takes its part: voices, then night mode, then the deep sound.
/// It adds no delay. With every feature off, the sound passes through untouched.
public final class SoundProcessor {
    static let crossoverFrequency = 120.0

    private let sampleRate: Double
    private var voices: VoiceBooster
    private var night: NightMode
    private var left: Crossover, right: Crossover
    private var split: Glide

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        voices = VoiceBooster(sampleRate: sampleRate)
        night = NightMode(sampleRate: sampleRate)
        left = Crossover(frequency: Self.crossoverFrequency, sampleRate: sampleRate)
        right = left
        split = Glide(seconds: 0.08, sampleRate: sampleRate)
    }

    /// `samples` is interleaved stereo.
    public func process(_ samples: ArraySlice<Float>, _ settings: SoundSettings) -> ProcessedSound {
        let useVoices = settings.voices != .off || !voices.isIdle
        let useNight = settings.nightMode || !night.isIdle
        let useSplit = settings.splitsDeep || split.value > 0
        guard useVoices || useNight || useSplit else {
            return ProcessedSound(main: samples, deep: [], sampleRate: sampleRate, isProcessed: false)
        }

        let frames = samples.count / 2
        var main = [Float](repeating: 0, count: frames * 2)
        var deep = [Float](repeating: 0, count: useSplit ? frames : 0)
        samples.withUnsafeBufferPointer { s in
            for i in 0..<frames {
                var l = clean(s[i * 2]), r = clean(s[i * 2 + 1])
                if useVoices { voices.process(&l, &r, settings.voices) }
                if useNight { night.process(&l, &r, enabled: settings.nightMode) }
                if useSplit {
                    let amount = split.move(to: settings.splitsDeep ? 1 : 0)
                    let a = left.process(l), b = right.process(r)
                    l += (a.high - l) * amount
                    r += (b.high - r) * amount
                    deep[i] = Float((a.low + b.low) / 2 * amount)
                }
                main[i * 2] = Float(l)
                main[i * 2 + 1] = Float(r)
            }
        }
        // Start fresh the next time a feature is switched on.
        if useVoices, voices.isIdle { voices = VoiceBooster(sampleRate: sampleRate) }
        if useNight, night.isIdle { night = NightMode(sampleRate: sampleRate) }
        if useSplit, split.value == 0 {
            left = Crossover(frequency: Self.crossoverFrequency, sampleRate: sampleRate)
            right = left
        }
        return ProcessedSound(main: main[...], deep: deep, sampleRate: sampleRate, isProcessed: true)
    }

    /// One bad value would stay in the filters for good.
    @inline(__always) private func clean(_ x: Float) -> Double { x.isFinite ? Double(min(max(x, -4), 4)) : 0 }
}

/// Decides when the chosen Mac can be trusted with the deep sound. It loses it soon after going quiet, and gets it
/// back only after a steady connection, so a weak network does not make the bass come and go.
public struct DeepSoundGuard {
    private var steadySince: Double?
    public private(set) var isReady = false

    public init() {}

    /// Times in seconds. `lastHeard` is nil when the Mac is not connected.
    public mutating func update(now: Double, lastHeard: Double?) {
        guard let lastHeard, now - lastHeard < 1.6 else {
            steadySince = nil
            isReady = false
            return
        }
        let since = steadySince ?? now
        steadySince = since
        if now - since >= 4 { isReady = true }
    }
}

/// A short, gentle low sweep, for choosing by ear which Mac plays deep sound best.
public enum BassTest {
    public static let seconds = 3.0

    /// One block, counted from the start of the sweep. Silent once it is over.
    public static func block(_ index: Int64, level: Float, sampleRate: Double) -> [Int16] {
        var out = [Int16](repeating: 0, count: framesPerBlock * 2)
        for i in 0..<framesPerBlock {
            let t = (Double(index) * Double(framesPerBlock) + Double(i)) / sampleRate
            guard t >= 0, t < seconds else { continue }
            // 45 to 140 Hz.
            let cycles = 45 * t + (140 - 45) / (2 * seconds) * t * t
            let fade = min(1, min(t, seconds - t) / 0.25)
            let v = Int16(sin(2 * .pi * cycles) * 0.35 * fade * Double(min(max(level, 0), 1)) * 32_767)
            out[i * 2] = v
            out[i * 2 + 1] = v
        }
        return out
    }
}
