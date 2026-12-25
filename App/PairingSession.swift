import Combine
import Foundation
import Network

/// Asks a speaker Mac to pair, for the "Enter the PIN" sheet. Used on the main queue only.
final class PairingSession: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case asking
        case typing
        case checking
        /// Too many wrong PINs.
        case waiting(until: Date)
        case failed
    }

    let name: String
    @Published private(set) var phase = Phase.asking
    /// What went wrong, in plain words. Short, because there is room for one line.
    @Published private(set) var problem: String?

    private let connection: NWConnection
    private let me: DeviceID
    private let myName: String
    /// The Mac that was chosen, so another one cannot answer for it.
    private let expected: DeviceID
    private let onPaired: (PairedMac) -> Void
    private var request: PairingRequest
    private var timer: Timer?
    private var lastSent = Date.distantPast
    private var lastHeard = Date()

    init(name: String, endpoint: NWEndpoint, expected: DeviceID, me: DeviceID, myName: String, onPaired: @escaping (PairedMac) -> Void) {
        self.name = name
        self.me = me
        self.myName = myName
        self.expected = expected
        self.onPaired = onPaired
        request = PairingRequest(id: me, name: myName)
        connection = NWConnection(to: endpoint, using: udpParameters())
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.fail("Could not connect") }
        }
        receive()
        connection.start(queue: .main)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        send()
    }

    func enter(_ pin: String) {
        guard phase == .typing, pin.count == 4, let number = Int(pin) else { return }
        problem = nil
        phase = .checking
        request.enter(pin: number)
        lastHeard = Date()
        send()
    }

    /// Ends the attempt, and puts the PIN away on the other Mac.
    func cancel() {
        guard timer != nil else { return }
        // Twice, in case one is lost. The speaker also notices by itself after a while.
        connection.send(content: request.cancellation, completion: .idempotent)
        close(with: request.cancellation)
    }

    /// Asks for a new PIN.
    func retry() {
        guard phase == .failed, timer != nil else { return }
        problem = nil
        startAgain()
    }

    private func startAgain() {
        request = PairingRequest(id: me, name: myName)
        phase = .asking
        lastHeard = Date()
        send()
    }

    private func close(with packet: Data? = nil) {
        timer?.invalidate()
        timer = nil
        connection.finish(with: packet)
    }

    private func fail(_ message: String) {
        problem = message
        phase = .failed
    }

    private func send() {
        guard let packet = request.outgoing else { return }
        lastSent = Date()
        connection.send(content: packet, completion: .idempotent)
    }

    private func tick() {
        switch phase {
        case .waiting(let until):
            if Date() >= until {
                problem = nil
                startAgain()
            }
        case .failed:
            break
        default:
            if Date().timeIntervalSince(lastHeard) > 8 {
                for _ in 0..<2 { connection.send(content: request.cancellation, completion: .idempotent) }
                fail("No answer from that Mac")
            } else if Date().timeIntervalSince(lastSent) > (phase == .typing ? 1 : 0.25) {
                send()
            }
        }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.timer != nil else { return }
            if let data, Message(data) != nil {
                self.lastHeard = Date()
                let before = self.request.outgoing
                self.handle(self.request.receive(data))
                if self.timer != nil, self.request.outgoing != before { self.send() }
            }
            if error == nil { self.receive() }
        }
    }

    private func handle(_ event: PairingRequest.Event?) {
        switch event {
        case .needsPIN:
            phase = .typing
        case .paired(let mac):
            guard mac.id == expected else { return fail("A different Mac answered") }
            close()
            onPaired(mac)
        case .failed(let reason, let seconds):
            switch reason {
            case .mismatch:
                problem = "Wrong PIN, try the new one"
                startAgain()
            case .wait:
                problem = nil
                phase = .waiting(until: Date().addingTimeInterval(Double(max(1, seconds))))
            case .refused: fail("Not allowed by that Mac")
            case .expired: fail("PIN expired")
            case .busy: fail("That Mac is busy")
            }
        case nil:
            break
        }
    }
}
