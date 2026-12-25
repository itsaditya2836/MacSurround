import Combine
import Foundation
import Network

/// The other Mac: waits for a source, keeps in step with its clock and plays what it sends.
final class SpeakerEngine: ObservableObject {
    @Published var running = false
    @Published var playing = false
    @Published var message: String?
    @Published var stats: SpeakerStats?

    /// A Mac that wants to pair, and the PIN to type on it.
    struct Visitor: Equatable {
        enum Status: Equatable {
            case pin(Int)
            /// Too many wrong PINs.
            case waiting(until: Date)
        }
        var name: String
        var status: Status
    }
    @Published private(set) var visitor: Visitor?

    let name = Host.current().localizedName ?? "Mac"
    let pairings: Pairings
    let outputs: Outputs
    /// A second output that plays along, such as a Bluetooth speaker beside this Mac.
    @Published var also: Outputs.Chosen? {
        didSet {
            guard also != oldValue else { return }
            UserDefaults.standard.set(also.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.alsoKey)
            outputsChanged()
        }
    }
    private static let alsoKey = "alsoOutput"

    private let network = DispatchQueue(label: "network", qos: .userInteractive)
    private let player = Player()
    private let clock = ClockEstimator()
    private var output: SpeakerOutput?
    private let secondPlayer = Player()
    private var secondOutput: SpeakerOutput?
    private var retrying = false
    private var outputProblem: String?
    private var listener: NWListener?
    private var watcher: AnyCancellable?
    private var activity: NSObjectProtocol?

    /// One Mac, or anything else on the network, talking to this one.
    private final class Guest {
        let connection: NWConnection
        /// Its address, without the port.
        let host: String
        /// When it last said something that made sense.
        var lastHeard = nowNs()
        var opening: ConnectionAnswer?
        var channel: PairedChannel?

        init(_ connection: NWConnection) {
            self.connection = connection
            if case .hostPort(let host, _) = connection.endpoint { self.host = "\(host)" } else { host = "\(connection.endpoint)" }
        }

        func send(_ data: Data) { connection.send(content: data, completion: .idempotent) }
    }
    private static let maxGuests = 16

    // Used only on `network`.
    private var guests: [Guest] = []
    /// The Mac whose sound is playing.
    private var source: Guest?
    private var pairing: (guest: Guest, answer: PairingAnswer, until: Int64)?
    private var gate = PairingGate()
    /// The address of the Mac that was told to wait, while the window says so.
    private var waiting: (host: String, id: DeviceID, until: Int64)?
    private var ticks = 0
    /// The slower output's, for the Mac that is playing.
    private var latencyUs: UInt32 = 0
    private var timer: DispatchSourceTimer?

    init(pairings: Pairings = .shared, outputs: Outputs = .shared) {
        self.pairings = pairings
        self.outputs = outputs
        also = UserDefaults.standard.data(forKey: Self.alsoKey).flatMap { try? JSONDecoder().decode(Outputs.Chosen.self, from: $0) }
        watcher = outputs.changed.sink { [weak self] in self?.outputsChanged() }
    }

    func start() {
        guard !running else { return }
        message = nil
        do {
            let listener = try NWListener(using: udpParameters())
            listener.service = NWListener.Service(name: name, type: serviceType, txtRecord: NWTXTRecord(ServiceInfo(id: pairings.id).record))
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
            try applyOutputs()
            listener.start(queue: network)
            self.listener = listener
        } catch {
            stop()
            message = error.localizedDescription
            return
        }
        running = true
        retryOutputs()
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Acting as a speaker")
        let timer = DispatchSource.makeTimerSource(queue: network)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        listener?.cancel()
        listener = nil
        output?.stop()
        output = nil
        secondOutput?.stop()
        secondOutput = nil
        network.sync {
            endPairing(.refused)
            drop()
            guests.forEach { $0.connection.cancel() }
            guests = []
            // Whoever turns the speaker off and on again is at this Mac.
            gate = PairingGate()
            waiting = nil
        }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        running = false
        playing = false
        stats = nil
        visitor = nil
    }

    /// "Don't Allow".
    func refuseVisitor() {
        visitor = nil
        network.async {
            if let w = self.waiting {
                self.waiting = nil
                self.gate.refuse([w.id.hex, w.host], now: nowNs())
            }
            guard let p = self.pairing, !p.answer.finished else { return }
            self.gate.refuse([p.answer.id.hex, p.guest.host], now: nowNs())
            self.endPairing(.refused)
        }
    }

    /// Ends its connection too. It needs a PIN to come back.
    func forget(_ id: DeviceID) {
        pairings.forget(id)
        network.async {
            if self.source?.opening?.other == id {
                self.drop()
                self.showStopped()
            }
        }
    }

    private func outputsChanged() {
        objectWillChange.send()
        guard running else { return }
        do {
            try applyOutputs()
            if message == outputProblem { message = nil }
            outputProblem = nil
        } catch {
            outputProblem = error.localizedDescription
            message = outputProblem
        }
        retryOutputs()
    }

    /// An output that has just connected may need a moment.
    private func retryOutputs() {
        guard output == nil || (second != nil && secondOutput == nil), !retrying else { return }
        retrying = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.retrying = false
            self?.outputsChanged()
        }
    }

    /// The second output, unless it is the one this Mac plays through anyway.
    private var second: Outputs.Device? { also.flatMap { outputs.device($0.uid) }.flatMap { $0.uid == outputs.own()?.uid ? nil : $0 } }

    /// Opens what should be playing, and leaves alone what already is.
    private func applyOutputs() throws {
        guard let device = outputs.own() else { throw AppError("This Mac has no sound output.") }
        // Closed first, so the two never share an output, not even for a moment.
        if let second, secondOutput?.fits(second) == true {} else {
            secondOutput?.stop()
            secondOutput = nil
        }
        if output?.fits(device) != true {
            output?.stop()
            output = nil
            output = try open(device, player)
        }
        let latency = UInt32(max(device.totalMs, second?.totalMs ?? 0) * 1000)
        network.async { self.latencyUs = latency }
        // This Mac's own output matters more, so it carries on without the second one.
        if let second, secondOutput == nil { secondOutput = try? open(second, secondPlayer) }
    }

    private func open(_ device: Outputs.Device, _ player: Player) throws -> SpeakerOutput {
        let clock = self.clock
        let output = SpeakerOutput(player: player, device: device, toSourceTime: { t in clock.offset(atLocal: t).map { t + $0 } })
        try output.start()
        return output
    }

    // MARK: On `network`

    private func accept(_ connection: NWConnection) {
        if guests.count >= Self.maxGuests, let oldest = guests.filter({ $0 !== source && $0 !== pairing?.guest }).min(by: { $0.lastHeard < $1.lastHeard }) {
            remove(oldest)
        }
        let guest = Guest(connection)
        guests.append(guest)
        receive(from: guest)
        connection.start(queue: network)
    }

    private func remove(_ guest: Guest) {
        guest.connection.cancel()
        guests.removeAll { $0 === guest }
    }

    /// Stops playing for the current source.
    private func drop() {
        if let source {
            source.connection.finish(with: source.channel?.wrap(.bye))
            guests.removeAll { $0 === source }
        }
        source = nil
        clock.reset()
        player.reset()
        secondPlayer.reset()
    }

    private func showStopped() {
        DispatchQueue.main.async {
            self.playing = false
            self.stats = nil
        }
    }

    private func receive(from guest: Guest) {
        guest.connection.receiveMessage { [weak self, weak guest] data, _, _, error in
            let t4 = nowNs()
            guard let self, let guest, self.guests.contains(where: { $0 === guest }) else { return }
            if let data {
                if guest === self.source { self.play(data, from: guest, t4) } else { self.answer(data, to: guest, t4) }
            }
            if error == nil { self.receive(from: guest) }
        }
    }

    /// From the Mac that is playing here. Anything it did not send itself is ignored.
    private func play(_ data: Data, from guest: Guest, _ t4: Int64) {
        guard let packet = guest.channel?.unwrap(data) else { return }
        guest.lastHeard = t4
        switch packet {
        case .audio(let block):
            player.insert(block)
            // Costs nothing to keep ready, and then a second output can start at once.
            secondPlayer.insert(block)
        case .pong(let t1, let t2, let t3): clock.add(t1: t1, t2: t2, t3: t3, t4: t4)
        case .bye:
            drop()
            showStopped()
        default: break
        }
    }

    /// From anyone who has not proved who they are.
    private func answer(_ data: Data, to guest: Guest, _ now: Int64) {
        if Message.isFromOldVersion(data) {
            DispatchQueue.main.async {
                guard self.running, self.message == nil else { return }
                let text = "A Mac with an older version of MacSurround tried to play here. Update MacSurround on that Mac."
                self.message = text
                // It tries every few seconds, so this comes back for as long as it matters.
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.message == text { self.message = nil } }
            }
            return
        }
        switch Message(data)?.kind {
        case .hello:
            if let opening = guest.opening, opening.isRepeat(data) { return guest.send(opening.challenge) }
            switch ConnectionAnswer.open(data, me: pairings.id, key: pairings.key) {
            case .known(let opening):
                guest.opening = opening
                guest.lastHeard = now
                guest.send(opening.challenge)
            case .unknown(let reply):
                guest.send(reply)
            case nil:
                break
            }
        case .proof:
            // The pairing may have been forgotten since.
            guard let opening = guest.opening, pairings.key(for: opening.other) != nil, let channel = opening.channel(for: data) else { return }
            // One source at a time. Another Mac can take over once this one goes quiet, and the same Mac at any time,
            // because it may have restarted.
            if let source, source.opening?.other != opening.other { return }
            drop()
            guest.channel = channel
            guest.lastHeard = now
            source = guest
            ticks = 0
        case .pairStep, .pairCancel:
            pair(data, guest, now)
        default:
            break
        }
    }

    private func pair(_ data: Data, _ guest: Guest, _ now: Int64) {
        if Message(data)?.kind == .pairCancel, waiting?.host == guest.host {
            waiting = nil
            return show(nil)
        }
        if let p = pairing, p.guest === guest {
            if p.answer.isCancelled(by: data) { return endPairing(nil) }
            let (reply, event) = p.answer.receive(data)
            if let reply {
                guest.lastHeard = now
                guest.send(reply)
            }
            switch event {
            case .paired(let mac):
                gate.succeeded()
                pairings.add(mac)
                show(nil)
            case .failed:
                gate.failed(now: now)
                // The other Mac asks for a new PIN at once, so the window stays for it.
                network.asyncAfter(deadline: .now() + 1) { if self.waiting == nil, self.pairing?.answer.finished != false { self.show(nil) } }
            case nil:
                break
            }
            if reply != nil { return }
        }
        guard let (session, id) = PairingAnswer.request(in: data) else { return }
        if gate.isRefused([id.hex, guest.host], now: now) { return guest.send(PairingAnswer.refusal(session, .refused)) }
        let wait = gate.wait(now: now)
        if wait > 0 {
            guest.send(PairingAnswer.refusal(session, .wait, seconds: wait))
            // Counts down here as well. Only the name is used from this answer.
            if waiting == nil, let name = PairingAnswer(data, id: pairings.id, name: name)?.name {
                waiting = (guest.host, id, now + Int64(wait) * 1_000_000_000)
                show(Visitor(name: name, status: .waiting(until: Date().addingTimeInterval(Double(wait)))))
            }
            return
        }
        if let p = pairing, !p.answer.finished {
            // The same Mac starting over may replace its own request, for example after its app was closed.
            guard p.answer.id == id, p.guest.host == guest.host else { return guest.send(PairingAnswer.refusal(session, .busy)) }
            endPairing(nil)
        }
        if let source, source.opening?.other != id { return guest.send(PairingAnswer.refusal(session, .busy)) }
        guard let answer = PairingAnswer(data, id: pairings.id, name: name) else { return }
        guest.lastHeard = now
        pairing = (guest, answer, now + PairingGate.lifetime)
        waiting = nil
        guest.send(answer.firstAnswer)
        show(Visitor(name: answer.name, status: .pin(answer.pin)))
    }

    /// Puts the PIN away. It is never used again.
    private func endPairing(_ reason: PairingFailure?) {
        guard let p = pairing, !p.answer.finished else { return }
        // Giving up halfway through the proof counts as a wrong PIN.
        if p.answer.begun { gate.failed(now: nowNs()) }
        let refusal = p.answer.end(reason ?? .expired)
        if reason != nil { p.guest.send(refusal) }
        show(nil)
    }

    private func show(_ visitor: Visitor?) {
        DispatchQueue.main.async { self.visitor = self.running ? visitor : nil }
    }

    private func tick() {
        let now = nowNs()
        if let p = pairing, now > p.until || now - p.guest.lastHeard > 10_000_000_000 { endPairing(.expired) }
        // The other Mac asks again by itself when the wait is over. If it does not, it has gone.
        if let w = waiting, now > w.until + 2_000_000_000 {
            waiting = nil
            show(nil)
        }
        for g in guests where g !== source && now - g.lastHeard > 12_000_000_000 { remove(g) }

        guard let source, let channel = source.channel else { return }
        if now - source.lastHeard > 3_000_000_000 {
            drop()
            showStopped()
            return
        }
        source.send(channel.wrap(.ping(t1: nowNs())))
        ticks += 1
        if ticks % 5 == 0 {
            let s = player.stats(roundTripMs: clock.roundTripMs)
            source.send(channel.wrap(.stats(s)))
            source.send(channel.wrap(.output(latencyUs: latencyUs)))
            DispatchQueue.main.async {
                guard self.running else { return }
                self.stats = s
                self.playing = true
            }
        }
    }
}
