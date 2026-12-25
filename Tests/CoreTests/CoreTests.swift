import XCTest
@testable import Core

/// Repeatable random numbers, so a failure can be reproduced.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class CoreTests: XCTestCase {
    func testPacketsSurviveTheTrip() {
        let block = AudioBlock(session: 7, index: 99, playTime: 123_456_789, sampleRate: 48_000,
                               samples: (0..<480).map { Int16($0 * 50 - 12_000) })
        let stats = SpeakerStats(roundTripMs: 1, errorMs: -0.5, bufferedMs: 30, missingBlocks: 2, lateBlocks: 3)
        for p in [Packet.hello, .audio(block), .ping(t1: 5), .pong(t1: 1, t2: 2, t3: 3), .stats(stats)] {
            XCTAssertEqual(Packet(p.encoded()), p)
            XCTAssertLessThan(p.encoded().count, 1_400)
        }
    }

    func testBadPacketsAreRejected() {
        let good = Packet.audio(AudioBlock(session: 1, index: 1, playTime: 1, sampleRate: 48_000,
                                           samples: Array(repeating: 0, count: 480))).encoded()
        for n in 0..<good.count { XCTAssertNil(Packet(good.prefix(n))) }
        XCTAssertNil(Packet(good + [0]))
        var random = SeededRandom(state: 3)
        for _ in 0..<2_000 {
            _ = Packet(Data((0..<Int.random(in: 0...1_100, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }))
        }
    }

    func testClockEstimateOnBusyWiFi() {
        var random = SeededRandom(state: 1)
        func wifi() -> Double { 1.0e6 - log(Double.random(in: 1e-9...1, using: &random)) * 4e6 }
        let clock = ClockEstimator()
        var worst = 0.0
        for i in 0..<600 {
            let now = Double(i) * 1e8
            func source(_ t: Double) -> Double { t * (1 + 40e-6) + 5e12 }
            let there = now + wifi()
            let back = there + 50_000 + wifi()
            clock.add(t1: Int64(now), t2: Int64(source(there)), t3: Int64(source(there + 50_000)), t4: Int64(back))
            if i > 150 {
                let truth = source(back) - back
                worst = max(worst, abs(Double(clock.offset(atLocal: Int64(back))!) - truth))
            }
        }
        print("clock: worst error \(worst / 1e6) ms")
        XCTAssertLessThan(worst, 0.5e6)
    }

    /// Runs the whole path: capture, lossy Wi-Fi, clock estimate and playback on two Macs with different clocks,
    /// then "records" both with a microphone and measures the result the way the app does.
    func simulate(minutes: Double, delayMs: Double, loss: Double) -> (SyncTest.Result?, SpeakerStats) {
        var random = SeededRandom(state: 42)
        func wifi() -> Double { 1.5e6 - log(Double.random(in: 1e-9...1, using: &random)) * 3e6 }

        let drift = 35e-6, boot = 9e12
        func remoteToSource(_ t: Double) -> Double { t * (1 + drift) + boot }
        func sourceToRemote(_ t: Double) -> Double { (t - boot) / (1 + drift) }

        let start = boot + 1e9, end = start + minutes * 60e9
        let blocker = Blocker(session: 1, sampleRate: 48_000)
        let local = Player(), remote = Player(), clock = ClockEstimator()
        // Source hardware runs 20 ppm fast, the speaker's 30 ppm slow and at 44.1 kHz.
        let captureRate = 48_000 * (1 + 20e-6), remoteRate = 44_100 * (1 - 30e-6)

        var inFlight: [(Double, AudioBlock)] = []
        var captured = 0, localFrames = 0, remoteFrames = 0
        var nextPing = start
        let silence = [Float](repeating: 0, count: 1_024)
        var outL = [Float](repeating: 0, count: 1_024), outR = outL
        // The microphone hears the last 10 seconds, on a perfect 48 kHz clock.
        let micStart = end - 10e9
        var mic = [Float](repeating: 0, count: 480_000)
        func record(_ value: Float, at t: Double) {
            let x = (t - micStart) * 48_000 / 1e9
            guard x >= 0, x < 479_999 else { return }
            let i = Int(x), f = Float(x - Double(i))
            mic[i] += value * (1 - f)
            mic[i + 1] += value * f
        }

        while true {
            let tCapture = start + Double(captured + 512) / captureRate * 1e9
            let tLocal = start + Double(localFrames) / captureRate * 1e9
            let tRemote = start + Double(remoteFrames) / remoteRate * 1e9 * (1 + drift)
            let t = min(tCapture, tLocal, tRemote, nextPing)
            if t > end { break }

            for (_, b) in inFlight.filter({ $0.0 <= t }) { remote.insert(b) }
            inFlight.removeAll { $0.0 <= t }

            if t == nextPing {
                nextPing += 1e8
                let there = t + wifi(), back = there + 5e4 + wifi()
                clock.add(t1: Int64(sourceToRemote(t)), t2: Int64(there), t3: Int64(there + 5e4), t4: Int64(sourceToRemote(back)))
            } else if t == tCapture {
                let stamp = start + Double(captured) / captureRate * 1e9 + Double.random(in: -50_000...50_000, using: &random)
                silence.withUnsafeBufferPointer { p in
                    blocker.push(p, hostTime: Int64(stamp)) { index, time, _ in
                        let play = time + Int64(delayMs * 1e6)
                        local.insert(AudioBlock(session: 1, index: index, playTime: play, sampleRate: 48_000,
                                                samples: SyncTest.block(index, .source, sampleRate: 48_000)))
                        let b = AudioBlock(session: 1, index: index, playTime: play, sampleRate: 48_000,
                                           samples: SyncTest.block(index, .speaker, sampleRate: 48_000))
                        // The app sends every block twice, 10 ms apart.
                        for again in [0.0, 10e6] where Double.random(in: 0...1, using: &random) > loss {
                            inFlight.append((t + again + wifi(), b))
                        }
                    }
                }
                captured += 512
            } else if t == tLocal {
                // Sound rendered now is heard 15 ms later.
                let heard = t + 15e6
                local.render(into: &outL, frames: 512, deviceRate: 48_000, sourceTime: Int64(heard))
                if heard > micStart { for i in 0..<512 { record(outL[i * 2], at: heard + Double(i) / captureRate * 1e9) } }
                localFrames += 512
            } else {
                let heard = t + 15e6
                let here = Int64(sourceToRemote(heard))
                remote.render(into: &outR, frames: 512, deviceRate: 44_100, sourceTime: clock.offset(atLocal: here).map { $0 + here })
                if heard > micStart {
                    for i in 0..<512 { record(outR[i * 2] * 0.3, at: heard + Double(i) / remoteRate * 1e9 * (1 + drift)) }
                }
                remoteFrames += 512
            }
        }
        for i in mic.indices { mic[i] += Float.random(in: -0.02...0.02, using: &random) }
        return (SyncTest.analyze(mic, sampleRate: 48_000), remote.stats(roundTripMs: clock.roundTripMs))
    }

    func testTwoMacsStayTogetherForThirtyMinutes() throws {
        let (result, stats) = simulate(minutes: 30, delayMs: 80, loss: 0.02)
        print("30 min: \(String(describing: result)) \(stats)")
        let r = try XCTUnwrap(result)
        XCTAssertLessThan(abs(r.offsetMs), 1)
        XCTAssertLessThan(r.spreadMs, 1)
    }

    func testHowShortTheDelayCanBe() {
        for delay in [40.0, 50, 60, 80, 120] {
            let (r, s) = simulate(minutes: 2, delayMs: delay, loss: 0.02)
            print("delay \(delay): \(String(describing: r?.offsetMs)) missing \(s.missingBlocks) late \(s.lateBlocks) of 24000")
        }
    }

    func testLateAudioCountsAsDropouts() {
        let player = Player()
        var out = [Float](repeating: 0, count: 1_024)
        for i in 0..<Int64(4) {
            player.insert(AudioBlock(session: 1, index: i, playTime: i * 5_000_000, sampleRate: 48_000,
                                     samples: Array(repeating: 100, count: 480)))
        }
        // Nothing more arrives, so playback runs past the newest block.
        for i in 0..<10 {
            player.render(into: &out, frames: 480, deviceRate: 48_000, sourceTime: Int64(i) * 10_000_000)
        }
        XCTAssertGreaterThan(player.stats(roundTripMs: 0).missingBlocks, 10)
    }

    func testAnalyzerHandlesOneMuchLouderMac() throws {
        for (sourceLevel, speakerLevel) in [(1.0, 0.05), (0.05, 1.0), (1.0, 1.0)] {
            for lateFrames in [-960, 0, 137, 4_800] {
                var random = SeededRandom(state: 9)
                var mic = (0..<480_000).map { _ in Float.random(in: -0.02...0.02, using: &random) }
                for i in 0..<Int64(1_900) {
                    let a = SyncTest.block(i, .source, sampleRate: 48_000), b = SyncTest.block(i, .speaker, sampleRate: 48_000)
                    for f in 0..<framesPerBlock {
                        let at = 9_600 + Int(i) * framesPerBlock + f
                        mic[at] += Float(a[f * 2]) / 32_768 * Float(sourceLevel)
                        mic[at + lateFrames] += Float(b[f * 2]) / 32_768 * Float(speakerLevel)
                    }
                }
                let r = try XCTUnwrap(SyncTest.analyze(mic, sampleRate: 48_000), "\(sourceLevel) \(speakerLevel) \(lateFrames)")
                XCTAssertEqual(r.offsetMs, Double(lateFrames) / 48, accuracy: 0.05)
            }
        }
    }

    /// Records chirps with a louder echo on some of them, and optionally a real shift partway through.
    func room(echo: Float, shiftFrames: Int) -> [Float] {
        var random = SeededRandom(state: 5)
        var mic = (0..<480_000).map { _ in Float.random(in: -0.01...0.01, using: &random) }
        for i in 0..<Int64(1_900) {
            let a = SyncTest.block(i, .source, sampleRate: 48_000), b = SyncTest.block(i, .speaker, sampleRate: 48_000)
            let second = Int(i) / 200
            for f in 0..<framesPerBlock {
                let at = 4_800 + Int(i) * framesPerBlock + f
                let late = 48 + (second >= 5 ? shiftFrames : 0)
                mic[at] += Float(a[f * 2]) / 32_768 * 0.5
                let v = Float(b[f * 2]) / 32_768 * 0.2
                mic[at + late] += v
                if second % 2 == 0 { mic[at + late + 624] += v * echo }
            }
        }
        return mic
    }

    func testLouderEchoIsIgnored() throws {
        let r = try XCTUnwrap(SyncTest.analyze(room(echo: 1.6, shiftFrames: 0), sampleRate: 48_000))
        XCTAssertEqual(r.offsetMs, 1, accuracy: 0.1)
        XCTAssertTrue(r.isSteady)
    }

    func testRealShiftIsReported() throws {
        let r = try XCTUnwrap(SyncTest.analyze(room(echo: 0, shiftFrames: 624), sampleRate: 48_000))
        XCTAssertFalse(r.isSteady)
        XCTAssertEqual(r.speakerSpreadMs, 13, accuracy: 0.2)
        XCTAssertLessThan(r.sourceSpreadMs, 0.2)
    }

    func testAnalyzerNeedsBothMacs() {
        var onlySource: [Float] = []
        for i in 0..<Int64(2_000) {
            let b = SyncTest.block(i, .source, sampleRate: 48_000)
            for f in 0..<framesPerBlock { onlySource.append(Float(b[f * 2]) / 32_768 + Float.random(in: -0.01...0.01)) }
        }
        XCTAssertNil(SyncTest.analyze(onlySource, sampleRate: 48_000))
    }
}
