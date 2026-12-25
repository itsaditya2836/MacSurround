import Foundation

/// A place in the room, in metres. On the map, x grows to the right and y grows downwards.
public struct Place: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: Place) -> Double { hypot(x - other.x, y - other.y) }
}

/// How much of the movie's left and right channels one Mac plays.
public struct Mix: Equatable, Sendable {
    public var left: Float
    public var right: Float
    /// Plays the movie's left and right as they are, instead of one combined sound.
    public var stereo: Bool

    public init(left: Float, right: Float, stereo: Bool = false) {
        self.left = left
        self.right = right
        self.stereo = stereo
    }

    func scaled(_ gain: Float) -> Mix { Mix(left: left * gain, right: right * gain, stereo: stereo) }

    /// Adds more of one side, turned down if needed so it cannot distort.
    func adding(left l: Float, right r: Float) -> Mix {
        let sum = Mix(left: left + l, right: right + r)
        return sum.scaled(1 / max(1, abs(sum.left) + abs(sum.right)))
    }
}

public enum Role: String, Equatable, Sendable {
    case centre = "Centre"
    case left = "Left"
    case right = "Right"
    case rearLeft = "Rear left"
    case rearRight = "Rear right"
    case rear = "Rear"
    case full = "Full mix"

    /// The role for a place at this many degrees from straight ahead, negative to the left.
    public init(angle: Double) {
        switch abs(angle) {
        case ...10: self = .centre
        case ...110: self = angle < 0 ? .left : .right
        case ...165: self = angle < 0 ? .rearLeft : .rearRight
        default: self = .rear
        }
    }
}

/// Turns the room map into what each Mac plays.
public struct Room: Equatable, Sendable {
    public struct Speaker: Equatable, Sendable {
        public var place: Place
        public var volume: Float
        public var fullMix: Bool

        public init(place: Place, volume: Float = 1, fullMix: Bool = false) {
            self.place = place
            self.volume = volume
            self.fullMix = fullMix
        }
    }

    public struct Output: Equatable, Sendable {
        public var role: Role
        public var mix: Mix
        /// Extra wait so sound from nearer Macs reaches the seat together with sound from the farthest one.
        public var delayNs: Int64
        public var distance: Double
        /// The part of `mix` that comes from distance and volume.
        public var level: Float

        /// How much of a deep note in the middle of the movie this Mac plays, before its volume.
        var depth: Float {
            guard level > 0 else { return 0 }
            return (mix.stereo ? mix.left : abs(mix.left + mix.right)) / level
        }
    }

    /// How loud one Mac must play the deep sound to stand in for all of `outputs`, on top of its own level.
    /// Kept to twice the normal level, because a small speaker cannot do more.
    public static func deepLevel(replacing outputs: [Output]) -> Float {
        min(max(outputs.reduce(0) { $0 + $1.depth * $1.depth }.squareRoot(), 1), 2)
    }

    public var seat: Place

    public init(seat: Place) { self.seat = seat }

    /// What each Mac plays, in the same order as `macs`.
    public func outputs(for macs: [Speaker]) -> [Output] {
        guard !macs.isEmpty else { return [] }
        let distances = macs.map { max(0.3, $0.place.distance(to: seat)) }
        let angles = macs.map { angle(of: $0.place) }
        let farthest = distances.max()!

        var mixes = angles.map(Room.mix)
        var roles = angles.map(Role.init(angle:))
        for i in macs.indices where macs[i].fullMix || macs.count == 1 {
            mixes[i] = Mix(left: 1, right: 1, stereo: true)
            if macs[i].fullMix { roles[i] = .full }
        }

        // If a side has no Mac in front or beside you, the nearest one to it takes that side over as well, so none
        // of the movie's sound goes missing.
        if macs.count > 1, !macs.contains(where: \.fullMix) {
            let hasLeft = angles.contains { $0 < -10 && $0 >= -110 }
            let hasRight = angles.contains { $0 > 10 && $0 <= 110 }
            let front = angles.indices.min { abs(angles[$0]) < abs(angles[$1]) }!
            if !hasLeft, !hasRight {
                mixes[front] = Mix(left: 1, right: 1, stereo: true)
            } else if !hasLeft {
                mixes[front] = mixes[front].adding(left: 0.5, right: 0)
            } else if !hasRight {
                mixes[front] = mixes[front].adding(left: 0, right: 0.5)
            }
        }

        return macs.indices.map { i in
            // A Mac at half the distance sounds twice as loud, so turn nearer ones down to match.
            let level = Float(max(0.25, distances[i] / farthest)) * min(max(macs[i].volume, 0), 1)
            return Output(role: roles[i], mix: mixes[i].scaled(level),
                          delayNs: Int64((farthest - distances[i]) / 343 * 1e9), distance: distances[i], level: level)
        }
    }

    /// Degrees from straight ahead, negative to the left, as heard from the seat. Ahead is the top of the map.
    public func angle(of place: Place) -> Double {
        let x = place.x - seat.x, y = place.y - seat.y
        guard hypot(x, y) > 0.01 else { return 0 }
        return atan2(x, -y) * 180 / .pi
    }

    /// Between these angles the mix changes gradually, so dragging a Mac never makes its sound jump.
    static func mix(at angle: Double) -> Mix {
        // Near side and far side of the movie. Behind the seat the far side is subtracted, which removes most of
        // the dialogue (equal on both sides) and leaves the surrounding sound.
        let points: [(angle: Double, near: Double, far: Double)] = [
            (0, 0.5, 0.5), (10, 0.5, 0.5), (35, 1, 0), (100, 1, 0), (140, 0.65, -0.35), (180, 0.5, -0.5),
        ]
        let a = min(abs(angle), 180)
        let i = points.lastIndex { $0.angle <= a }!
        let p = points[i], q = points[min(i + 1, points.count - 1)]
        let t = q.angle > p.angle ? (a - p.angle) / (q.angle - p.angle) : 0
        let near = Float(p.near + (q.near - p.near) * t), far = Float(p.far + (q.far - p.far) * t)
        return angle < 0 ? Mix(left: near, right: far) : Mix(left: far, right: near)
    }
}

/// Applies a mix to audio, gliding to a new one over a block so changes never click.
public final class Mixer {
    private var current: Mix?
    private var deep: Float = 0
    private var limiter = Limiter()

    public init() {}

    /// The same for processed sound. `deepLevel` is how much of the split-off deep sound this Mac plays.
    public func apply(_ mix: Mix, to sound: ProcessedSound, deepLevel: Float = 0) -> [Int16] {
        guard sound.isProcessed || !limiter.isIdle else {
            deep = deepLevel
            return apply(mix, to: sound.main)
        }
        let from = matrix(current ?? mix), to = matrix(mix)
        current = mix
        let frames = sound.main.count / 2
        // Handing the deep sound to another Mac takes about as long as switching a feature on.
        let step = 2 / Float(0.06 * sound.sampleRate)
        var out = [Float](repeating: 0, count: frames * 2)
        sound.main.withUnsafeBufferPointer { s in
            for i in 0..<frames {
                let t = Float(i + 1) / Float(frames)
                deep += min(max(deepLevel - deep, -step), step)
                let l = s[i * 2].isFinite ? s[i * 2] : 0, r = s[i * 2 + 1].isFinite ? s[i * 2 + 1] : 0
                let b = sound.deep.isEmpty ? 0 : sound.deep[i] * deep
                out[i * 2] = (from.0 + (to.0 - from.0) * t) * l + (from.1 + (to.1 - from.1) * t) * r + b
                out[i * 2 + 1] = (from.2 + (to.2 - from.2) * t) * l + (from.3 + (to.3 - from.3) * t) * r + b
            }
        }
        limiter.process(&out, active: sound.isProcessed, sampleRate: sound.sampleRate)
        return out.map { Int16(max(-1, min(1, $0)) * 32_767) }
    }

    /// `samples` is one block of interleaved stereo.
    public func apply(_ mix: Mix, to samples: ArraySlice<Float>) -> [Int16] {
        let from = matrix(current ?? mix), to = matrix(mix)
        current = mix
        let frames = samples.count / 2
        var out = [Int16](repeating: 0, count: frames * 2)
        samples.withUnsafeBufferPointer { s in
            for i in 0..<frames {
                let t = Float(i + 1) / Float(frames)
                let l = s[i * 2].isFinite ? s[i * 2] : 0, r = s[i * 2 + 1].isFinite ? s[i * 2 + 1] : 0
                let a = (from.0 + (to.0 - from.0) * t) * l + (from.1 + (to.1 - from.1) * t) * r
                let b = (from.2 + (to.2 - from.2) * t) * l + (from.3 + (to.3 - from.3) * t) * r
                out[i * 2] = Int16(max(-1, min(1, a)) * 32_767)
                out[i * 2 + 1] = Int16(max(-1, min(1, b)) * 32_767)
            }
        }
        return out
    }

    private func matrix(_ m: Mix) -> (Float, Float, Float, Float) {
        m.stereo ? (m.left, 0, 0, m.right) : (m.left, m.right, m.left, m.right)
    }
}
