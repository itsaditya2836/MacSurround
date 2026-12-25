import Combine
import Foundation
import Network
import os

let serviceType = "_macsurround._udp"

/// What a speaker Mac says about itself on the network. Anyone can claim anything here: only the pairing proves it.
struct ServiceInfo {
    var id: DeviceID?
    var version = Int(protocolVersion)

    init(id: DeviceID?) { self.id = id }

    init(_ record: [String: String]) {
        id = record["id"].flatMap(DeviceID.init(hex:))
        // Version 0.6 and earlier say nothing.
        version = record["v"].flatMap(Int.init) ?? 1
    }

    var record: [String: String] { ["id": id?.hex ?? "", "v": "\(version)"] }
}

func udpParameters() -> NWParameters {
    let p = NWParameters.udp
    p.serviceClass = .interactiveVoice
    return p
}

final class Meter: ObservableObject {
    @Published var level: Float = 0
}

/// The Mac playing the movie: captures its sound, gives every Mac its part and plays them all at the same moment.
final class SourceEngine: ObservableObject {
    static let maxSpeakers = 4

    /// A Mac on the room map, or a speaker connected to this one.
    struct Placed: Codable, Identifiable, Equatable {
        var name: String
        var place: Place
        var volume = 1.0
        var fullMix = false
        /// Cancels a fixed timing difference found by "Measure sync".
        var trimMs = 0.0
        /// Set for a speaker connected to this Mac: which sound output it is.
        var device: String?
        var kind: Outputs.Device.Kind?
        /// A Mac's is its name.
        var id: String { device.map { "output:" + $0 } ?? name }
    }

    /// Everything about the room that is kept between launches.
    struct Saved: Codable, Equatable {
        var seat = Place(2.8, 3.0)
        var source = Placed(name: Host.current().localizedName ?? "This Mac", place: Place(2.8, 1.2))
        var speakers: [Placed] = []
        var delayMs = 160.0
        /// "All Macs": turns every Mac up or down together, on top of its own volume.
        var master = 1.0
        var voices = SoundSettings.Voices.off
        var nightMode = false
        /// The `id` of the one that plays the deep sound for all of them: nil is every one, empty is this Mac.
        var deepFrom: String?

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            seat = try c.decode(Place.self, forKey: .seat)
            source = try c.decode(Placed.self, forKey: .source)
            speakers = try c.decode([Placed].self, forKey: .speakers)
            delayMs = try c.decode(Double.self, forKey: .delayMs)
            // Rooms saved by version 0.4 and earlier do not have it.
            master = try c.decodeIfPresent(Double.self, forKey: .master) ?? 1
            // Added in version 0.6.
            voices = (try? c.decode(SoundSettings.Voices.self, forKey: .voices)) ?? .off
            nightMode = try c.decodeIfPresent(Bool.self, forKey: .nightMode) ?? false
            deepFrom = try c.decodeIfPresent(String.self, forKey: .deepFrom)
        }
    }

    struct Status {
        var stats: SpeakerStats?
        var lastHeard = Date.distantPast
        var connected: Bool { Date().timeIntervalSince(lastHeard) < 3 }
    }

    @Published var room: Saved {
        didSet {
            guard room != oldValue else { return }
            if let data = try? JSONEncoder().encode(room) { UserDefaults.standard.set(data, forKey: Self.key) }
            publish()
        }
    }
    struct Found {
        var endpoint: NWEndpoint
        var info: ServiceInfo
    }

    /// Macs on the network that are ready to be speakers.
    @Published private(set) var found: [String: Found] = [:]
    /// Paired as far as this Mac knows, but the other one asked for a PIN.
    @Published private(set) var forgottenBy: Set<DeviceID> = []
    /// The sheet that asks for a PIN.
    @Published var pairingSession: PairingSession?
    let pairings: Pairings
    let outputDevices: Outputs
    /// What each speaker Mac says about its sound output, in milliseconds.
    @Published private(set) var latencies: [String: Double] = [:]
    @Published private(set) var status: [String: Status] = [:]
    @Published private(set) var running = false
    @Published var message: String?
    /// How loud the captured sound is. Kept apart so that only the meter redraws when it changes.
    let meter = Meter()
    /// Playing for a few seconds without any sound, which usually means macOS has not allowed recording it.
    @Published private(set) var hearsNothing = false
    /// The Mac being measured, if any.
    @Published private(set) var measuring: String?
    @Published private(set) var results: [String: SyncTest.Result] = [:]
    /// The Mac playing the bass test now. An empty name is this Mac.
    @Published private(set) var bassTesting: String?
    /// The chosen speaker Mac has a steady connection, so it can play the deep sound for the others.
    @Published private(set) var deepSpeakerReady = false
    private var deepGuard = DeepSoundGuard()

    var nearby: [String] { found.keys.filter { name in !room.speakers.contains { $0.id == name } }.sorted() }

    /// Sound outputs with a place of their own in the room.
    var takenOutputs: Set<String> { Set(room.speakers.compactMap(\.device)) }

    /// Speakers connected to this Mac that can have a place of their own in the room.
    var nearbyOutputs: [Placed] {
        outputDevices.offers(taken: takenOutputs).map { Placed(name: $0.name, place: Place(0, 0), device: $0.uid, kind: $0.kind) }
    }

    /// What this Mac's own part plays through.
    var ownOutput: Outputs.Device? { outputDevices.own(taken: takenOutputs) }

    func speaker(_ id: String) -> Placed? { room.speakers.first { $0.id == id } }

    /// Its name, for messages. An empty id is this Mac.
    func name(_ id: String) -> String { id.isEmpty ? "This Mac" : speaker(id)?.name ?? id }

    /// The connected output of a speaker in the room. Nil while this Mac needs it for its own part.
    private func localDevice(_ p: Placed) -> Outputs.Device? {
        guard let uid = p.device, uid != ownOutput?.uid else { return nil }
        return outputDevices.device(uid)
    }

    /// "Mac", unless some of them are only speakers.
    var noun: String { room.speakers.contains { $0.device != nil } ? "speaker" : "Mac" }

    /// How long the sound waits: what the slider says, or more if a speaker needs it.
    var delay: DelayPlan.Choice {
        var needs: [DelayPlan.Need] = []
        if let own = ownOutput { needs.append(.init(name: outputDevices.devices.count > 1 ? own.name : "this Mac", latencyMs: own.totalMs, isRemote: false)) }
        for p in room.speakers {
            if p.device != nil {
                if let d = localDevice(p) { needs.append(.init(name: p.name, latencyMs: d.totalMs, trimMs: p.trimMs, isRemote: false)) }
            } else if isConnected(p.id) {
                needs.append(.init(name: p.name, latencyMs: latencies[p.id] ?? DelayPlan.unknownLatencyMs, trimMs: p.trimMs, isRemote: true))
            }
        }
        return DelayPlan.choose(slider: room.delayMs, needs)
    }

    func isConnected(_ name: String) -> Bool { status[name]?.connected == true }

    /// In the room, but not on the network or connected to this Mac now.
    func isOffline(_ id: String) -> Bool {
        if let p = speaker(id), p.device != nil { return localDevice(p) == nil }
        return !isConnected(id) && found[id] == nil
    }

    /// The names of those.
    var offline: [String] { room.speakers.filter { isOffline($0.id) }.map(\.name) }

    /// True only when every Mac in the room reports that it is playing on time.
    var inSync: Bool {
        running && !room.speakers.isEmpty && room.speakers.allSatisfy { p in
            guard isConnected(p.id), let s = status[p.id]?.stats else { return false }
            return abs(s.errorMs) < 2 && s.bufferedMs > 5
        }
    }

    /// A Mac's connection in a word.
    func state(of name: String) -> String {
        if isConnected(name) { return "Connected" }
        if isOffline(name) { return ownOutput.map { $0.uid == speaker(name)?.device } == true ? "In use by this Mac" : "Offline" }
        switch obstacle(name) {
        case .needsPairing: return "Needs pairing"
        case .needsUpdate: return "Update MacSurround on that Mac"
        case .thisMacNeedsUpdate: return "Update MacSurround on this Mac"
        case nil: return running ? "Connecting…" : "Ready"
        }
    }

    /// Why a Mac on the network cannot play yet.
    enum Obstacle { case needsPairing, needsUpdate, thisMacNeedsUpdate }

    func obstacle(_ name: String) -> Obstacle? {
        guard !isConnected(name), let info = found[name]?.info else { return nil }
        if info.version > Int(protocolVersion) { return .thisMacNeedsUpdate }
        guard info.version == Int(protocolVersion), let id = info.id else { return .needsUpdate }
        return pairings.key(for: id) == nil || forgottenBy.contains(id) ? .needsPairing : nil
    }

    // What the capture queue needs, copied under a lock so it never reads half-changed settings.
    private struct Feed {
        var link: SpeakerFeed
        var output: Room.Output
        var trimNs: Int64
        var deepLevel: Float
    }
    private enum Test: Equatable {
        case none
        case sync(String)
        case identify(String?)
        /// The number tells one sweep from the next.
        case bass(String, Int)
    }
    private struct Live {
        var delayNs: Int64 = 160_000_000
        var source = Mix(left: 1, right: 1, stereo: true)
        var sourceDelayNs: Int64 = 0
        var sourceLevel: Float = 1
        var sourceDeepLevel: Float = 0
        var sound = SoundSettings()
        var feeds: [Feed] = []
        var test = Test.none
        var peak: Float = 0
        /// Power captured, and power played on this Mac, since the last log line.
        var heard = 0.0, played = 0.0, blocks = 0.0
    }
    private let lock = Lock()
    private var live = Live()

    private var pairingsWatch: AnyCancellable?
    private var browser: NWBrowser?
    private var links: [String: SpeakerLink] = [:]
    private var locals: [String: LocalSpeaker] = [:]
    private var retryAfter: [String: Date] = [:]
    private let network = DispatchQueue(label: "network", qos: .userInteractive)
    private let player = Player()
    private var output: SpeakerOutput?
    private var tap: SystemTap?
    /// What the capture is built on.
    private var tapDevice: Outputs.Device?
    private var outputsWatch: AnyCancellable?
    /// How often in a row the outputs could not be opened.
    private var failures = 0
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    /// When playing began, until the first sound is heard.
    private var waitingSince: Date?
    private let microphone = MicrophoneRecorder()
    private static let key = "room"
    /// Playback numbers for troubleshooting: `log stream --level debug --predicate 'subsystem == "local.macsurround.app"'`
    private let log = Logger(subsystem: "local.macsurround.app", category: "playback")
    private var ticks = 0
    private var sweeps = 0

    init(pairings: Pairings = .shared, outputs: Outputs = .shared) {
        self.pairings = pairings
        outputDevices = outputs
        if let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            room = saved
        } else {
            room = Saved()
        }
        pairingsWatch = pairings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        outputsWatch = outputs.changed.sink { [weak self] in
            self?.objectWillChange.send()
            self?.applyOutputs()
        }
        publish()
    }

    // MARK: The room

    /// What each Mac plays, for the map's labels: the source Mac first, then `room.speakers` in order.
    var outputs: [Room.Output] {
        Room(seat: room.seat).outputs(for: ([room.source] + room.speakers).map(speaker))
    }

    private func speaker(_ p: Placed) -> Room.Speaker {
        Room.Speaker(place: p.place, volume: Float(p.volume * room.master), fullMix: p.fullMix)
    }

    /// Moves this Mac to the left, centre or right of the screen. A Mac already there takes this Mac's old place.
    func moveThisMac(to role: Role) {
        let across: Double
        switch role {
        case .left: across = -1.5
        case .right: across = 1.5
        default: across = 0
        }
        let old = room.source.place
        let target = Place(min(max(room.seat.x + across, 0.5), 5.1), max(room.seat.y - (across == 0 ? 1.8 : 1.4), 0.6))
        var changed = room
        if let i = zip(room.speakers.indices, outputs.dropFirst()).first(where: { $0.1.role == role })?.0 {
            changed.speakers[i].place = old
        }
        changed.source.place = target
        room = changed
    }

    /// Asks for the PIN first if the two Macs are not paired yet. `then` runs once the Mac is in the room.
    func add(_ name: String, at place: Place? = nil, then: @escaping () -> Void = {}) {
        guard speaker(name) == nil else { return }
        guard room.speakers.count < Self.maxSpeakers else {
            message = "MacSurround supports up to \(Self.maxSpeakers + 1) speakers, with this Mac."
            return
        }
        if let output = nearbyOutputs.first(where: { $0.id == name }) {
            // Beside this Mac, where a speaker connected to it usually is.
            let x = room.source.place.x, y = room.source.place.y
            let beside = [1.2, -1.2, 2.2, -2.2].map { Place(x + $0, y) }.filter { (0.4...5.2).contains($0.x) }
            self.place(output, at: place, spots: beside)
            applyOutputs()
            then()
            return
        }
        switch obstacle(name) {
        case .needsUpdate: message = "Update MacSurround on \(name), then add it."
        case .thisMacNeedsUpdate: message = "\(name) has a newer MacSurround. Update it on this Mac, then add it."
        case .needsPairing:
            pair(name) { [weak self] in
                self?.place(Placed(name: name, place: Place(0, 0)), at: place)
                then()
            }
        case nil:
            self.place(Placed(name: name, place: Place(0, 0)), at: place)
            then()
        }
    }

    private func place(_ new: Placed, at place: Place?, spots first: [Place] = []) {
        guard room.speakers.count < Self.maxSpeakers, speaker(new.id) == nil else { return }
        // Left, right, centre, rear left, rear right around the default seat.
        let spots = first + [Place(1.3, 1.6), Place(4.3, 1.6), Place(2.8, 1.2), Place(1.5, 3.9), Place(4.1, 3.9)]
        let taken = [room.source.place] + room.speakers.map(\.place)
        let free = spots.first { spot in !taken.contains { $0.distance(to: spot) < 0.8 } } ?? spots[0]
        var new = new
        new.place = place ?? free
        room.speakers.append(new)
        connect()
    }

    /// Opens the sheet that asks for the PIN on another Mac.
    func pair(_ name: String, then: @escaping () -> Void = {}) {
        guard pairingSession == nil, let mac = found[name], let id = mac.info.id else { return }
        message = nil
        pairingSession = PairingSession(name: name, endpoint: mac.endpoint, expected: id, me: pairings.id, myName: room.source.name) { [weak self] new in
            guard let self else { return }
            self.pairingSession = nil
            self.pairings.add(PairedMac(id: new.id, name: name, key: new.key))
            self.forgottenBy.remove(new.id)
            self.retryAfter[name] = nil
            then()
            self.connect()
        }
    }

    /// Ends the connection too. The Mac keeps its place in the room.
    func forget(_ id: DeviceID) {
        pairings.forget(id)
        forgottenBy.remove(id)
        for (name, link) in links where link.id == id {
            links[name] = nil
            status[name] = nil
        }
        publish()
    }

    func remove(_ name: String) {
        var changed = room
        changed.speakers.removeAll { $0.id == name }
        if changed.deepFrom == name { changed.deepFrom = nil }
        room = changed
        links[name] = nil
        status[name] = nil
        results[name] = nil
        latencies[name] = nil
        applyOutputs()
        publish()
    }

    /// The one Mac playing the deep sound now, or nil while every Mac plays its own.
    var deepSoundFrom: String? {
        guard let chosen = room.deepFrom, room.speakers.contains(where: { isConnected($0.id) }) else { return nil }
        return chosen.isEmpty || (deepSpeakerReady && isConnected(chosen)) ? chosen : nil
    }

    /// Follows the chosen Mac's connection, so the deep sound never disappears with it.
    private func checkDeepSpeaker() {
        let before = deepSoundFrom
        let name = room.deepFrom ?? ""
        let heard = name.isEmpty || links[name] == nil && locals[name] == nil ? nil : status[name]?.lastHeard.timeIntervalSinceReferenceDate
        deepGuard.update(now: Date().timeIntervalSinceReferenceDate, lastHeard: heard)
        if deepGuard.isReady != deepSpeakerReady { deepSpeakerReady = deepGuard.isReady }
        if deepSoundFrom != before { publish() }
    }

    /// Hands the current settings to the capture queue.
    private func publish() {
        let outputs = self.outputs
        let deepMac = deepSoundFrom
        // Only the Macs that are playing count: they are the ones losing their deep sound.
        let playing = [outputs[0]] + zip(room.speakers, outputs.dropFirst()).filter { isConnected($0.0.id) }.map(\.1)
        let boost = Room.deepLevel(replacing: playing)
        func deepLevel(_ name: String, _ o: Room.Output) -> Float { name == deepMac ? o.level * boost : 0 }
        var feeds: [Feed] = []
        for (p, o) in zip(room.speakers, outputs.dropFirst()) {
            if let link: SpeakerFeed = links[p.id] ?? locals[p.id] {
                feeds.append(Feed(link: link, output: o, trimNs: Int64(p.trimMs * 1e6), deepLevel: deepLevel(p.id, o)))
            }
        }
        let sound = SoundSettings(voices: room.voices, nightMode: room.nightMode, splitsDeep: deepMac != nil)
        let delay = Int64(self.delay.ms * 1e6)
        lock.sync {
            live.delayNs = delay
            live.source = outputs[0].mix
            live.sourceDelayNs = outputs[0].delayNs
            live.sourceLevel = outputs[0].level
            live.sourceDeepLevel = deepLevel("", outputs[0])
            live.sound = sound
            live.feeds = feeds
        }
    }

    // MARK: Connections

    func browse() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: udpParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var found: [String: Found] = [:]
            for r in results {
                guard case .service(let name, _, _, _) = r.endpoint else { continue }
                var record: [String: String] = [:]
                if case .bonjour(let txt) = r.metadata { record = txt.dictionary }
                found[name] = Found(endpoint: r.endpoint, info: ServiceInfo(record))
            }
            self.found = found
            self.connect()
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .waiting(let error) = state {
                self?.message = "Cannot look for Macs: \(error.localizedDescription). Check System Settings > Privacy & Security > Local Network."
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    /// Connects to every Mac on the map that is available and not connected yet.
    private func connect() {
        guard running else { return }
        var changed = false
        for p in room.speakers where p.device == nil && links[p.name] == nil && Date() > retryAfter[p.name, default: .distantPast] {
            guard let mac = found[p.name], mac.info.version == Int(protocolVersion), let id = mac.info.id, let key = pairings.key(for: id) else { continue }
            let name = p.name
            changed = true
            status[name] = Status(stats: nil, lastHeard: .distantPast)
            retryAfter[name] = Date().addingTimeInterval(5)
            links[name] = SpeakerLink(key: name, endpoint: mac.endpoint, me: pairings.id, mac: PairedMac(id: id, name: name, key: key),
                                      queue: network, onStats: { [weak self] s in
                guard let self, self.links[name] != nil else { return }
                let isNew = !self.isConnected(name)
                self.status[name] = Status(stats: s, lastHeard: Date())
                if isNew {
                    self.forgottenBy.remove(id)
                    self.publish()
                }
            }, onOutput: { [weak self] latency in
                guard let self, self.links[name] != nil, self.latencies[name] != latency else { return }
                self.latencies[name] = latency
                self.publish()
            }, onNeedsPairing: { [weak self] in
                // Keeps trying, because this answer proves nothing.
                self?.forgottenBy.insert(id)
            }, onEnd: { [weak self] in
                self?.links[name] = nil
                self?.status[name] = nil
                self?.latencies[name] = nil
                self?.publish()
            })
        }
        if changed { publish() }
    }

    // MARK: Playing

    func start() {
        guard !running else { return }
        message = nil
        do {
            try startAudio()
        } catch {
            stopAudio()
            message = error.localizedDescription
            return
        }
        running = true
        failures = 0
        waitingSince = Date()
        retryAfter = [:]
        connect()
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Playing sound on several Macs")
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopAudio()
        links = [:]
        status = [:]
        latencies = [:]
        running = false
        publish()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        meter.level = 0
        waitingSince = nil
        hearsNothing = false
        if bassTesting != nil {
            bassTesting = nil
            lock.sync { live.test = .none }
        }
        deepGuard = DeepSoundGuard()
        deepSpeakerReady = false
    }

    /// Follows outputs that come, go or change while playing.
    private func applyOutputs() {
        guard running else { return publish() }
        do {
            try startAudio()
            failures = 0
        } catch {
            failures += 1
            guard failures < 5 else {
                stop()
                message = error.localizedDescription
                return
            }
            // An output that has just connected may need a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if let self, self.running, self.failures > 0 { self.applyOutputs() }
            }
        }
    }

    /// Opens what should be playing, and leaves alone what already is.
    private func startAudio() throws {
        guard let own = ownOutput, let system = outputDevices.system else { throw AppError("This Mac has no sound output.") }
        // Everything that must close goes first, so no output is ever open twice.
        for (id, local) in locals {
            if let p = speaker(id), let device = localDevice(p), local.output.fits(device) { continue }
            local.output.stop()
            locals[id] = nil
            status[id] = nil
        }
        if output?.fits(own) != true {
            output?.stop()
            output = nil
            let new = SpeakerOutput(player: player, device: own, toSourceTime: { $0 })
            try new.start()
            output = new
        }
        for p in room.speakers where locals[p.id] == nil && Date() > retryAfter[p.id, default: .distantPast] {
            guard let device = localDevice(p) else { continue }
            do {
                locals[p.id] = try LocalSpeaker(key: p.id, device: device)
            } catch {
                // It may need a moment after connecting.
                retryAfter[p.id] = Date().addingTimeInterval(3)
                log.error("\(p.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if tap == nil || tapDevice?.object != system.object || tapDevice?.rate != system.rate {
            tap?.stop()
            tap = nil
            try startCapture()
            tapDevice = system
        }
        publish()
    }

    private func startCapture() throws {
        let tap = SystemTap()
        self.tap = tap
        let session = UInt32.random(in: 1...UInt32.max)
        let player = self.player
        let mixer = Mixer()
        var blocker: Blocker?
        var processor: SoundProcessor?
        var sweep = (number: 0, start: Int64(0))

        try tap.start { [weak self, weak tap] samples, time in
            guard let self, let tap else { return }
            let blocks = blocker ?? Blocker(session: session, sampleRate: tap.sampleRate)
            blocker = blocks
            var peak: Float = 0
            for s in samples { peak = max(peak, abs(s)) }
            let live = self.lock.sync { () -> Live in
                self.live.peak = max(self.live.peak, peak)
                return self.live
            }
            let rate = blocks.sampleRate
            let processing = processor ?? SoundProcessor(sampleRate: rate)
            processor = processing

            blocks.push(samples, hostTime: time) { index, captured, slice in
                func block(_ samples: [Int16], extra: Int64) -> AudioBlock {
                    AudioBlock(session: session, index: index, playTime: captured + live.delayNs + extra,
                               sampleRate: UInt32(rate), samples: samples)
                }
                // Runs during the test sounds too, so the movie carries on smoothly after them.
                let sound = processing.process(slice, live.sound)
                /// During a test sound the movie fades out under it, and back in afterwards.
                func faded(_ mixer: Mixer, _ test: [Int16]? = nil) -> [Int16] {
                    let movie = mixer.apply(Mix(left: 0, right: 0), to: sound)
                    guard let test else { return movie }
                    return zip(movie, test).map { Int16(clamping: Int($0) + Int($1)) }
                }
                switch live.test {
                case .none:
                    let mine = mixer.apply(live.source, to: sound, deepLevel: live.sourceDeepLevel)
                    player.insert(block(mine, extra: live.sourceDelayNs))
                    let heard = slice.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(slice.count)
                    let played = mine.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(mine.count) / (32_767 * 32_767)
                    self.lock.sync {
                        self.live.heard += heard
                        self.live.played += played
                        self.live.blocks += 1
                    }
                    for f in live.feeds {
                        f.link.send(block(f.link.mixer.apply(f.output.mix, to: sound, deepLevel: f.deepLevel), extra: f.output.delayNs + f.trimNs))
                    }
                case .sync(let name):
                    // Distance is left out here: the Macs are side by side while measuring.
                    player.insert(block(faded(mixer, SyncTest.block(index, .source, sampleRate: rate)), extra: 0))
                    for f in live.feeds {
                        f.link.send(block(faded(f.link.mixer, f.link.key == name ? SyncTest.block(index, .speaker, sampleRate: rate) : nil), extra: f.trimNs))
                    }
                case .identify(let name):
                    let chirp = SyncTest.block(index, .source, sampleRate: rate)
                    player.insert(block(faded(mixer, name == nil ? chirp : nil), extra: live.sourceDelayNs))
                    for f in live.feeds {
                        f.link.send(block(faded(f.link.mixer, f.link.key == name ? chirp : nil), extra: f.output.delayNs + f.trimNs))
                    }
                case .bass(let name, let number):
                    if sweep.number != number { sweep = (number, index) }
                    func bass(_ level: Float) -> [Int16] { BassTest.block(index - sweep.start, level: level, sampleRate: rate) }
                    player.insert(block(faded(mixer, name.isEmpty ? bass(live.sourceLevel) : nil), extra: live.sourceDelayNs))
                    for f in live.feeds {
                        f.link.send(block(faded(f.link.mixer, f.link.key == name ? bass(f.output.level) : nil), extra: f.output.delayNs + f.trimNs))
                    }
                }
            }
        }
    }

    private func stopAudio() {
        tap?.stop()
        tap = nil
        tapDevice = nil
        output?.stop()
        output = nil
        locals.values.forEach { $0.output.stop() }
        locals = [:]
        player.reset()
    }

    private func tick() {
        let peak = lock.sync { () -> Float in
            defer { live.peak = 0 }
            return live.peak
        }
        // Setting a published value redraws its views even if it is the same, so skip that in silence.
        let decayed = max(peak, meter.level * 0.8)
        let next = decayed < 0.0001 ? 0 : decayed
        if next != meter.level { meter.level = next }
        if next > 0 { waitingSince = nil }
        let nothing = waitingSince.map { Date().timeIntervalSince($0) > 4 } ?? false
        if nothing != hearsNothing { hearsNothing = nothing }
        ticks += 1
        if ticks % 50 == 0 { logPlayback() }
        if ticks % 5 == 0 {
            var isNew = false
            for (id, local) in locals {
                isNew = isNew || status[id] == nil
                status[id] = Status(stats: local.stats, lastHeard: Date())
            }
            if isNew { publish() }
            if room.speakers.contains(where: { locals[$0.id] == nil && localDevice($0) != nil }) { applyOutputs() }
        }
        // A speaker that went quiet may have restarted. Drop it, and connect again if it is back.
        for (name, s) in status where links[name] != nil && !s.connected && Date() > retryAfter[name, default: .distantPast] {
            links[name] = nil
            status[name] = nil
            publish()
        }
        connect()
        checkDeepSpeaker()
    }

    private func logPlayback() {
        func line(_ name: String, _ s: SpeakerStats) {
            log.debug("\(name, privacy: .public): dropouts \(s.missingBlocks) late \(s.lateBlocks) error \(s.errorMs, format: .fixed(precision: 2)) ms waiting \(s.bufferedMs, format: .fixed(precision: 0)) ms")
        }
        line("this Mac", player.stats(roundTripMs: 0))
        for (i, p) in room.speakers.enumerated() {
            if let s = status[p.id]?.stats { line("speaker \(i + 1)", s) }
        }
        log.debug("sound: voices \(self.room.voices.rawValue, privacy: .public) night \(self.room.nightMode) split \(self.deepSoundFrom != nil)")
        let (heard, played) = lock.sync { () -> (Double, Double) in
            defer { (live.heard, live.played, live.blocks) = (0, 0, 0) }
            func db(_ power: Double) -> Double { 10 * log10(power / max(live.blocks, 1) + 1e-12) }
            return (db(live.heard), db(live.played))
        }
        log.debug("captured \(heard, format: .fixed(precision: 1)) dB, played \(played, format: .fixed(precision: 1)) dB")
    }

    // MARK: Tests

    var testing: Bool { lock.sync { live.test != .none } }

    /// Plays three chirps from one Mac, so you can hear which one it is. Nil means this Mac.
    func identify(_ name: String?) {
        guard running, !testing else { return }
        lock.sync { live.test = .identify(name) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.lock.sync { self?.live.test = .none }
        }
    }

    /// Plays a low sweep from this Mac and then from each connected one, so you can hear which has the best bass.
    func playBassTest() {
        guard running, !testing else { return }
        bassStep([""] + room.speakers.map(\.id).filter(isConnected))
    }

    private func bassStep(_ macs: [String]) {
        guard let name = macs.first else {
            bassTesting = nil
            lock.sync { live.test = .none }
            return
        }
        sweeps += 1
        let number = sweeps
        bassTesting = name
        lock.sync { live.test = .bass(name, number) }
        // The delay to the speakers is about the same for every step, so the name stays with the sound.
        DispatchQueue.main.asyncAfter(deadline: .now() + BassTest.seconds + 0.6) { [weak self] in
            // Stopped, or stopped and started again, in the meantime.
            guard let self, self.bassTesting != nil, self.sweeps == number else { return }
            self.bassStep(macs.dropFirst().filter { self.isConnected($0) })
        }
    }

    /// The Timing slider goes this far each way.
    static let mostTrimMs = 250.0

    /// Why a speaker has to be set by ear, if it does.
    func cannotMeasure(_ p: Placed) -> String? {
        if p.kind == .headphones { return "The microphone cannot hear headphones. Set Timing by ear." }
        if ownOutput?.kind == .headphones { return "This Mac plays through headphones, which the microphone cannot hear. Set Timing by ear." }
        if MicrophoneRecorder.builtIn == nil { return "This Mac has no built-in microphone. Set Timing by ear." }
        return nil
    }

    /// Plays chirps on this Mac and one speaker, records them with this Mac's microphone and compares arrival times.
    func measure(_ name: String) {
        guard running, !testing, status[name]?.connected == true else { return }
        measuring = name
        message = nil
        results[name] = nil
        lock.sync { live.test = .sync(name) }
        microphone.record(seconds: 12) { [weak self] recording in
            guard let self else { return }
            self.lock.sync { self.live.test = .none }
            switch recording {
            case .failure(let error):
                self.measuring = nil
                self.message = error.localizedDescription
            case .success(let (samples, rate)):
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = SyncTest.analyze(samples, sampleRate: rate)
                    DispatchQueue.main.async {
                        self.measuring = nil
                        self.results[name] = result
                        if result == nil {
                            self.message = "Could not hear both clearly. Put them side by side, turn both up to about half, and try again."
                        }
                    }
                }
            }
        }
    }

    func applyCorrection(_ name: String) {
        guard let result = results[name], result.isSteady,
              let i = room.speakers.firstIndex(where: { $0.id == name }) else { return }
        room.speakers[i].trimMs = min(max(room.speakers[i].trimMs - result.offsetMs, -Self.mostTrimMs), Self.mostTrimMs)
        results[name] = nil
    }
}
