import XCTest
@testable import Core

final class OutputTests: XCTestCase {
    let mac = OutputPlan.Device(uid: "mac", isBuiltIn: true), jbl = OutputPlan.Device(uid: "jbl", isBuiltIn: false), tv = OutputPlan.Device(uid: "tv", isBuiltIn: false)

    func own(_ chosen: String?, _ system: String?, _ connected: [OutputPlan.Device], _ taken: Set<String> = []) -> String? {
        OutputPlan.own(chosen: chosen, system: system, connected: connected, taken: taken)
    }
    func offers(_ chosen: String?, _ system: String?, _ connected: [OutputPlan.Device], _ taken: Set<String> = []) -> [String] {
        OutputPlan.offers(chosen: chosen, system: system, connected: connected, taken: taken)
    }

    func testOwnOutputFollowsMacOSOrTheChoice() {
        XCTAssertEqual(own(nil, "jbl", [mac, jbl]), "jbl")
        XCTAssertEqual(own("mac", "jbl", [mac, jbl]), "mac")
        // The chosen one is gone, and comes back.
        XCTAssertEqual(own("jbl", "mac", [mac]), "mac")
        XCTAssertEqual(own("jbl", "mac", [mac, jbl]), "jbl")
        // AirPlay is not offered, but macOS may be using it.
        XCTAssertEqual(own(nil, "airplay", [mac, jbl]), "airplay")
        XCTAssertNil(own(nil, nil, []))
    }

    func testMacOSSwitchingToASpeakerInTheRoom() {
        XCTAssertEqual(own(nil, "jbl", [mac, jbl], ["jbl"]), "mac")
        XCTAssertEqual(own(nil, "jbl", [tv, jbl], ["jbl"]), "tv")
        // Nothing else is left, so the Mac keeps it.
        XCTAssertEqual(own(nil, "jbl", [jbl], ["jbl"]), "jbl")
        XCTAssertEqual(own("jbl", "mac", [mac, jbl], ["jbl"]), "mac")
    }

    func testABluetoothSpeakerIsOfferedAtOnce() {
        // Also when macOS has already switched to it.
        XCTAssertEqual(offers(nil, "jbl", [mac, jbl]), ["jbl"])
        XCTAssertEqual(offers(nil, "mac", [mac, jbl, tv]), ["jbl", "tv"])
        XCTAssertEqual(offers("jbl", "mac", [mac, jbl]), ["mac"])
        XCTAssertEqual(offers(nil, "mac", [mac, jbl], ["jbl"]), [])
        XCTAssertEqual(offers(nil, "mac", [mac]), [])
        XCTAssertEqual(offers(nil, "jbl", [jbl]), [])
        XCTAssertEqual(offers("jbl", "mac", [mac, jbl], ["mac"]), [])
    }

    func testNoOutputIsEverUsedTwiceOrLost() {
        let all = [mac, jbl, tv]
        let some: [String?] = [nil, "mac", "jbl", "tv", "gone"]
        for bits in 0..<8 {
            let connected = all.enumerated().filter { bits >> $0.offset & 1 == 1 }.map(\.element)
            for takenBits in 0..<8 {
                let taken = Set(all.enumerated().filter { takenBits >> $0.offset & 1 == 1 }.map(\.element.uid))
                for chosen in some {
                    for system in some {
                        let mine = own(chosen, system, connected, taken)
                        let free = connected.contains { !taken.contains($0.uid) }
                        if free { XCTAssertFalse(taken.contains(mine ?? "")) }
                        let offered = offers(chosen, system, connected, taken)
                        // Adding any offer leaves this Mac an output of its own.
                        for o in offered { XCTAssertNotEqual(own(chosen, system, connected, taken.union([o])), o) }
                    }
                }
            }
        }
    }

    func testDelaySuitsTheSlowestSpeaker() {
        let builtIn = DelayPlan.Need(name: "This Mac", latencyMs: 24.5, isRemote: false)
        let bluetooth = DelayPlan.Need(name: "JBL", latencyMs: 160.9, isRemote: false)
        XCTAssertEqual(DelayPlan.choose(slider: 160, [builtIn]), .init(ms: 160))
        XCTAssertEqual(DelayPlan.choose(slider: 160, [builtIn, bluetooth]), .init(ms: 210, because: "JBL"))
        XCTAssertEqual(DelayPlan.choose(slider: 300, [builtIn, bluetooth]), .init(ms: 300))
        XCTAssertEqual(DelayPlan.choose(slider: 30, []), .init(ms: 30))
        // Playing earlier to make up for a late speaker needs the sound earlier.
        XCTAssertEqual(DelayPlan.Need(name: "JBL", latencyMs: 160.9, trimMs: -80, isRemote: false).leastMs, 290)
        XCTAssertEqual(DelayPlan.Need(name: "JBL", latencyMs: 160.9, trimMs: 80, isRemote: true).leastMs, 150)
        XCTAssertEqual(DelayPlan.Need(name: "odd", latencyMs: 2_000, trimMs: -250, isRemote: true).leastMs, DelayPlan.mostMs)
    }

    func testOutputPacket() {
        let data = Packet.output(latencyUs: 160_930).encoded()
        XCTAssertEqual(Array(data), [5, 0xA2, 0x74, 0x02, 0x00])
        XCTAssertEqual(Packet(data), .output(latencyUs: 160_930))
        XCTAssertEqual(Packet(Data([5, 0x80, 0x84, 0x1E, 0x00])), .output(latencyUs: 2_000_000))
        XCTAssertNil(Packet(Data([5, 0x81, 0x84, 0x1E, 0x00])))
        XCTAssertNil(Packet(Data([5, 1, 2, 3])))
    }

    /// Two speakers in a room with an echo, the second one late by `ms`.
    func testLargeOffsetsAreMeasured() throws {
        let rate = 48_000.0, seconds = 12
        for ms in [-250.0, -180, -90, 0, 90, 180, 250] {
            for (a, b) in [(Float(0.3), Float(0.3)), (0.5, 0.03), (0.03, 0.5)] {
                var mic = [Float](repeating: 0, count: Int(rate) * seconds)
                var noise = SystemRandomNumberGenerator()
                for i in mic.indices { mic[i] = Float.random(in: -0.002...0.002, using: &noise) }
                func add(_ chirp: SyncTest.Chirp, _ level: Float, _ shift: Int) {
                    for n in 0..<Int64(Int(rate) * seconds / framesPerBlock) {
                        let block = SyncTest.block(n, chirp, sampleRate: rate)
                        for i in 0..<framesPerBlock where block[i * 2] != 0 {
                            for (late, part) in [(0, Float(1)), (530, 0.6), (3_100, 0.25)] {
                                let at = Int(n) * framesPerBlock + i + shift + late
                                if mic.indices.contains(at) { mic[at] += Float(block[i * 2]) / 32_768 * level * part }
                            }
                        }
                    }
                }
                add(.source, a, 14_000)
                add(.speaker, b, 14_000 + Int(ms * rate / 1000))
                let r = try XCTUnwrap(SyncTest.analyze(mic, sampleRate: rate), "\(ms) \(a) \(b)")
                XCTAssertEqual(r.offsetMs, ms, accuracy: 0.1, "\(a) \(b)")
                XCTAssertTrue(r.isSteady)
            }
        }
    }

    /// The delay grows by 130 ms while a tone plays: no jump between two neighbouring values, and no gap for long.
    func testChangingTheDelayDoesNotClick() {
        for change in [130_000_000, -90_000_000] as [Int64] {
            let player = Player(), rate = 48_000.0
            var out = [Float](repeating: 0, count: 1_024), all: [Float] = []
            var delay: Int64 = 250_000_000, sent: Int64 = 0
            for cycle in 0..<200 {
                let now = Int64(Double(cycle * 512) / rate * 1e9)
                if cycle == 100 { delay += change }
                while sent * 5_000_000 <= now {
                    var samples: [Int16] = []
                    for i in 0..<framesPerBlock {
                        let v = Int16(sin(Double(Int(sent) * framesPerBlock + i) * 2 * .pi * 200 / rate) * 16_000)
                        samples += [v, v]
                    }
                    player.insert(AudioBlock(session: 1, index: sent, playTime: sent * 5_000_000 + delay, sampleRate: 48_000, samples: samples))
                    sent += 1
                }
                player.render(into: &out, frames: 512, deviceRate: rate, sourceTime: now)
                all += stride(from: 0, to: 1_024, by: 2).map { out[$0] }
            }
            // A 200 Hz tone at half level moves 0.013 a sample, and the fades add 0.008.
            let steps = zip(all.dropFirst(), all).map { abs($0 - $1) }
            XCTAssertLessThan(steps.max()!, 0.025)
            let after = all[(110 * 512)...]
            XCTAssertGreaterThan(after.map(abs).max()!, 0.45)
        }
    }
}
