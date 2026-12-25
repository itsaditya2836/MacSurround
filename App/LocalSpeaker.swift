import Foundation

/// Takes one speaker's part from the capture queue.
protocol SpeakerFeed: AnyObject {
    /// The `id` of its `SourceEngine.Placed`.
    var key: String { get }
    /// Used only on the capture queue.
    var mixer: Mixer { get }
    func send(_ block: AudioBlock)
}

/// A Bluetooth, wired or HDMI speaker connected to this Mac, with its own place in the room.
final class LocalSpeaker: SpeakerFeed {
    let key: String
    let mixer = Mixer()
    let output: SpeakerOutput
    private let player = Player()

    init(key: String, device: Outputs.Device) throws {
        self.key = key
        output = SpeakerOutput(player: player, device: device, toSourceTime: { $0 })
        try output.start()
    }

    func send(_ block: AudioBlock) { player.insert(block) }

    var stats: SpeakerStats { player.stats(roundTripMs: 0) }
}
