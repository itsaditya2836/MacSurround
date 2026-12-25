import XCTest
@testable import Core

final class RoomTests: XCTestCase {
    // The seat is in the middle, facing the top of the map. The playing Mac comes first.
    let room = Room(seat: Place(0, 0))

    func outputs(_ places: [(Double, Double)]) -> [Room.Output] {
        room.outputs(for: places.map { .init(place: Place($0.0, $0.1)) })
    }

    func testStartingLayouts() {
        XCTAssertEqual(outputs([(0, -2), (-1.5, -1)]).map(\.role), [.centre, .left])
        XCTAssertEqual(outputs([(0, -2), (-1.5, -1), (1.5, -1)]).map(\.role), [.centre, .left, .right])
        XCTAssertEqual(outputs([(0, -2), (-1.5, -1), (1.5, -1), (-1, 1.5), (1, 1.5)]).map(\.role),
                       [.centre, .left, .right, .rearLeft, .rearRight])
    }

    func testPlayingMacCanBeAnySide() {
        let pair = outputs([(-1.5, -1.5), (1.5, -1.5)])
        XCTAssertEqual(pair.map(\.role), [.left, .right])
        XCTAssertEqual(pair[0].mix, Mix(left: 1, right: 0))
        XCTAssertEqual(pair[1].mix, Mix(left: 0, right: 1))
        XCTAssertEqual(outputs([(1.5, -1.5), (-1.5, -1.5)]).map(\.role), [.right, .left])
    }

    func testNothingGoesMissing() {
        for places in [[(0.0, -2.0), (-1.5, -1.0)], [(0, -2), (0, 2)], [(1, -1), (1.5, -1)], [(-1, -1), (1, 1.5)], [(0, -2), (0.1, -2)]] {
            let o = outputs(places)
            XCTAssertGreaterThan(o.map { abs($0.mix.left) }.max()!, 0.2, "\(places)")
            XCTAssertGreaterThan(o.map { abs($0.mix.right) }.max()!, 0.2, "\(places)")
            for m in o.map(\.mix) where !m.stereo { XCTAssertLessThanOrEqual(abs(m.left) + abs(m.right), 1.001) }
        }
    }

    func testAloneItPlaysNormally() {
        for x in [-2.0, 0, 2] { XCTAssertEqual(outputs([(x, -1)])[0].mix, Mix(left: 1, right: 1, stereo: true)) }
    }

    func testSoundArrivesTogether() {
        for (o, place) in zip(outputs([(0, -2), (-1, 0), (3, 0)]), [Place(0, -2), Place(-1, 0), Place(3, 0)]) {
            let arrival = Double(o.delayNs) / 1e9 + place.distance(to: room.seat) / 343
            XCTAssertEqual(arrival, 3 / 343, accuracy: 1e-6)
        }
    }

    func testDraggingNeverJumpsOrClips() {
        var last = Room.mix(at: -179.9)
        for tenth in -1_798...1_799 {
            let m = Room.mix(at: Double(tenth) / 10)
            XCTAssertLessThan(abs(m.left - last.left) + abs(m.right - last.right), 0.02)
            XCTAssertLessThanOrEqual(abs(m.left) + abs(m.right), 1.001)
            last = m
        }
    }

    func testRearMacsPlayLittleDialogue() {
        let m = Room.mix(at: -140)
        XCTAssertLessThan(abs(m.left + m.right), 0.35)
    }

    func testMixerGlidesBetweenMixes() {
        let mixer = Mixer()
        let tone = [Float](repeating: 0.5, count: framesPerBlock * 2)
        _ = mixer.apply(Mix(left: 1, right: 0), to: tone[...])
        let out = mixer.apply(Mix(left: 0, right: 0), to: tone[...])
        for i in 1..<framesPerBlock { XCTAssertLessThan(abs(Int(out[i * 2]) - Int(out[i * 2 - 2])), 100) }
        XCTAssertEqual(out.last, 0)
        XCTAssertEqual(mixer.apply(Mix(left: 1, right: 1, stereo: true), to: [Float](repeating: .nan, count: 480)[...]).max(), 0)
    }
}
