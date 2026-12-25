import CryptoKit
import Foundation

// Pairing two Macs with a four-digit PIN.
//
// This follows "Passkey Entry" from Bluetooth LE Secure Connections (Bluetooth Core Specification, Vol 3, Part H,
// 2.3.5.6.3), with HMAC-SHA256 in place of AES-CMAC and Curve25519 in place of P-256.
//
// A PIN this short could be guessed offline from any hash of it, so none is ever sent. Instead both Macs exchange fresh
// public keys and then prove the PIN to each other one bit at a time: each commits to its bit, and only then opens the
// commitment. Someone in the middle has to commit before knowing the bit, and the first wrong one ends the attempt and
// the PIN. That leaves one guess in 10,000 per PIN. Someone who only listens learns the PIN once it is used up, but not
// the key, which comes from the key exchange.
//
// The playing Mac asks and the speaker answers, one step at a time. A lost packet is simply asked again.

public enum PairingFailure: UInt8, Sendable {
    case mismatch = 1
    /// "Don't Allow" on the speaker.
    case refused
    case expired
    case busy
    /// Too many wrong PINs. Comes with the seconds to wait.
    case wait
}

/// What both Macs keep: a key that nobody else has, and whose it is.
public struct PairedMac: Equatable, Sendable {
    public var id: DeviceID
    public var name: String
    public var key: SymmetricKey

    public init(id: DeviceID, name: String, key: SymmetricKey) {
        self.id = id
        self.name = name
        self.key = key
    }
}

private let rounds = 14
private let lastStep = UInt8(1 + rounds * 2)

private enum Side: UInt8 { case asking = 0x41, answering = 0x42 }

/// Who a Mac is, as sent in the first step.
private struct Introduction {
    static let nameSize = 64

    let id: DeviceID
    let publicKey: Curve25519.KeyAgreement.PublicKey
    let name: String
    let bytes: Data

    init(id: DeviceID, publicKey: Curve25519.KeyAgreement.PublicKey, name: String) {
        // Always the same size, so an answer is never larger than its question.
        var text = Data()
        for c in tidy(name) where text.count + c.utf8.count <= Introduction.nameSize { text.append(contentsOf: c.utf8) }
        text.append(Data(count: Introduction.nameSize - text.count))
        self.init(Data([protocolVersion]) + id.bytes + publicKey.rawRepresentation + text)!
    }

    init?(_ data: Data) {
        var r = Reader(data: data)
        guard data.count == 113, r.take(UInt8.self) == protocolVersion,
              let id = r.take(bytes: 16).flatMap({ DeviceID($0) }),
              let key = r.take(bytes: 32).flatMap({ try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0) }),
              let text = r.take(bytes: Introduction.nameSize) else { return nil }
        self.id = id
        publicKey = key
        let name = tidy(String(decoding: text.prefix { $0 != 0 }, as: UTF8.self))
        self.name = name.isEmpty ? "Another Mac" : name
        bytes = data
    }
}

/// A name from the network goes into a sentence on screen, so it must not contain line breaks or invisible characters.
func tidy(_ name: String) -> String {
    let bad: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned]
    let scalars = name.unicodeScalars.filter { !bad.contains($0.properties.generalCategory) }
    return String(String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces).prefix(63))
}

/// The arithmetic both sides share.
private struct Exchange {
    let session: Data
    let asking: Introduction
    let answering: Introduction
    let secret: SharedSecret
    /// Every opened nonce, in order.
    var nonces = Data()

    /// Nil if the other Mac's public key is not a proper one, or is this Mac's own sent back.
    init?(session: Data, asking: Introduction, answering: Introduction, mine: Curve25519.KeyAgreement.PrivateKey, theirs: Curve25519.KeyAgreement.PublicKey) {
        guard theirs.rawRepresentation != mine.publicKey.rawRepresentation, asking.id != answering.id,
              let secret = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return nil }
        self.session = session
        self.asking = asking
        self.answering = answering
        self.secret = secret
    }

    private func content(_ side: Side, round: Int, pin: Int) -> Data {
        asking.publicKey.rawRepresentation + answering.publicKey.rawRepresentation
            + Data([UInt8(round), side.rawValue, UInt8(pin >> round & 1)])
    }

    func commitment(_ side: Side, round: Int, pin: Int, nonce: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: content(side, round: round, pin: pin), using: SymmetricKey(data: nonce)))
    }

    /// Takes the same time whatever is wrong.
    func opens(_ commitment: Data, _ side: Side, round: Int, pin: Int, nonce: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(commitment, authenticating: content(side, round: round, pin: pin), using: SymmetricKey(data: nonce))
    }

    private var transcript: Data {
        Data(SHA256.hash(data: Data("MacSurround pairing".utf8) + session + asking.bytes + answering.bytes + nonces))
    }

    private func derive(_ use: String) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data(use.utf8), outputByteCount: 32)
    }

    var pairKey: SymmetricKey { derive("MacSurround pair key") }

    /// Covers both device IDs, names, public keys and the version, through the transcript.
    func confirmation(_ side: Side) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data([side.rawValue]) + transcript, using: derive("MacSurround confirmation")))
    }

    func confirms(_ code: Data, _ side: Side) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: Data([side.rawValue]) + transcript, using: derive("MacSurround confirmation"))
    }
}

/// The playing Mac's side of one attempt. Send `outgoing` again and again until it changes.
public final class PairingRequest {
    public enum Event: Equatable {
        /// The speaker is showing its PIN.
        case needsPIN
        case paired(PairedMac)
        case failed(PairingFailure, seconds: Int)
    }

    public private(set) var outgoing: Data?
    private let session = randomBytes(16)
    private let mine = Curve25519.KeyAgreement.PrivateKey()
    private let me: Introduction
    private var exchange: Exchange?
    private var pin: Int?
    private var step: UInt8 = 0
    private var nonce = Data()
    private var theirCommitment = Data()
    private var finished = false

    public init(id: DeviceID, name: String) {
        me = Introduction(id: id, publicKey: mine.publicKey, name: name)
        send(me.bytes)
    }

    private func send(_ body: Data) { outgoing = Message.make(.pairStep, session, Data([step]), body) }

    /// Tells the speaker to put its PIN away.
    public var cancellation: Data { Message.make(.pairCancel, session) }

    /// Can be used once.
    public func enter(pin: Int) {
        guard exchange != nil, self.pin == nil, (0..<10_000).contains(pin) else { return }
        self.pin = pin
        commit()
    }

    private var round: Int { Int(step - 1) / 2 }

    private func commit() {
        step += 1
        nonce = randomBytes(16)
        send(exchange!.commitment(.asking, round: round, pin: pin!, nonce: nonce))
    }

    private func fail(_ reason: PairingFailure, seconds: Int = 0) -> Event {
        finished = true
        outgoing = nil
        return .failed(reason, seconds: seconds)
    }

    public func receive(_ data: Data) -> Event? {
        guard !finished, let m = Message(data) else { return nil }
        var r = Reader(data: m.body)
        guard r.take(bytes: 16) == session, let number = r.take(UInt8.self) else { return nil }
        if m.kind == .pairFailed {
            guard let reason = PairingFailure(rawValue: number), let seconds = r.take(UInt16.self) else { return nil }
            return fail(reason, seconds: Int(seconds))
        }
        guard m.kind == .pairReply, number == step else { return nil }
        let body = r.take(bytes: r.remaining)!

        if step == 0 {
            // Answered again and again while the PIN is being typed.
            guard exchange == nil, let other = Introduction(body) else { return nil }
            exchange = Exchange(session: session, asking: me, answering: other, mine: mine, theirs: other.publicKey)
            return exchange == nil ? fail(.mismatch) : .needsPIN
        }
        guard let pin else { return nil }
        if step == lastStep {
            guard exchange!.confirms(body, .answering) else { return fail(.mismatch) }
            finished = true
            outgoing = nil
            return .paired(PairedMac(id: exchange!.answering.id, name: exchange!.answering.name, key: exchange!.pairKey))
        }
        if step % 2 == 1 {
            guard body.count == 32 else { return nil }
            theirCommitment = body
            step += 1
            send(nonce)
            return nil
        }
        guard body.count == 16 else { return nil }
        guard exchange!.opens(theirCommitment, .answering, round: round, pin: pin, nonce: body) else { return fail(.mismatch) }
        exchange!.nonces += nonce + body
        if step == lastStep - 1 {
            step = lastStep
            send(exchange!.confirmation(.asking))
        } else {
            commit()
        }
        return nil
    }
}

/// The speaker's side of one attempt, with its own PIN.
public final class PairingAnswer {
    public enum Event: Equatable {
        case paired(PairedMac)
        case failed
    }

    public let pin: Int
    public let id: DeviceID
    public let name: String
    /// Over, one way or the other. It still answers repeated questions.
    public private(set) var finished = false
    /// The other Mac has started proving the PIN, so ending now counts as a wrong one.
    public var begun: Bool { step > 0 }

    private var exchange: Exchange
    private var step: UInt8 = 0
    private var nonce = Data()
    private var theirCommitment = Data()
    private var question: Data
    private var answer: Data

    /// The session and the device asking, if this is the start of a pairing.
    public static func request(in data: Data) -> (session: Data, id: DeviceID)? {
        guard let m = Message(data), m.kind == .pairStep, m.body.count == 17 + 113, m.body[16] == 0,
              let other = Introduction(m.body.dropFirst(17).rebased) else { return nil }
        return (m.body.prefix(16).rebased, other.id)
    }

    public static func refusal(_ session: Data, _ reason: PairingFailure, seconds: Int = 0) -> Data {
        var wait = Data()
        wait.put(UInt16(clamping: seconds))
        return Message.make(.pairFailed, session, Data([reason.rawValue]), wait)
    }

    public init?(_ data: Data, id: DeviceID, name: String, pin: Int = Int.random(in: 0..<10_000)) {
        guard let (session, _) = PairingAnswer.request(in: data),
              let other = Introduction(data.rebased.dropFirst(Message.headerSize + 17).rebased) else { return nil }
        let mine = Curve25519.KeyAgreement.PrivateKey()
        let me = Introduction(id: id, publicKey: mine.publicKey, name: name)
        guard let exchange = Exchange(session: session, asking: other, answering: me, mine: mine, theirs: other.publicKey) else { return nil }
        self.exchange = exchange
        self.pin = pin
        self.id = other.id
        self.name = other.name
        question = data
        answer = Message.make(.pairReply, session, Data([0]), me.bytes)
    }

    /// What to send back to the first request.
    public var firstAnswer: Data { answer }

    /// Ends the attempt. Returns what to tell the other Mac, which also answers anything it still asks.
    @discardableResult public func end(_ reason: PairingFailure) -> Data {
        finished = true
        question = Data()
        answer = PairingAnswer.refusal(exchange.session, reason)
        return answer
    }

    public func isCancelled(by data: Data) -> Bool {
        guard let m = Message(data) else { return false }
        return m.kind == .pairCancel && m.body == exchange.session
    }

    public func receive(_ data: Data) -> (reply: Data?, event: Event?) {
        guard let m = Message(data), m.kind == .pairStep, m.body.count > 17, m.body.prefix(16) == exchange.session else { return (nil, nil) }
        // The answer was lost, or this is a copy.
        if data == question { return (answer, nil) }
        if finished { return (question.isEmpty ? answer : nil, nil) }
        let number = m.body[16], body = m.body.dropFirst(17).rebased
        guard number == step + 1 else { return (nil, nil) }

        var reply: Data
        var event: Event?
        let round = Int(number - 1) / 2
        if number == lastStep {
            guard body.count == 32 else { return (nil, nil) }
            guard exchange.confirms(body, .asking) else { return (end(.mismatch), .failed) }
            reply = exchange.confirmation(.answering)
            event = .paired(PairedMac(id: id, name: name, key: exchange.pairKey))
            finished = true
        } else if number % 2 == 1 {
            guard body.count == 32 else { return (nil, nil) }
            theirCommitment = body
            nonce = randomBytes(16)
            reply = exchange.commitment(.answering, round: round, pin: pin, nonce: nonce)
        } else {
            guard body.count == 16 else { return (nil, nil) }
            guard exchange.opens(theirCommitment, .asking, round: round, pin: pin, nonce: body) else { return (end(.mismatch), .failed) }
            exchange.nonces += body + nonce
            reply = nonce
        }
        step = number
        question = data
        answer = Message.make(.pairReply, exchange.session, Data([number]), reply)
        return (answer, event)
    }
}

/// Slows down guessing, and keeps a Mac that was turned away from asking again at once. Times are in nanoseconds.
///
/// Wrong PINs count for all Macs together, because anyone can make up a new device ID for each guess.
public struct PairingGate {
    public static let lifetime: Int64 = 120_000_000_000
    private static let minute: Int64 = 60_000_000_000

    private var failures = 0
    private var closedUntil: Int64 = 0
    private var refused: [(who: String, until: Int64)] = []

    public init() {}

    public mutating func failed(now: Int64) {
        failures += 1
        // 30 seconds after the third, then twice as long each time, up to an hour.
        if failures >= 3 { closedUntil = now + min((Self.minute / 2) << min(failures - 3, 10), 60 * Self.minute) }
    }

    public mutating func succeeded() { failures = 0 }

    /// Whole seconds until another PIN can be tried.
    public func wait(now: Int64) -> Int { Int(max(0, closedUntil - now + 999_999_999) / 1_000_000_000) }

    public mutating func refuse(_ who: [String], now: Int64) {
        refused.removeAll { $0.until <= now }
        refused += who.map { ($0, now + Self.minute) }
    }

    public func isRefused(_ who: [String], now: Int64) -> Bool { refused.contains { $0.until > now && who.contains($0.who) } }
}
