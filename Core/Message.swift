import Foundation

/// Goes up whenever Macs with an older version could no longer understand each other. Version 1 had no protection, so
/// there is no way back to it.
public let protocolVersion: UInt8 = 2

/// Made up at random once per Mac. Not a secret: it says which pairing to use, and the pairing's key proves it.
public struct DeviceID: Hashable, Sendable, Codable {
    public let bytes: Data

    public init() { bytes = randomBytes(16) }

    public init?(_ data: Data) {
        guard data.count == 16 else { return nil }
        bytes = data.rebased
    }

    public init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count == 32 else { return nil }
        let bytes = stride(from: 0, to: 32, by: 2).compactMap { i in
            hex.utf8.allSatisfy { $0 != 0x2B && $0 != 0x2D } ? UInt8(String(decoding: digits[i..<(i + 2)], as: UTF8.self), radix: 16) : nil
        }
        self.init(Data(bytes))
    }

    public var hex: String { bytes.map { String(format: "%02x", $0) }.joined() }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let id = DeviceID(hex: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a device ID"))
        }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }
}

/// The outside of everything sent over the network: a marker, what it is, and its contents.
public struct Message {
    public enum Kind: UInt8 {
        // Pairing with a PIN, see Pairing.swift.
        case pairStep = 10, pairReply, pairFailed, pairCancel
        // Connecting to a paired Mac, see PairedChannel.swift.
        case hello = 20, challenge, proof, unknown
        /// Everything after that, see `PairedChannel`.
        case tagged = 30
    }

    static let magic: UInt32 = 0x3252_534D
    static let headerSize = 5

    public let kind: Kind
    public let body: Data

    static func make(_ kind: Kind, _ parts: Data...) -> Data {
        var d = Data()
        d.put(magic)
        d.append(kind.rawValue)
        for p in parts { d.append(p) }
        return d
    }

    /// Any device on the network could have sent this.
    public init?(_ data: Data) {
        guard data.count <= 1_500 else { return nil }
        var r = Reader(data: data)
        guard r.take(UInt32.self) == Message.magic, let kind = r.take(UInt8.self).flatMap(Kind.init) else { return nil }
        self.kind = kind
        body = r.take(bytes: r.remaining)!
    }

    /// True for anything sent by version 0.6 or earlier.
    public static func isFromOldVersion(_ data: Data) -> Bool {
        var r = Reader(data: data)
        return r.take(UInt32.self) == 0x3152_534D
    }
}

func randomBytes(_ count: Int) -> Data {
    var random = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
}
