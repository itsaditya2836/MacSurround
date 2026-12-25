import Foundation

/// Audio travels in blocks of 240 stereo frames: 5 ms at 48 kHz, which fits in one network packet.
public let framesPerBlock = 240

public struct AudioBlock: Equatable {
    /// Changes every time the source starts, so a speaker knows to begin again.
    public var session: UInt32
    public var index: Int64
    /// When the first frame should be heard, in nanoseconds on the source Mac's clock.
    public var playTime: Int64
    public var sampleRate: UInt32
    /// Interleaved left/right, `framesPerBlock * 2` values.
    public var samples: [Int16]

    public init(session: UInt32, index: Int64, playTime: Int64, sampleRate: UInt32, samples: [Int16]) {
        self.session = session
        self.index = index
        self.playTime = playTime
        self.sampleRate = sampleRate
        self.samples = samples
    }
}

public struct SpeakerStats: Equatable {
    public var roundTripMs: Float
    /// How far playback is from where it should be.
    public var errorMs: Float
    /// How long audio waits in the speaker before it is played. Near zero means the delay is too short.
    public var bufferedMs: Float
    public var missingBlocks: UInt32
    public var lateBlocks: UInt32

    public init(roundTripMs: Float, errorMs: Float, bufferedMs: Float, missingBlocks: UInt32, lateBlocks: UInt32) {
        self.roundTripMs = roundTripMs
        self.errorMs = errorMs
        self.bufferedMs = bufferedMs
        self.missingBlocks = missingBlocks
        self.lateBlocks = lateBlocks
    }
}

/// What two connected Macs tell each other. It only ever travels through a `PairedChannel`.
public enum Packet: Equatable {
    case audio(AudioBlock)
    case ping(t1: Int64)
    case pong(t1: Int64, t2: Int64, t3: Int64)
    case stats(SpeakerStats)
    /// How long the speaker Mac's sound output takes, from handing it sound until it is heard, in microseconds.
    /// Sent with every `stats` since version 0.8. Version 0.7 ignores it, as it does every kind it does not know.
    case output(latencyUs: UInt32)
    /// The other side is ending the connection.
    case bye

    public func encoded() -> Data {
        var d = Data()
        d.reserveCapacity(1024)
        switch self {
        case .bye:
            d.append(0)
        case .audio(let b):
            d.append(1)
            d.put(b.session)
            d.put(b.index)
            d.put(b.playTime)
            d.put(b.sampleRate)
            b.samples.withUnsafeBytes { d.append(contentsOf: $0) }
        case .ping(let t1):
            d.append(2)
            d.put(t1)
        case .pong(let t1, let t2, let t3):
            d.append(3)
            d.put(t1)
            d.put(t2)
            d.put(t3)
        case .stats(let s):
            d.append(4)
            d.put(s.roundTripMs.bitPattern)
            d.put(s.errorMs.bitPattern)
            d.put(s.bufferedMs.bitPattern)
            d.put(s.missingBlocks)
            d.put(s.lateBlocks)
        case .output(let latency):
            d.append(5)
            d.put(latency)
        }
        return d
    }

    /// Returns nil for anything malformed.
    public init?(_ data: Data) {
        var r = Reader(data: data)
        guard let kind = r.take(UInt8.self) else { return nil }
        switch kind {
        case 0:
            self = .bye
        case 1:
            guard let session = r.take(UInt32.self), let index = r.take(Int64.self),
                  let playTime = r.take(Int64.self), let rate = r.take(UInt32.self),
                  index >= 0, index < 1 << 40, playTime >= 0, playTime < 1 << 60,
                  (8_000...192_000).contains(rate),
                  r.remaining == framesPerBlock * 4 else { return nil }
            var samples = [Int16](repeating: 0, count: framesPerBlock * 2)
            for i in samples.indices { samples[i] = r.take(Int16.self)! }
            self = .audio(AudioBlock(session: session, index: index, playTime: playTime, sampleRate: rate, samples: samples))
        case 2:
            guard let t1 = r.take(Int64.self) else { return nil }
            self = .ping(t1: t1)
        case 3:
            guard let t1 = r.take(Int64.self), let t2 = r.take(Int64.self), let t3 = r.take(Int64.self),
                  [t1, t2, t3].allSatisfy({ $0 >= 0 && $0 < 1 << 60 }) else { return nil }
            self = .pong(t1: t1, t2: t2, t3: t3)
        case 4:
            guard let a = r.take(UInt32.self), let b = r.take(UInt32.self), let c = r.take(UInt32.self),
                  let missing = r.take(UInt32.self), let late = r.take(UInt32.self) else { return nil }
            let v = [a, b, c].map { Float(bitPattern: $0) }
            guard v.allSatisfy({ $0.isFinite }) else { return nil }
            self = .stats(SpeakerStats(roundTripMs: v[0], errorMs: v[1], bufferedMs: v[2], missingBlocks: missing, lateBlocks: late))
        case 5:
            guard let latency = r.take(UInt32.self), latency <= 2_000_000 else { return nil }
            self = .output(latencyUs: latency)
        default:
            return nil
        }
    }
}

// Every supported Mac is little-endian; the conversions make that explicit.
extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    /// The same bytes counted from zero, which a slice is not.
    var rebased: Data { startIndex == 0 ? self : Data(self) }
}

struct Reader {
    let data: Data
    var offset = 0
    var remaining: Int { data.count - offset }

    init(data: Data) { self.data = data.rebased }

    mutating func take<T: FixedWidthInteger>(_ type: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard remaining >= size else { return nil }
        let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
        offset += size
        return T(littleEndian: value)
    }

    mutating func take(bytes count: Int) -> Data? {
        guard remaining >= count else { return nil }
        defer { offset += count }
        return data.dropFirst(offset).prefix(count).rebased
    }
}
