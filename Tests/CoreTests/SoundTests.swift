import XCTest
@testable import Core

final class SoundTests: XCTestCase {
    let rates = [44_100.0, 48_000.0, 96_000.0]
    let everything = SoundSettings(voices: .high, nightMode: true, splitsDeep: true)

    // MARK: Test sounds

    /// Interleaved stereo from a function of time.
    func sound(_ seconds: Double, _ rate: Double = 48_000, _ f: (Double) -> (Double, Double)) -> [Float] {
        let frames = Int(seconds * rate) / framesPerBlock * framesPerBlock
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let (l, r) = f(Double(i) / rate)
            out[i * 2] = Float(l)
            out[i * 2 + 1] = Float(r)
        }
        return out
    }

    func tone(_ hz: Double, _ level: Double, seconds: Double = 3, rate: Double = 48_000) -> [Float] {
        sound(seconds, rate) { t in (level * sin(2 * .pi * hz * t), level * sin(2 * .pi * hz * t)) }
    }

    func noise(_ level: Double, seconds: Double = 4, rate: Double = 48_000, seed: UInt64 = 5) -> [Float] {
        var random = SeededRandom(state: seed)
        return sound(seconds, rate) { _ in
            (Double.random(in: -level...level, using: &random), Double.random(in: -level...level, using: &random))
        }
    }

    /// Something like speech: a buzz with formants in syllables, with a pause in every second. The same in both channels.
    func speech(_ level: Double, seconds: Double = 4, rate: Double = 48_000) -> [Float] {
        sound(seconds, rate) { t in
            guard t.truncatingRemainder(dividingBy: 1) < 0.7 else { return (0, 0) }
            var v = 0.0
            for k in 1...28 {
                let f = 140.0 * Double(k)
                let shape = exp(-pow((f - 600) / 350, 2)) + 0.6 * exp(-pow((f - 1_700) / 400, 2)) + 0.35 * exp(-pow((f - 2_700) / 500, 2))
                v += shape * sin(2 * .pi * f * t + Double(k * k))
            }
            let syllable = pow(sin(.pi * 4.3 * t), 2)
            return (v * level * syllable, v * level * syllable)
        }
    }

    func run(_ x: [Float], _ settings: SoundSettings, rate: Double = 48_000) -> (main: [Float], deep: [Float]) {
        let processor = SoundProcessor(sampleRate: rate)
        var main: [Float] = [], deep: [Float] = []
        for start in stride(from: 0, to: x.count, by: framesPerBlock * 2) {
            let p = processor.process(x[start..<(start + framesPerBlock * 2)], settings)
            main += p.main
            deep += p.deep
        }
        return (main, deep)
    }

    /// Level in decibels, leaving out the start.
    func level(_ x: [Float], from: Double = 0.3) -> Double {
        let part = x[(Int(Double(x.count) * from) / 2 * 2)...]
        return 10 * log10(part.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(part.count) + 1e-20)
    }

    func largestStep(_ x: [Int16]) -> Int {
        (2..<x.count).map { abs(Int(x[$0]) - Int(x[$0 - 2])) }.max()!
    }

    // MARK: Off

    func testOffChangesNothing() {
        let mixes = [Mix(left: 1, right: 1, stereo: true), Mix(left: 0.7, right: 0), Mix(left: 0.65, right: -0.35), Mix(left: 0.3, right: 0.3)]
        let x = noise(1.2, seconds: 1)
        let processor = SoundProcessor(sampleRate: 48_000)
        let old = Mixer(), new = Mixer()
        for (n, start) in stride(from: 0, to: x.count, by: 480).enumerated() {
            let slice = x[start..<(start + 480)], mix = mixes[n / 10 % mixes.count]
            XCTAssertEqual(new.apply(mix, to: processor.process(slice, SoundSettings()), deepLevel: 1), old.apply(mix, to: slice))
        }
    }

    func testSwitchingOffComesBackToExactlyTheOriginal() {
        let x = noise(0.9, seconds: 3)
        let processor = SoundProcessor(sampleRate: 48_000), old = Mixer(), new = Mixer()
        let mix = Mix(left: 1, right: 1, stereo: true)
        for start in stride(from: 0, to: x.count, by: 480) {
            let slice = x[start..<(start + 480)]
            let a = new.apply(mix, to: processor.process(slice, start < x.count / 4 ? everything : SoundSettings()), deepLevel: 1)
            let b = old.apply(mix, to: slice)
            if start > x.count * 3 / 4 { XCTAssertEqual(a, b) }
        }
    }

    // MARK: Clearer voices

    /// How much further speech stands above a background, in decibels. Both go separately through the gains their mixture gets.
    func voiceGain(_ voice: [Float], _ background: [Float], _ setting: SoundSettings.Voices, rate: Double = 48_000) -> (better: Double, louder: Double) {
        var leader = VoiceBooster(sampleRate: rate), a = leader, b = leader
        var voiceOut = voice, backOut = background, mixed = voice, mixedOut = voice
        for i in 0..<(voice.count / 2) {
            mixed[i * 2] += background[i * 2]
            mixed[i * 2 + 1] += background[i * 2 + 1]
            var l = Double(mixed[i * 2]), r = Double(mixed[i * 2 + 1])
            leader.process(&l, &r, setting)
            (mixedOut[i * 2], mixedOut[i * 2 + 1]) = (Float(l), Float(r))
            a.imitated = leader.voices
            b.imitated = leader.voices
            (l, r) = (Double(voice[i * 2]), Double(voice[i * 2 + 1]))
            a.process(&l, &r, setting)
            (voiceOut[i * 2], voiceOut[i * 2 + 1]) = (Float(l), Float(r))
            (l, r) = (Double(background[i * 2]), Double(background[i * 2 + 1]))
            b.process(&l, &r, setting)
            (backOut[i * 2], backOut[i * 2 + 1]) = (Float(l), Float(r))
        }
        let better = inVoiceRange(voiceOut, rate) - inVoiceRange(backOut, rate) - inVoiceRange(voice, rate) + inVoiceRange(background, rate)
        return (better, level(mixedOut) - level(mixed))
    }

    func inVoiceRange(_ x: [Float], _ rate: Double) -> Double {
        var out = x
        for c in 0..<2 {
            var high = Biquad(.highPass, frequency: 250, q: 0.707, sampleRate: rate)
            var low = Biquad(.lowPass, frequency: 4_000, q: 0.707, sampleRate: rate)
            for i in 0..<(x.count / 2) { out[i * 2 + c] = Float(low.process(high.process(Double(x[i * 2 + c])))) }
        }
        return level(out)
    }

    /// Noise with this share of its power in the middle. Films keep most music and effects at the sides.
    func background(_ level: Double, middle: Double, rate: Double) -> [Float] {
        var x = noise(level, rate: rate)
        for i in 0..<(x.count / 2) {
            let m = (x[i * 2] + x[i * 2 + 1]) / 2 * Float((2 * middle).squareRoot())
            let s = (x[i * 2] - x[i * 2 + 1]) / 2 * Float((2 * (1 - middle)).squareRoot())
            (x[i * 2], x[i * 2 + 1]) = (m + s, m - s)
        }
        return x
    }

    func testVoicesStandOut() {
        for rate in rates {
            let voice = speech(0.1, rate: rate)
            for (name, middle) in [("wide", 0.25), ("evenly spread", 0.5)] {
                let back = background(0.12, middle: middle, rate: rate)
                let low = voiceGain(voice, back, .low, rate: rate), high = voiceGain(voice, back, .high, rate: rate)
                print(String(format: "voices at %.0f Hz, %@ background: low %.1f dB clearer, %.1f dB louder; high %.1f dB clearer, %.1f dB louder",
                             rate, name, low.better, low.louder, high.better, high.louder))
                // Half of an evenly spread background is in the middle with the voice, where nothing can part them.
                XCTAssertEqual(low.better, middle < 0.5 ? 3.5 : 2.5, accuracy: 1)
                XCTAssertEqual(high.better, middle < 0.5 ? 6 : 4, accuracy: 1)
                XCTAssertLessThan(low.louder, 2)
                XCTAssertLessThan(high.louder, 2.5)
            }
        }
    }

    func testVoicesLeaveBassAlone() {
        XCTAssertEqual(level(run(tone(60, 0.2), .init(voices: .high)).main), level(tone(60, 0.2)), accuracy: 0.5)
    }

    // MARK: Night mode

    func testNightModeNarrowsTheRange() {
        for rate in rates {
            func after(_ db: Double) -> Double {
                let x = tone(1_000, pow(10, db / 20) * 2.0.squareRoot(), seconds: 4, rate: rate)
                return level(run(x, .init(nightMode: true), rate: rate).main, from: 0.6)
            }
            let loud = after(-8), quiet = after(-45), silent = after(-70)
            print(String(format: "night mode at %.0f Hz: -8 becomes %.1f, -45 becomes %.1f, -70 becomes %.1f dB", rate, loud, quiet, silent))
            XCTAssertLessThan(loud, -17)
            XCTAssertGreaterThan(quiet, -38)
            XCTAssertLessThanOrEqual(quiet, -35)
            XCTAssertEqual(silent, -70, accuracy: 0.3)
        }
    }

    func testNightModeDoesNotPump() {
        for hz in [110.0, 440, 3_000] {
            let out = run(tone(hz, 0.4, seconds: 5), .init(nightMode: true)).main
            let half = out.count / 2
            let levels = stride(from: half, to: out.count - 9_600, by: 9_600).map { level(Array(out[$0..<($0 + 9_600)]), from: 0) }
            XCTAssertLessThan(levels.max()! - levels.min()!, 0.3, "\(hz) Hz")
        }
    }

    func testNightModeKeepsTheStereoBalance() {
        let x = sound(3) { t in (0.4 * sin(2_000 * t), 0.1 * sin(2_000 * t)) }
        let out = run(x, .init(nightMode: true)).main
        for i in stride(from: out.count / 2, to: out.count, by: 2) { XCTAssertEqual(out[i], out[i + 1] * 4, accuracy: 1e-4) }
    }

    // MARK: Deep sound

    func testDeepAndHighPartsAddUp() {
        for rate in rates {
            for hz in [30.0, 60, 90, 120, 160, 240, 500, 5_000] {
                let x = tone(hz, 0.3, rate: rate)
                let out = run(x, .init(splitsDeep: true), rate: rate)
                var sum = out.main
                for i in 0..<out.deep.count {
                    sum[i * 2] += out.deep[i]
                    sum[i * 2 + 1] += out.deep[i]
                }
                XCTAssertEqual(level(sum), level(x), accuracy: 0.3, "\(hz) Hz at \(rate)")
            }
        }
        let low = level(run(tone(50, 0.3), .init(splitsDeep: true)).main) - level(tone(50, 0.3))
        print(String(format: "deep sound left on the other Macs at 50 Hz: %.1f dB", low))
        XCTAssertLessThan(low, -28)
    }

    /// A 50 Hz note through five Macs, as each one plays it.
    func testOneMacStandsInForAll() {
        let places = [(0.0, -2.0), (-1.5, -1.0), (1.5, -1.0), (-1.0, 1.5), (1.0, 1.5)]
        let outputs = Room(seat: Place(0, 0)).outputs(for: places.map { .init(place: Place($0.0, $0.1)) })
        let x = tone(50, 0.1)
        func power(chosen: Int?) -> [Double] {
            let processor = SoundProcessor(sampleRate: 48_000), mixers = outputs.map { _ in Mixer() }
            var played = [[Float]](repeating: [], count: outputs.count)
            for start in stride(from: 0, to: x.count, by: 480) {
                let p = processor.process(x[start..<(start + 480)], .init(splitsDeep: chosen != nil))
                for m in outputs.indices {
                    let deep = m == chosen ? outputs[m].level * Room.deepLevel(replacing: outputs) : 0
                    played[m] += mixers[m].apply(outputs[m].mix, to: p, deepLevel: deep).map { Float($0) / 32_767 }
                }
            }
            return played.map { pow(10, level($0) / 10) }
        }
        let every = power(chosen: nil).reduce(0, +)
        for chosen in outputs.indices {
            let one = power(chosen: chosen)
            let change = 10 * log10(one.reduce(0, +) / every)
            print(String(format: "deep sound from Mac %d: %.1f dB against every Mac, share %.1f%%", chosen + 1, change, 100 * one[chosen] / one.reduce(0, +)))
            // Turned down for a near Mac, like all of its sound.
            XCTAssertEqual(change, 20 * log10(Double(outputs[chosen].level)), accuracy: 2)
            XCTAssertGreaterThan(one[chosen] / one.reduce(0, +), 0.98)
        }
    }

    func testDeepSoundComesBackWhenTheMacGoes() {
        var g = DeepSoundGuard()
        var changes = 0, was = false, heard: Double? = 0
        for tick in 0..<600 {
            let now = Double(tick) / 10
            // Reports twice a second, one in three lost, then gone from 30 to 40 seconds.
            if tick % 5 == 0, tick % 15 != 0 { heard = now }
            if (300..<400).contains(tick) { heard = nil }
            g.update(now: now, lastHeard: heard)
            if g.isReady != was { changes += 1 }
            was = g.isReady
            if tick == 299 { XCTAssertTrue(g.isReady) }
            if tick == 301 { XCTAssertFalse(g.isReady) }
        }
        XCTAssertTrue(g.isReady)
        XCTAssertEqual(changes, 3)
        g.update(now: 62, lastHeard: 60)
        XCTAssertFalse(g.isReady)
    }

    // MARK: Everything

    func testSwitchingNeverClicks() {
        for rate in rates {
            for hz in [70.0, 700] {
                let x = tone(hz, 0.35, seconds: 6, rate: rate)
                let processor = SoundProcessor(sampleRate: rate), mixer = Mixer()
                let options: [SoundSettings] = [.init(), .init(voices: .low), .init(voices: .high), .init(nightMode: true), .init(),
                                                .init(splitsDeep: true), everything, .init(splitsDeep: true), .init(voices: .low), .init()]
                var out: [Int16] = []
                for (n, start) in stride(from: 0, to: x.count, by: 480).enumerated() {
                    let settings = options[n / 37 % options.count]
                    out += mixer.apply(Mix(left: 1, right: 1, stereo: true), to: processor.process(x[start..<(start + 480)], settings),
                                       deepLevel: n / 90 % 2 == 0 ? 1 : 0)
                }
                // The largest step a clean tone of twice the level would make.
                let smooth = 0.7 * 2 * sin(.pi * hz / rate) * 32_767
                XCTAssertLessThan(Double(largestStep(out)), smooth * 1.15 + 3, "\(hz) Hz at \(rate)")
            }
        }
    }

    func testNeverTooLoud() {
        var random = SeededRandom(state: 8)
        let x = sound(4) { t in
            let loud = Int(t * 3) % 2 == 0 ? 1.0 : 0.02
            let v = loud * (0.6 * sin(2 * .pi * 55 * t) + 0.5 * sin(2 * .pi * 900 * t)) + loud * Double.random(in: -0.4...0.4, using: &random)
            return (v, v)
        }
        let processor = SoundProcessor(sampleRate: 48_000), mixer = Mixer()
        var full = 0, count = 0
        for start in stride(from: 0, to: x.count, by: 480) {
            let out = mixer.apply(Mix(left: 1, right: 1, stereo: true), to: processor.process(x[start..<(start + 480)], everything), deepLevel: 2)
            count += out.count
            if start > 9_600 { full += out.filter { abs(Int($0)) >= 32_767 }.count }
        }
        print("samples at full scale: \(full) of \(count)")
        XCTAssertEqual(full, 0)
    }

    func testCaptureSizeDoesNotMatter() {
        let x = noise(0.4, seconds: 1)
        func through(_ sizes: [Int]) -> [Int16] {
            let blocker = Blocker(session: 1, sampleRate: 48_000), processor = SoundProcessor(sampleRate: 48_000), mixer = Mixer()
            var out: [Int16] = [], at = 0, n = 0
            while at < x.count {
                let end = min(x.count, at + sizes[n % sizes.count] * 2)
                Array(x[at..<end]).withUnsafeBufferPointer {
                    blocker.push($0, hostTime: Int64(at / 2) * 20_833) { _, _, slice in
                        out += mixer.apply(Mix(left: 0.8, right: 0.2), to: processor.process(slice, everything), deepLevel: 1)
                    }
                }
                at = end
                n += 1
            }
            return out
        }
        XCTAssertEqual(through([512]), through([7, 480, 1_023, 64]))
    }

    func testBadInputIsSafe() {
        var x = noise(0.3, seconds: 1)
        for (i, bad) in [Float.nan, .infinity, -.infinity, 1e30, -1e30].enumerated() { x[4_801 + i * 777] = bad }
        let out = run(x, everything)
        XCTAssertTrue(out.main.allSatisfy(\.isFinite))
        XCTAssertTrue(out.deep.allSatisfy(\.isFinite))
        XCTAssertLessThan(level(out.main, from: 0.7), -5)
    }

    func testFastEnough() {
        for rate in rates {
            let x = noise(0.3, seconds: 4, rate: rate), processor = SoundProcessor(sampleRate: rate), mixers = (0..<5).map { _ in Mixer() }
            var times: [Double] = []
            for start in stride(from: 0, to: x.count, by: 480) {
                let begin = DispatchTime.now().uptimeNanoseconds
                let p = processor.process(x[start..<(start + 480)], everything)
                for m in mixers { _ = m.apply(Mix(left: 0.7, right: 0.1), to: p, deepLevel: 1) }
                times.append(Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6)
            }
            times.sort()
            print(String(format: "time per block for five Macs at %.0f Hz: usually %.3f ms, slowest 1%% %.3f ms, of %.2f ms", rate,
                         times[times.count / 2], times[times.count * 99 / 100], 240_000 / rate))
            XCTAssertLessThan(times[times.count * 99 / 100], 240_000 / rate / 5)
        }
    }

    func testBassTestIsGentle() {
        let blocks = (0..<700).map { BassTest.block($0, level: 1, sampleRate: 48_000) }.flatMap { $0 }
        XCTAssertLessThan(blocks.map { abs(Int($0)) }.max()!, 12_000)
        XCTAssertLessThan(largestStep(blocks), 300)
        XCTAssertTrue(blocks.suffix(480).allSatisfy { $0 == 0 })
    }
}
