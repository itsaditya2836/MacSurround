import Combine
import Foundation
import Network

/// The other Mac: waits for a source, keeps in step with its clock and plays what it sends.
final class SpeakerEngine: ObservableObject {
    @Published var running = false
    @Published var playing = false
    @Published var message: String?
    @Published var stats: SpeakerStats?

    let name = Host.current().localizedName ?? "Mac"

    private let network = DispatchQueue(label: "network", qos: .userInteractive)
    private let player = Player()
    private let clock = ClockEstimator()
    private var output: SpeakerOutput?
    private var listener: NWListener?
    private var watcher: OutputWatcher?
    private var activity: NSObjectProtocol?

    // Used only on `network`.
    private var source: NWConnection?
    private var lastHeard: Int64 = 0
    private var ticks = 0
    private var timer: DispatchSourceTimer?

    func start() {
        guard !running else { return }
        message = nil
        do {
            let listener = try NWListener(using: udpParameters())
            listener.service = NWListener.Service(name: name, type: serviceType)
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed(let error), .waiting(let error):
                    DispatchQueue.main.async {
                        self?.message = "Other Macs cannot find this one: \(error.localizedDescription). Check System Settings > Privacy & Security > Local Network."
                    }
                default:
                    break
                }
            }
            try startOutput()
            listener.start(queue: network)
            self.listener = listener
        } catch {
            stop()
            message = error.localizedDescription
            return
        }
        running = true
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Acting as a speaker")
        watcher = OutputWatcher { [weak self] in
            guard let self, self.running else { return }
            do { try self.startOutput() } catch { self.message = error.localizedDescription }
        }
        let timer = DispatchSource.makeTimerSource(queue: network)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        watcher = nil
        listener?.cancel()
        listener = nil
        output?.stop()
        output = nil
        network.sync { drop() }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        running = false
        playing = false
        stats = nil
    }

    private func startOutput() throws {
        output?.stop()
        let clock = self.clock
        let output = SpeakerOutput(player: player, toSourceTime: { t in clock.offset(atLocal: t).map { t + $0 } })
        try output.start()
        self.output = output
    }

    private func accept(_ connection: NWConnection) {
        // One source at a time. A new one can take over once the old one goes quiet.
        guard source == nil else {
            connection.cancel()
            return
        }
        clock.reset()
        player.reset()
        source = connection
        lastHeard = nowNs()
        ticks = 0
        receive(on: connection)
        connection.start(queue: network)
    }

    private func drop() {
        source?.cancel()
        source = nil
        clock.reset()
        player.reset()
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, _, _, error in
            let t4 = nowNs()
            guard let self, let connection, connection === self.source else { return }
            if let data, let packet = Packet(data) {
                self.lastHeard = t4
                switch packet {
                case .audio(let block): self.player.insert(block)
                case .pong(let t1, let t2, let t3): self.clock.add(t1: t1, t2: t2, t3: t3, t4: t4)
                default: break
                }
            }
            if error == nil { self.receive(on: connection) }
        }
    }

    private func tick() {
        guard let source else { return }
        if nowNs() - lastHeard > 3_000_000_000 {
            drop()
            DispatchQueue.main.async {
                self.playing = false
                self.stats = nil
            }
            return
        }
        source.send(content: Packet.ping(t1: nowNs()).encoded(), completion: .idempotent)
        ticks += 1
        if ticks % 5 == 0 {
            let s = player.stats(roundTripMs: clock.roundTripMs)
            source.send(content: Packet.stats(s).encoded(), completion: .idempotent)
            DispatchQueue.main.async {
                guard self.running else { return }
                self.stats = s
                self.playing = true
            }
        }
    }
}
