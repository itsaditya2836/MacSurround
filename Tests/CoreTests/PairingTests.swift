import CryptoKit
import XCTest
@testable import Core

final class PairingTests: XCTestCase {
    private let playerID = DeviceID(), speakerID = DeviceID()

    /// Runs one attempt. `typed` is what is entered on the playing Mac. `wire` can lose, copy or change each packet.
    private func pair(pin: Int, typed: Int, wire: (Data) -> [Data] = { [$0] }) -> (PairedMac?, PairedMac?, PairingFailure?, Int) {
        let asking = PairingRequest(id: playerID, name: "Player")
        var answering: PairingAnswer?
        var player: PairedMac?, speaker: PairedMac?, failure: PairingFailure?
        var steps = 0
        for _ in 0..<2_000 {
            guard let question = asking.outgoing else { break }
            steps += 1
            for q in wire(question) {
                var reply: Data?
                if let a = answering {
                    let (r, event) = a.receive(q)
                    reply = r
                    if case .paired(let mac) = event { speaker = mac }
                } else if let a = PairingAnswer(q, id: speakerID, name: "Speaker", pin: pin) {
                    answering = a
                    reply = a.firstAnswer
                }
                guard let reply else { continue }
                XCTAssertLessThanOrEqual(reply.count, q.count, "an answer must never be larger than its question")
                for r in wire(reply) {
                    switch asking.receive(r) {
                    case .needsPIN: asking.enter(pin: typed)
                    case .paired(let mac): player = mac
                    case .failed(let reason, _): failure = reason
                    case nil: break
                    }
                }
            }
        }
        return (player, speaker, failure, steps)
    }

    func testTheRightPINPairs() {
        for pin in [0, 7, 42, 8_191, 8_192, 9_999] {
            let (player, speaker, failure, steps) = pair(pin: pin, typed: pin)
            XCTAssertNil(failure)
            XCTAssertEqual(player?.id, speakerID)
            XCTAssertEqual(speaker?.id, playerID)
            XCTAssertEqual(player?.name, "Speaker")
            XCTAssertEqual(speaker?.name, "Player")
            XCTAssertEqual(player?.key, speaker?.key)
            XCTAssertEqual(steps, 30)
        }
        XCTAssertNotEqual(pair(pin: 5, typed: 5).0?.key, pair(pin: 5, typed: 5).0?.key, "every pairing has its own key")
    }

    func testEveryWrongPINFails() {
        for typed in 0..<10_000 where typed != 4_821 {
            let (player, speaker, failure, _) = pair(pin: 4_821, typed: typed)
            XCTAssertNil(player)
            XCTAssertNil(speaker)
            XCTAssertEqual(failure, .mismatch)
        }
    }

    func testPairingSurvivesLossCopiesAndReordering() {
        var random = SeededRandom(state: 5)
        for _ in 0..<50 {
            var late: [Data] = []
            let (player, speaker, failure, _) = pair(pin: 1_234, typed: 1_234) { packet in
                var out: [Data] = []
                if Double.random(in: 0...1, using: &random) > 0.3 { out.append(packet) }
                if Bool.random(using: &random) { out.append(packet) }
                // Something sent long ago turns up now.
                if let old = late.randomElement(using: &random), Bool.random(using: &random) { out.insert(old, at: 0) }
                late.append(packet)
                return out
            }
            XCTAssertNil(failure)
            XCTAssertNotNil(player)
            XCTAssertEqual(player?.key, speaker?.key)
        }
    }

    func testChangedPairingPacketsNeverPair() {
        var random = SeededRandom(state: 6)
        for target in 0..<60 {
            var count = -1
            let (player, speaker, _, _) = pair(pin: 77, typed: 77) { packet in
                count += 1
                guard count == target else { return [packet] }
                var changed = packet
                changed[Int.random(in: 21..<changed.count, using: &random)] ^= UInt8(1 << Int.random(in: 0..<8, using: &random))
                return [changed]
            }
            // Ignored and asked again, or failed. Never two Macs with different keys.
            if let player, let speaker { XCTAssertEqual(player.key, speaker.key) }
        }
    }

    /// Someone between the Macs who answers each with keys of their own, and guesses each bit before it is shown.
    func testSomeoneInTheMiddleIsStopped() {
        var wins = 0
        for _ in 0..<2_000 {
            let guess = Int.random(in: 0..<10_000), pin = Int.random(in: 0..<10_000)
            // Towards the speaker they are a player who has to guess the PIN.
            let (_, speaker, _, _) = pair(pin: pin, typed: guess)
            // Towards the player they are a speaker with a PIN of their own.
            let (player, _, _, _) = pair(pin: guess, typed: pin)
            if speaker != nil || player != nil { wins += 1 }
            if guess != pin { XCTAssertNil(speaker); XCTAssertNil(player) }
        }
        XCTAssertLessThan(wins, 6)
    }

    /// Passing the real packets on, but with one's own public key put in, breaks the first commitment.
    func testSwappedPublicKeysAreNoticed() {
        for swapInQuestion in [true, false] {
            let mine = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
            let (player, speaker, failure, _) = pair(pin: 9, typed: 9) { packet in
                // Marker, kind, session and step, then version and device ID, come before the key.
                guard packet.count == 135, (packet[4] == Message.Kind.pairStep.rawValue) == swapInQuestion else { return [packet] }
                return [packet.prefix(39) + mine + packet.dropFirst(71)]
            }
            XCTAssertNil(player)
            XCTAssertNil(speaker)
            XCTAssertEqual(failure, .mismatch)
        }
    }

    /// While the PIN is on screen, nothing sent so far depends on it.
    func testNothingBeforeTheProofDependsOnThePIN() throws {
        let asking = PairingRequest(id: playerID, name: "Player")
        let a = try XCTUnwrap(PairingAnswer(asking.outgoing!, id: speakerID, name: "Speaker", pin: 1))
        XCTAssertEqual(asking.receive(a.firstAnswer), .needsPIN)
        XCTAssertNil(asking.receive(a.firstAnswer), "asked only once")
        // A commitment cannot be opened by trying both bits: its nonce is random and still secret.
        asking.enter(pin: 1)
        let first = asking.outgoing!
        let keys = asking.outgoing!.suffix(32)
        XCTAssertEqual(first.count, 5 + 17 + 32)
        let again = PairingRequest(id: playerID, name: "Player")
        let b = PairingAnswer(again.outgoing!, id: speakerID, name: "Speaker", pin: 1)!
        _ = again.receive(b.firstAnswer)
        again.enter(pin: 1)
        XCTAssertNotEqual(keys, again.outgoing!.suffix(32))
    }

    func testBadPublicKeysAreRefused() {
        let asking = PairingRequest(id: playerID, name: "Player")
        let real = asking.outgoing!
        // Points that would make the shared secret all zeros.
        for low in [Data(count: 32), Data([1]) + Data(count: 31)] {
            XCTAssertNil(PairingAnswer(real.prefix(39) + low + real.dropFirst(71), id: speakerID, name: "Speaker"))
        }
        // The player's own packet sent straight back.
        XCTAssertNil(PairingAnswer(real, id: playerID, name: "Speaker"))
        var echo = real
        echo[4] = Message.Kind.pairReply.rawValue
        XCTAssertEqual(asking.receive(echo), .failed(.mismatch, seconds: 0))
    }

    func testRefusalsAndRepeats() throws {
        let asking = PairingRequest(id: playerID, name: "Player")
        let question = asking.outgoing!
        let a = try XCTUnwrap(PairingAnswer(question, id: speakerID, name: "Speaker"))
        XCTAssertFalse(a.isCancelled(by: PairingRequest(id: playerID, name: "Player").cancellation))
        XCTAssertTrue(a.isCancelled(by: asking.cancellation))
        let refusal = a.end(.refused)
        XCTAssertEqual(a.receive(question).reply, refusal)
        XCTAssertEqual(asking.receive(refusal), .failed(.refused, seconds: 0))
        XCTAssertNil(asking.outgoing)
        let other = PairingRequest(id: playerID, name: "Player")
        XCTAssertNil(other.receive(refusal), "meant for another attempt")
        let session = PairingAnswer.request(in: other.outgoing!)!.session
        XCTAssertEqual(other.receive(PairingAnswer.refusal(session, .wait, seconds: 30)), .failed(.wait, seconds: 30))
    }

    func testNamesFromTheNetworkAreTidied() {
        XCTAssertEqual(tidy("A\nB\u{202E}C\u{200B}\u{0}D "), "ABCD")
        let long = String(repeating: "😀", count: 40)
        let asking = PairingRequest(id: playerID, name: long)
        XCTAssertEqual(PairingAnswer(asking.outgoing!, id: speakerID, name: "")?.name, String(repeating: "😀", count: 16))
        XCTAssertEqual(PairingAnswer(PairingRequest(id: playerID, name: "\n").outgoing!, id: speakerID, name: "")?.name, "Another Mac")
    }

    func testWaitingAfterWrongPINs() {
        var gate = PairingGate()
        let s: Int64 = 1_000_000_000
        gate.failed(now: 0)
        gate.failed(now: 0)
        XCTAssertEqual(gate.wait(now: 0), 0)
        gate.failed(now: 0)
        XCTAssertEqual(gate.wait(now: 0), 30)
        XCTAssertEqual(gate.wait(now: 29 * s + 1), 1)
        XCTAssertEqual(gate.wait(now: 30 * s), 0)
        gate.failed(now: 30 * s)
        XCTAssertEqual(gate.wait(now: 30 * s), 60)
        for _ in 0..<100 { gate.failed(now: 0) }
        XCTAssertEqual(gate.wait(now: 0), 3_600)
        gate.succeeded()
        gate.failed(now: 4_000 * s)
        XCTAssertEqual(gate.wait(now: 4_000 * s), 0)

        gate.refuse(["a", "10.0.0.1"], now: 0)
        XCTAssertTrue(gate.isRefused(["b", "10.0.0.1"], now: 59 * s))
        XCTAssertFalse(gate.isRefused(["b", "10.0.0.2"], now: 0))
        XCTAssertFalse(gate.isRefused(["a"], now: 60 * s))
    }

    func testDeviceIDs() throws {
        let id = DeviceID()
        XCTAssertEqual(DeviceID(hex: id.hex), id)
        XCTAssertEqual(try JSONDecoder().decode([DeviceID].self, from: JSONEncoder().encode([id])), [id])
        for bad in ["", "zz", String(repeating: "+1", count: 16), String(repeating: "é", count: 16), id.hex + "00"] { XCTAssertNil(DeviceID(hex: bad)) }
    }

    // MARK: Connecting

    private func connect(playerKey: SymmetricKey, speakerKey: SymmetricKey?) -> (PairedChannel, PairedChannel)? {
        let request = ConnectionRequest(from: playerID, to: PairedMac(id: speakerID, name: "S", key: playerKey))
        guard case .known(let answer) = ConnectionAnswer.open(request.hello, me: speakerID, key: { $0 == self.playerID ? speakerKey : nil }),
              case .accepted(let proof, let player) = request.receive(answer.challenge),
              let speaker = answer.channel(for: proof) else { return nil }
        return (player, speaker)
    }

    func testPairedMacsConnect() throws {
        let key = SymmetricKey(size: .bits256)
        let (player, speaker) = try XCTUnwrap(connect(playerKey: key, speakerKey: key))
        XCTAssertEqual(speaker.unwrap(player.wrap(.ping(t1: 5))), .ping(t1: 5))
        XCTAssertEqual(player.unwrap(speaker.wrap(.bye)), .bye)
        XCTAssertNil(player.unwrap(player.wrap(.bye)), "sent back to the Mac it came from")
        XCTAssertNil(connect(playerKey: key, speakerKey: SymmetricKey(size: .bits256)))
        let (other, _) = try XCTUnwrap(connect(playerKey: key, speakerKey: key))
        XCTAssertNil(speaker.unwrap(other.wrap(.bye)), "from another connection of the same two Macs")
    }

    func testAForgottenPairingOnlyAsksForAPIN() {
        let request = ConnectionRequest(from: playerID, to: PairedMac(id: speakerID, name: "S", key: SymmetricKey(size: .bits256)))
        guard case .unknown(let reply) = ConnectionAnswer.open(request.hello, me: speakerID, key: { _ in nil }) else { return XCTFail() }
        XCTAssertLessThan(reply.count, request.hello.count)
        guard case .needsPairing = request.receive(reply) else { return XCTFail() }
        // Without having seen the request, it cannot be faked.
        XCTAssertNil(request.receive(Message.make(.unknown, Data(count: 32))))
        XCTAssertNil(ConnectionAnswer.open(request.hello, me: DeviceID(), key: { _ in nil }), "meant for another Mac")
    }

    func testARecordedConnectionCannotBeRepeated() throws {
        let key = SymmetricKey(size: .bits256)
        let request = ConnectionRequest(from: playerID, to: PairedMac(id: speakerID, name: "S", key: key))
        guard case .known(let first) = ConnectionAnswer.open(request.hello, me: speakerID, key: { _ in key }),
              case .accepted(let proof, let player) = request.receive(first.challenge),
              case .known(let second) = ConnectionAnswer.open(request.hello, me: speakerID, key: { _ in key }) else { return XCTFail() }
        XCTAssertLessThanOrEqual(first.challenge.count, request.hello.count)
        XCTAssertNotNil(first.channel(for: proof))
        XCTAssertNil(second.channel(for: proof))
        let later = try XCTUnwrap(connect(playerKey: key, speakerKey: key)).1
        XCTAssertNil(later.unwrap(player.wrap(.bye)))
    }

    func testRepeatedLateChangedAndRandomPackets() throws {
        let key = SymmetricKey(size: .bits256)
        let (player, speaker) = try XCTUnwrap(connect(playerKey: key, speakerKey: key))
        let packets = (0..<200).map { player.wrap(.ping(t1: Int64($0))) }
        XCTAssertNotNil(speaker.unwrap(packets[100]))
        XCTAssertNil(speaker.unwrap(packets[100]))
        XCTAssertNotNil(speaker.unwrap(packets[98]))
        XCTAssertNil(speaker.unwrap(packets[98]))
        XCTAssertNotNil(speaker.unwrap(packets[37]), "63 behind")
        XCTAssertNil(speaker.unwrap(packets[36]), "64 behind")
        XCTAssertNotNil(speaker.unwrap(packets[199]))
        XCTAssertNil(speaker.unwrap(packets[100]))

        let block = AudioBlock(session: 1, index: 1, playTime: 1, sampleRate: 48_000, samples: Array(repeating: 3, count: 480))
        let good = player.wrap(.audio(block))
        XCTAssertLessThan(good.count, 1_200)
        for i in good.indices {
            var bad = good
            bad[i] ^= 1
            XCTAssertNil(speaker.unwrap(bad))
        }
        for n in 0..<good.count { XCTAssertNil(speaker.unwrap(good.prefix(n))) }
        XCTAssertNil(speaker.unwrap(good + [0]))
        XCTAssertEqual(speaker.unwrap(good), .audio(block), "forged copies must not use up its number")

        var random = SeededRandom(state: 9)
        let kinds: [Message.Kind] = [.pairStep, .pairReply, .pairFailed, .pairCancel, .hello, .challenge, .proof, .unknown, .tagged]
        let asking = PairingRequest(id: playerID, name: "P")
        let answering = PairingAnswer(asking.outgoing!, id: speakerID, name: "S")!
        let request = ConnectionRequest(from: playerID, to: PairedMac(id: speakerID, name: "S", key: key))
        for _ in 0..<20_000 {
            let junk = Message.make(kinds.randomElement(using: &random)!, Data((0..<Int.random(in: 0...160, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }))
            XCTAssertNil(speaker.unwrap(junk))
            XCTAssertNil(asking.receive(junk))
            XCTAssertNil(answering.receive(junk).reply)
            // A made-up challenge may lead to asking for a PIN, but never to a connection.
            if case .accepted = request.receive(junk) { XCTFail() }
            XCTAssertNil(ConnectionAnswer.open(junk, me: speakerID, key: { _ in key }))
        }
    }

    func testOtherVersionsAreRefused() {
        var old = Data([0x4D, 0x53, 0x52, 0x31, 0])
        XCTAssertTrue(Message.isFromOldVersion(old))
        XCTAssertNil(Message(old))
        old[3] = 0x32
        XCTAssertFalse(Message.isFromOldVersion(old))
        let id = DeviceID()
        var hello = ConnectionRequest(from: playerID, to: PairedMac(id: id, name: "", key: SymmetricKey(size: .bits256))).hello
        hello[5] = 3
        XCTAssertNil(ConnectionAnswer.open(hello, me: id, key: { _ in nil }))
        var ask = PairingRequest(id: playerID, name: "").outgoing!
        ask[22] = 1
        XCTAssertNil(PairingAnswer.request(in: ask))
    }

    // MARK: Published test vectors, to be sure the building blocks are what they are taken for

    private func hex(_ s: String) -> Data { Data(stride(from: 0, to: s.count, by: 2).map { UInt8(s.dropFirst($0).prefix(2), radix: 16)! }) }

    func testPublishedVectors() throws {
        // RFC 4231, case 2.
        XCTAssertEqual(Data(HMAC<SHA256>.authenticationCode(for: Data("what do ya want for nothing?".utf8), using: SymmetricKey(data: Data("Jefe".utf8)))),
                       hex("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"))
        // RFC 5869, case 1.
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(repeating: 0x0b, count: 22)), salt: hex("000102030405060708090a0b0c"),
                                         info: hex("f0f1f2f3f4f5f6f7f8f9"), outputByteCount: 42)
        XCTAssertEqual(key.withUnsafeBytes { Data($0) }, hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
        // RFC 7748, 6.1.
        let alice = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"))
        let bob = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"))
        let shared = try alice.sharedSecretFromKeyAgreement(with: bob)
        XCTAssertEqual(shared.withUnsafeBytes { Data($0) }, hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"))
    }

    func testCostOfTheTag() throws {
        let key = SymmetricKey(size: .bits256)
        let (player, speaker) = try XCTUnwrap(connect(playerKey: key, speakerKey: key))
        let packet = Packet.audio(AudioBlock(session: 1, index: 1, playTime: 1, sampleRate: 48_000, samples: Array(repeating: 3, count: 480)))
        let n = 20_000
        func microseconds(_ work: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            work()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000 / Double(n)
        }
        var wrapped: [Data] = []
        wrapped.reserveCapacity(n)
        let send = microseconds { for _ in 0..<n { wrapped.append(player.wrap(packet)) } }
        let receive = microseconds { for d in wrapped { _ = speaker.unwrap(d) } }
        let encode = microseconds { for _ in 0..<n { _ = packet.encoded() } }
        let plain = packet.encoded()
        let decode = microseconds { for _ in 0..<n { _ = Packet(plain) } }
        print(String(format: "tag: sending %.2f µs, of which packing %.2f; receiving %.2f µs, of which unpacking %.2f; %d bytes", send, encode, receive, decode, wrapped[0].count))
        XCTAssertLessThan(send + receive, 200)
    }
}
