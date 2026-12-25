import SwiftUI

/// The Mac playing the movie: the room fills the window, with the controls and the list of Macs over it.
struct SourceView: View {
    @ObservedObject var engine: SourceEngine
    /// The Mac whose settings are open. An empty name is this Mac, nil is none.
    @State private var selected: String? = ""

    var body: some View {
        RoomMap(engine: engine, selected: $selected)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
            // Part of the content, not an inspector: the toolbar centres the switch beside an inspector, so the switch
            // would jump whenever the panel came or went.
            .safeAreaInset(edge: .trailing, spacing: 0) {
                RoomPanel(engine: engine, selected: $selected)
                    .frame(width: 312)
                    .background {
                        Rectangle().fill(.regularMaterial)
                            .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                            .ignoresSafeArea()
                    }
            }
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
                    Text("All Macs").fontWeight(.medium).fixedSize()
                    Slider(value: $engine.room.master, in: 0...1) { Text("All Macs volume") }
                        .labelsHidden()
                        .frame(minWidth: 70, maxWidth: 130)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glassCapsule()
                .help("Turns every Mac up or down together")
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
            let macs = 1 + room.speakers.filter { isConnected($0.name) }.count
            return macs == 1 ? "Playing on this Mac only" : "Playing on \(macs) Macs"
        }
        if room.speakers.isEmpty { return "Add a Mac to begin" }
        let macs = 1 + room.speakers.count - offline.count
        return macs == 1 ? "Ready on this Mac only" : "Ready on \(macs) Macs"
    }

    var statusDetail: String {
        if offline.count == 1 { return "\(offline[0]) is offline" }
        if offline.count > 1 { return "\(offline.count) Macs are offline" }
        guard running else {
            return room.speakers.isEmpty ? "You can also start with just this one" : "Click Start, then play your movie"
        }
        if hearsNothing { return "Play your movie" }
        if room.speakers.isEmpty { return "Add another Mac at any time" }
        if let name = room.speakers.first(where: { !isConnected($0.name) })?.name { return "Connecting to \(name)…" }
        return inSync ? "All Macs in sync" : "Getting the Macs in step…"
    }
}
