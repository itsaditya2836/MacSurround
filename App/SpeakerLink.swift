import Foundation
import Network

extension NWConnection {
    /// Closes the connection once a last packet has left. Cancelling at once could throw it away.
    func finish(with packet: Data?) {
        guard let packet else { return cancel() }
        send(content: packet, completion: .contentProcessed { _ in self.cancel() })
    }
}

/// The connection from the source Mac to one paired speaker Mac.
final class SpeakerLink: SpeakerFeed {
    let key: String
    let id: DeviceID
    let connection: NWConnection

    // Used only on the capture queue.
    let mixer = Mixer()
    private var recent: [Data] = []

    private let lock = Lock()
    /// Set once both Macs have proved they are paired.
    private var channel: PairedChannel?

    // Used only on `queue`.
    private let request: ConnectionRequest
    private var opening: Data
    private var timer: DispatchSourceTimer?

    private let onStats: (SpeakerStats) -> Void
    private let onOutput: (_ latencyMs: Double) -> Void
    private let onNeedsPairing: () -> Void
    private let onEnd: () -> Void

    /// The callbacks arrive on the main queue.
    init(key: String, endpoint: NWEndpoint, me: DeviceID, mac: PairedMac, queue: DispatchQueue,
         onStats: @escaping (SpeakerStats) -> Void, onOutput: @escaping (_ latencyMs: Double) -> Void,
         onNeedsPairing: @escaping () -> Void, onEnd: @escaping () -> Void) {
        self.key = key
        id = mac.id
        self.onStats = onStats
        self.onOutput = onOutput
        self.onNeedsPairing = onNeedsPairing
        self.onEnd = onEnd
        request = ConnectionRequest(from: me, to: mac)
        opening = request.hello
        connection = NWConnection(to: endpoint, using: udpParameters())
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { DispatchQueue.main.async { self?.onEnd() } }
        }
        receive()
        connection.start(queue: queue)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.connection.send(content: self.opening, completion: .idempotent)
        }
        timer.resume()
        self.timer = timer
    }

    deinit {
        timer?.cancel()
        connection.finish(with: channel?.wrap(.bye))
    }

    func send(_ block: AudioBlock) {
        guard let channel = lock.sync({ channel }) else { return }
        let packet = channel.wrap(.audio(block))
        connection.send(content: packet, completion: .idempotent)
        // Wi-Fi drops packets, so each block goes out a second time 10 ms later.
        recent.append(packet)
        if recent.count > 2 { connection.send(content: recent.removeFirst(), completion: .idempotent) }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t2 = nowNs()
            guard let self else { return }
            if let data { self.handle(data, t2) }
            if error == nil { self.receive() }
        }
    }

    private func handle(_ data: Data, _ t2: Int64) {
        guard let channel = lock.sync({ channel }) else {
            switch request.receive(data) {
            case .accepted(let proof, let channel):
                lock.sync { self.channel = channel }
                opening = proof
                connection.send(content: proof, completion: .idempotent)
            case .needsPairing:
                DispatchQueue.main.async { self.onNeedsPairing() }
            case nil:
                break
            }
            return
        }
        guard let packet = channel.unwrap(data) else { return }
        // The speaker has the proof, so there is no need to repeat it.
        timer?.cancel()
        timer = nil
        switch packet {
        case .ping(let t1):
            connection.send(content: channel.wrap(.pong(t1: t1, t2: t2, t3: nowNs())), completion: .idempotent)
        case .stats(let s):
            DispatchQueue.main.async { self.onStats(s) }
        case .output(let latency):
            DispatchQueue.main.async { self.onOutput(Double(latency) / 1000) }
        case .bye:
            DispatchQueue.main.async { self.onEnd() }
        default:
            break
        }
    }
}
