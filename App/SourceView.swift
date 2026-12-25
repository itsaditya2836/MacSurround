import SwiftUI

/// The Mac playing the movie: the room, with the controls over it.
struct SourceView: View {
    @ObservedObject var engine: SourceEngine
    /// The Mac whose settings are open. An empty name is this Mac, nil is none.
    @Binding var selected: String?

    var body: some View {
        RoomMap(engine: engine, selected: $selected)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let message = engine.message {
                Notice(text: message) { engine.message = nil }
            } else if engine.hearsNothing {
                Notice(text: "If a movie is playing, allow MacSurround in System Settings > Privacy & Security > Screen & System Audio Recording.")
            }
            HStack(spacing: 16) {
                StartButton(engine: engine)
                VStack(alignment: .leading, spacing: 1) {
                    Text(engine.statusTitle).font(.headline)
                    Text(engine.statusDetail).foregroundStyle(.secondary)
                }
                .lineLimit(1).truncationMode(.middle)
                .help(engine.statusDetail)
                .accessibilityElement(children: .combine)
                .layoutPriority(1)
                Spacer(minLength: 0)
                if engine.running { LevelIndicator(meter: engine.meter).frame(width: 72) }
                HStack(spacing: 12) {
                    Text("All \(engine.noun)s").fontWeight(.medium).fixedSize()
                    Slider(value: $engine.room.master, in: 0...1) { Text("All \(engine.noun)s volume") }
                        .labelsHidden()
                        .frame(minWidth: 70, maxWidth: 130)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glassCapsule()
                .help("Turns every \(engine.noun) up or down together")
            }
            .glassGroup()
        }
        .padding(16)
    }
}

struct StartButton: View {
    @ObservedObject var engine: SourceEngine

    var body: some View {
        Button { engine.running ? engine.stop() : engine.start() } label: {
            Label(engine.running ? "Stop" : "Start", systemImage: engine.running ? "stop.fill" : "play.fill")
                .labelStyle(.titleAndIcon)
        }
        .mainButton(prominent: !engine.running)
        .keyboardShortcut(.return, modifiers: .command)
        .fixedSize()
    }
}

/// An error, or a permission that is missing.
struct Notice: View {
    let text: String
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            // The limit matters: without it, the window's smallest height is worked out from one word per line.
            Text(text).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(text)
            Spacer(minLength: 8)
            if let dismiss { Button("Dismiss", action: dismiss).controlSize(.small) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

extension SourceEngine {
    /// What is happening, for the window and the menu bar.
    var statusTitle: String {
        if running {
            if hearsNothing { return "No sound yet" }
            let macs = 1 + room.speakers.filter { isConnected($0.id) }.count
            return macs == 1 ? "Playing on this Mac only" : "Playing on \(macs) \(noun)s"
        }
        if room.speakers.isEmpty { return "Add a speaker to begin" }
        let macs = 1 + room.speakers.filter { !isOffline($0.id) && obstacle($0.id) == nil }.count
        return macs == 1 ? "Ready on this Mac only" : "Ready on \(macs) \(noun)s"
    }

    var statusDetail: String {
        if offline.count == 1 { return "\(offline[0]) is offline" }
        if offline.count > 1 { return "\(offline.count) \(noun)s are offline" }
        if let name = room.speakers.first(where: { obstacle($0.id) != nil })?.name {
            return obstacle(name) == .thisMacNeedsUpdate ? "Update this Mac to use \(name)" : "\(name) needs \(obstacle(name) == .needsPairing ? "pairing" : "an update")"
        }
        guard running else {
            return room.speakers.isEmpty ? "You can also start with just this one" : "Click Start, then play your movie"
        }
        if hearsNothing { return "Play your movie" }
        if room.speakers.isEmpty { return "Add another speaker at any time" }
        if let name = room.speakers.first(where: { !isConnected($0.id) })?.name { return "Connecting to \(name)…" }
        return inSync ? "All \(noun)s in sync" : "Getting the \(noun)s in step…"
    }
}
