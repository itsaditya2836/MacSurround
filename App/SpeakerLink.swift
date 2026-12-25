import Foundation
import Network

/// The connection from the source Mac to one speaker Mac.
final class SpeakerLink {
    let name: String
    let connection: NWConnection

    // Used only on the capture queue.
    let mixer = Mixer()
    private var recent: [Data] = []

    private let onStats: (SpeakerStats) -> Void
    private let onFailure: (String) -> Void

    /// Both callbacks arrive on the main queue.
    init(name: String, endpoint: NWEndpoint, queue: DispatchQueue,
         onStats: @escaping (SpeakerStats) -> Void, onFailure: @escaping (String) -> Void) {
        self.name = name
        self.onStats = onStats
        self.onFailure = onFailure
        connection = NWConnection(to: endpoint, using: udpParameters())
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                DispatchQueue.main.async { self?.onFailure(error.localizedDescription) }
            }
        }
        receive()
        connection.start(queue: queue)
        connection.send(content: Packet.hello.encoded(), completion: .idempotent)
    }

    deinit { connection.cancel() }

    func send(_ block: AudioBlock) {
        let packet = Packet.audio(block).encoded()
        connection.send(content: packet, completion: .idempotent)
        // Wi-Fi drops packets, so each block goes out a second time 10 ms later.
        recent.append(packet)
        if recent.count > 2 { connection.send(content: recent.removeFirst(), completion: .idempotent) }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t2 = nowNs()
            guard let self else { return }
            if let data, let packet = Packet(data) {
                switch packet {
                case .ping(let t1):
                    self.connection.send(content: Packet.pong(t1: t1, t2: t2, t3: nowNs()).encoded(), completion: .idempotent)
                case .stats(let s):
                    DispatchQueue.main.async { self.onStats(s) }
                default:
                    break
                }
            }
            if error == nil { self.receive() }
        }
    }
}
