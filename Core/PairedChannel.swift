import CryptoKit
import Foundation

// Connecting two Macs that are already paired.
//
// Three messages prove to each side that the other has the pairing's key, following SKID3 (Handbook of Applied
// Cryptography, 10.17; ISO/IEC 9798-4): each side makes up a random number and signs both with HMAC-SHA256. The same two
// numbers then give this connection its own keys, one per direction, so nothing recorded earlier can be used again.

private func label(_ side: String, _ from: DeviceID, _ to: DeviceID, _ nonces: Data) -> Data {
    Data("MacSurround \(side)".utf8) + Data([protocolVersion]) + from.bytes + to.bytes + nonces
}

private func derive(_ pairKey: SymmetricKey, _ use: Data, salt: Data = Data()) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: pairKey, salt: salt, info: use, outputByteCount: 32)
}

private func proofKey(_ pairKey: SymmetricKey) -> SymmetricKey { derive(pairKey, Data("MacSurround proof key".utf8)) }

/// The playing Mac's side.
public struct ConnectionRequest {
    public enum Answer {
        /// Send this proof until the first tagged packet arrives.
        case accepted(proof: Data, PairedChannel)
        /// The other Mac does not have this pairing, or has a different key for it. Anyone could have sent this, so it
        /// must only ever lead to asking for a PIN, never to forgetting the pairing.
        case needsPairing
    }

    public let hello: Data
    private let me: DeviceID
    private let other: DeviceID
    private let key: SymmetricKey
    private let nonce = randomBytes(32)

    public init(from me: DeviceID, to other: PairedMac) {
        self.me = me
        self.other = other.id
        key = other.key
        hello = Message.make(.hello, Data([protocolVersion]), me.bytes, other.id.bytes, nonce)
    }

    public func receive(_ data: Data) -> Answer? {
        guard let m = Message(data) else { return nil }
        switch m.kind {
        case .unknown:
            return m.body == nonce ? .needsPairing : nil
        case .challenge:
            guard m.body.count == 64 else { return nil }
            let nonces = nonce + m.body.prefix(32)
            let proofKey = proofKey(key)
            guard HMAC<SHA256>.isValidAuthenticationCode(m.body.suffix(32), authenticating: label("speaker", me, other, nonces), using: proofKey) else {
                return .needsPairing
            }
            let proof = Data(HMAC<SHA256>.authenticationCode(for: label("player", me, other, nonces), using: proofKey))
            return .accepted(proof: Message.make(.proof, proof), PairedChannel(key, from: me, to: other, nonces: nonces, playing: true))
        default:
            return nil
        }
    }
}

/// The speaker's side.
public struct ConnectionAnswer {
    public let other: DeviceID
    private let me: DeviceID
    private let key: SymmetricKey
    private let hello: Data
    private let nonces: Data
    public let challenge: Data

    public enum Opening {
        case known(ConnectionAnswer)
        /// Send this back.
        case unknown(Data)
    }

    public static func open(_ data: Data, me: DeviceID, key: (DeviceID) -> SymmetricKey?) -> Opening? {
        guard let m = Message(data), m.kind == .hello, m.body.count == 65 else { return nil }
        var r = Reader(data: m.body)
        guard r.take(UInt8.self) == protocolVersion, let other = r.take(bytes: 16).flatMap({ DeviceID($0) }),
              r.take(bytes: 16) == me.bytes, let nonce = r.take(bytes: 32) else { return nil }
        guard let key = key(other) else { return .unknown(Message.make(.unknown, nonce)) }
        return .known(ConnectionAnswer(data, me: me, other: other, key: key, nonce: nonce))
    }

    private init(_ hello: Data, me: DeviceID, other: DeviceID, key: SymmetricKey, nonce: Data) {
        self.hello = hello
        self.me = me
        self.other = other
        self.key = key
        let mine = randomBytes(32)
        nonces = nonce + mine
        let code = Data(HMAC<SHA256>.authenticationCode(for: label("speaker", other, me, nonces), using: proofKey(key)))
        challenge = Message.make(.challenge, mine, code)
    }

    /// A copy of the request that was already answered.
    public func isRepeat(_ data: Data) -> Bool { data == hello }

    /// Nil unless the other Mac has the key.
    public func channel(for proof: Data) -> PairedChannel? {
        guard let m = Message(proof), m.kind == .proof,
              HMAC<SHA256>.isValidAuthenticationCode(m.body, authenticating: label("player", other, me, nonces), using: proofKey(key)) else { return nil }
        return PairedChannel(key, from: other, to: me, nonces: nonces, playing: false)
    }
}

/// Marks every packet after that with who sent it: a number and a tag, HMAC-SHA256 cut to 16 bytes (as RFC 2104, 5, allows).
///
/// The contents are not hidden. Anyone on the network can read them, but only the paired Mac can send or change them.
/// A number is accepted once, and up to 63 behind the newest (as in RFC 4303, 3.4.3), so late packets work but repeated
/// ones do not.
public final class PairedChannel: @unchecked Sendable {
    private static let tagSize = 16

    private let sending: SymmetricKey
    private let receiving: SymmetricKey
    private let lock = Lock()
    private var sent: UInt64 = 0
    private var newest: UInt64 = 0
    /// Bit n is set when `newest - n` has arrived.
    private var seen: UInt64 = 0

    fileprivate init(_ key: SymmetricKey, from: DeviceID, to: DeviceID, nonces: Data, playing: Bool) {
        let toSpeaker = derive(key, label("to speaker", from, to, Data()), salt: nonces)
        let toPlayer = derive(key, label("to player", from, to, Data()), salt: nonces)
        (sending, receiving) = playing ? (toSpeaker, toPlayer) : (toPlayer, toSpeaker)
    }

    private static func tag(_ data: Data, _ key: SymmetricKey) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: key).prefix(tagSize))
    }

    /// Can be called from any queue. A packet may be sent twice: the copy is ignored if the first arrived.
    public func wrap(_ packet: Packet) -> Data {
        let number = lock.sync { () -> UInt64 in
            sent += 1
            return sent
        }
        var d = Message.make(.tagged)
        d.reserveCapacity(1_100)
        d.put(number)
        d.append(packet.encoded())
        d.append(Self.tag(d, sending))
        return d
    }

    /// Nil for anything that did not come from the other Mac on this connection, or came before.
    public func unwrap(_ data: Data) -> Packet? {
        let start = Message.headerSize + 8
        guard let m = Message(data), m.kind == .tagged, data.count > start + Self.tagSize else { return nil }
        var r = Reader(data: m.body)
        let number = r.take(UInt64.self)!
        // Cheap to refuse before checking the tag, but only counted as seen once it proves genuine.
        guard lock.sync({ isNew(number) }) else { return nil }
        let expected = Self.tag(data.dropLast(Self.tagSize), receiving)
        // Looks at every byte, so the time taken says nothing about where a forged tag is wrong.
        guard zip(expected, data.suffix(Self.tagSize)).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0 else { return nil }
        let first = lock.sync { () -> Bool in
            guard isNew(number) else { return false }
            if number > newest {
                let ahead = number - newest
                seen = ahead < 64 ? seen << ahead : 0
                newest = number
            }
            seen |= 1 << (newest - number)
            return true
        }
        return first ? Packet(r.take(bytes: r.remaining - Self.tagSize)!) : nil
    }

    private func isNew(_ number: UInt64) -> Bool {
        guard number > 0 else { return false }
        return number > newest || (newest - number < 64 && seen & (1 << (newest - number)) == 0)
    }
}
