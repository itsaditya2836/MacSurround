import Combine
import CoreAudio
import Foundation

/// The sound outputs connected to this Mac, and which one this Mac's own part plays through.
/// It only looks and listens: the output and volume set in macOS never change.
final class Outputs: ObservableObject {
    struct Device: Equatable, Identifiable {
        enum Kind: String, Codable { case mac, headphones, speaker, display }

        var object: AudioObjectID
        var uid: String
        var name: String
        var kind: Kind
        var isBuiltIn: Bool
        /// Built-in speakers and headphone jack in one, as on older Macs. macOS switches between the two.
        var isShared = false
        var rate: Double
        /// From Core Audio's timestamp until the sound is heard.
        var latencyNs: Int64
        /// How far ahead of that timestamp Core Audio asks for sound.
        var leadNs: Int64
        var id: String { uid }

        /// From handing over sound until it is heard.
        var totalMs: Double { Double(latencyNs + leadNs) / 1e6 }
    }

    /// The choice in "Plays through". The name is kept for when it is not connected.
    struct Chosen: Codable, Equatable {
        var uid: String
        var name: String
    }

    static let shared = Outputs()

    /// Connected and usable. AirPlay is left out, because it is about two seconds late, and so are virtual outputs.
    @Published private(set) var devices: [Device] = []
    /// The output macOS uses, whatever kind it is.
    @Published private(set) var system: Device?
    /// Nil follows macOS.
    @Published var chosen: Chosen? {
        didSet {
            guard chosen != oldValue else { return }
            defaults.set(chosen.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
            changed.send()
        }
    }
    /// After any change. On the main queue.
    let changed = PassthroughSubject<Void, Never>()

    private static let key = "output"
    private let defaults: UserDefaults
    private let scan: () -> (devices: [Device], system: Device?)
    private var listener: AudioObjectPropertyListenerBlock?
    private var watched: Set<AudioObjectID> = []

    init(defaults: UserDefaults = .standard, scan: @escaping () -> (devices: [Device], system: Device?) = Outputs.connected) {
        self.defaults = defaults
        self.scan = scan
        chosen = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Chosen.self, from: $0) }
        listener = { [weak self] _, _ in
            self?.refresh()
            // A Bluetooth output may not know its latency yet when it first appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refresh() }
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] { listen(.system, selector) }
        refresh()
    }

    func refresh() {
        let now = scan()
        // Older ones are gone from Core Audio, and their listeners with them.
        watched.formIntersection((now.devices + [now.system].compactMap { $0 }).map(\.object))
        for d in now.devices + [now.system].compactMap({ $0 }) where watched.insert(d.object).inserted {
            listen(d.object, kAudioDevicePropertyNominalSampleRate)
            listen(d.object, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput)
            listen(d.object, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        }
        guard now.devices != devices || now.system != system else { return }
        devices = now.devices
        system = now.system
        changed.send()
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        guard let listener else { return }
        var where_ = address(selector, scope)
        AudioObjectAddPropertyListenerBlock(object, &where_, .main, listener)
    }

    func device(_ uid: String) -> Device? { devices.first { $0.uid == uid } }

    private var plan: [OutputPlan.Device] { devices.map { .init(uid: $0.uid, isBuiltIn: $0.isBuiltIn) } }

    /// What this Mac's own part plays through now. `taken` are the outputs with a place of their own in the room.
    func own(taken: Set<String> = []) -> Device? {
        let uid = OutputPlan.own(chosen: chosen?.uid, system: system?.uid, connected: plan, taken: taken)
        return uid.flatMap { u in device(u) ?? (system?.uid == u ? system : nil) }
    }

    func offers(taken: Set<String>) -> [Device] {
        OutputPlan.offers(chosen: chosen?.uid, system: system?.uid, connected: plan, taken: taken).compactMap(device)
    }

    // MARK: Core Audio

    static func connected() -> (devices: [Device], system: Device?) {
        let ids = AudioObjectID.system.objects(kAudioHardwarePropertyDevices)
        let system = (try? AudioObjectID.defaultOutput()).flatMap { Device($0) }
        let devices = ids.filter { id in
            let transport = (try? id.read(kAudioDevicePropertyTransportType, initial: UInt32(0))) ?? 0
            let usable = (try? id.read(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput, initial: UInt32(0))) ?? 0
            let hidden = (try? id.read(kAudioDevicePropertyIsHidden, initial: UInt32(0))) ?? 0
            return usable != 0 && hidden == 0 && Self.transports.contains(transport)
        }.compactMap { Device($0) }
        return (devices.sorted { ($0.isBuiltIn ? 0 : 1, $0.name) < ($1.isBuiltIn ? 0 : 1, $1.name) }, system)
    }

    private static let transports: Set<UInt32> = [
        kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeBluetooth,
        kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
        kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeFireWire,
    ]
}

private extension Outputs.Device {
    /// Nil if it has no output, or went away.
    init?(_ id: AudioObjectID) {
        let scope = kAudioObjectPropertyScopeOutput
        guard let stream = id.objects(kAudioDevicePropertyStreams, scope).first,
              let uid = try? id.readString(kAudioDevicePropertyDeviceUID), let name = try? id.readString(kAudioObjectPropertyName),
              let rate = try? id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)), rate > 0,
              let latency = try? id.outputLatencyNs() else { return nil }
        let transport = (try? id.read(kAudioDevicePropertyTransportType, initial: UInt32(0))) ?? 0
        let terminal = (try? stream.read(kAudioStreamPropertyTerminalType, initial: UInt32(0))) ?? 0
        let source = (try? id.read(kAudioDevicePropertyDataSource, scope, initial: UInt32(0))) ?? 0
        let frames = ((try? id.read(kAudioDevicePropertyBufferFrameSize, scope, initial: UInt32(0))) ?? 512)
            + ((try? id.read(kAudioDevicePropertySafetyOffset, scope, initial: UInt32(0))) ?? 0)
        let isJack = source == Self.jack
        let isBuiltIn = transport == kAudioDeviceTransportTypeBuiltIn
        let isDisplay = transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort
        let kind: Kind = isJack || terminal == kAudioStreamTerminalTypeHeadphones || terminal == 0x0302 ? .headphones
            : isBuiltIn ? .mac : isDisplay ? .display : .speaker
        self.init(object: id, uid: uid, name: name, kind: kind,
                  // A jack that is a device of its own is like any other speaker.
                  isBuiltIn: isBuiltIn && (kind == .mac || id.sources.count > 1), isShared: isBuiltIn && isJack && id.sources.count > 1,
                  rate: rate, latencyNs: latency, leadNs: Int64(Double(frames) / rate * 1e9))
    }

    /// 'hdpn'
    static let jack: UInt32 = 0x6864_706E
}

extension Outputs.Device.Kind {
    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .headphones: "headphones"
        case .speaker: "hifispeaker"
        case .display: "display"
        }
    }
}

private extension AudioObjectID {
    /// What one device can switch between, such as speakers and headphone jack.
    var sources: [AudioObjectID] { objects(kAudioDevicePropertyDataSources, kAudioObjectPropertyScopeOutput) }
}
