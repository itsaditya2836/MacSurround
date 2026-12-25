import Foundation

/// Decides which sound output of this Mac plays what, so that no output ever plays twice.
public enum OutputPlan {
    public struct Device: Equatable, Sendable {
        public var uid: String
        public var isBuiltIn: Bool

        public init(uid: String, isBuiltIn: Bool) {
            self.uid = uid
            self.isBuiltIn = isBuiltIn
        }
    }

    /// The output for this Mac's own part.
    /// - Parameters:
    ///   - chosen: what was picked in "Plays through". Nil follows macOS.
    ///   - system: the output macOS uses. It may be one that is not in `connected`, such as AirPlay.
    ///   - taken: outputs that are speakers of their own in the room.
    public static func own(chosen: String?, system: String?, connected: [Device], taken: Set<String>) -> String? {
        if let chosen, !taken.contains(chosen), connected.contains(where: { $0.uid == chosen }) { return chosen }
        if let system, !taken.contains(system) { return system }
        // macOS switches to a Bluetooth speaker when it connects. If that one has its own place in the room, this
        // Mac's part stays on its own speakers.
        let free = connected.filter { !taken.contains($0.uid) }
        return (free.first(where: \.isBuiltIn) ?? free.first)?.uid ?? system
    }

    /// Outputs that can be added to the room as speakers of their own.
    public static func offers(chosen: String?, system: String?, connected: [Device], taken: Set<String>) -> [String] {
        // Following macOS, this Mac can always go back to its built-in speakers and leave the other output free.
        let builtIn = connected.first { $0.isBuiltIn && !taken.contains($0.uid) }?.uid
        let isChosen = chosen.map { c in !taken.contains(c) && connected.contains { $0.uid == c } } ?? false
        let home = isChosen ? chosen : builtIn ?? own(chosen: chosen, system: system, connected: connected, taken: taken)
        return connected.map(\.uid).filter { !taken.contains($0) && $0 != home }
    }
}

/// Works out how long everything has to wait so that the slowest speaker can still be on time.
public enum DelayPlan {
    public struct Need: Equatable, Sendable {
        public var name: String
        /// From handing sound to the output until it is heard.
        public var latencyMs: Double
        /// The saved correction. Below zero, the speaker plays earlier and so needs its sound earlier.
        public var trimMs: Double
        public var isRemote: Bool

        public init(name: String, latencyMs: Double, trimMs: Double = 0, isRemote: Bool) {
            self.name = name
            self.latencyMs = latencyMs
            self.trimMs = trimMs
            self.isRemote = isRemote
        }

        /// In steps of 10 ms, so a small change in latency does not make the sound jump.
        public var leastMs: Double {
            let margin = isRemote ? DelayPlan.networkMarginMs : DelayPlan.localMarginMs
            return min(((latencyMs - trimMs + margin) / 10).rounded(.up) * 10, DelayPlan.mostMs)
        }
    }

    public struct Choice: Equatable, Sendable {
        public var ms: Double
        /// The speaker that needs more than the slider says.
        public var because: String?
    }

    /// Capturing and cutting into blocks takes about 17 ms. The rest is for a busy Mac.
    public static let localMarginMs = 40.0
    /// The same, plus the trip over the network.
    public static let networkMarginMs = 60.0
    /// `Player` holds more than this at every sample rate up to 176.4 kHz.
    public static let mostMs = 650.0
    /// For a Mac that does not say, because it has version 0.7: about what built-in speakers need.
    public static let unknownLatencyMs = 25.0

    public static func choose(slider: Double, _ needs: [Need]) -> Choice {
        guard let most = needs.max(by: { $0.leastMs < $1.leastMs }), most.leastMs > slider else { return Choice(ms: slider) }
        return Choice(ms: most.leastMs, because: most.name)
    }
}
