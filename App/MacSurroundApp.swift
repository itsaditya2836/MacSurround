import SwiftUI

@main
struct MacSurroundApp: App {
    var body: some Scene {
        Window("MacSurround", id: "main") {
            ContentView()
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1080, height: 680)
    }
}

struct ContentView: View {
    private enum Mode { case source, speaker }

    @State private var mode = Mode.source
    @StateObject private var source = SourceEngine()
    @StateObject private var speaker = SpeakerEngine()

    private var running: Bool { mode == .source ? source.running : speaker.running }

    var body: some View {
        Group {
            switch mode {
            case .source: SourceView(engine: source)
            case .speaker: SpeakerView(engine: speaker)
            }
        }
        .frame(minWidth: 940, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("What this Mac does", selection: $mode) {
                    Text("Play from this Mac").tag(Mode.source)
                    Text("Use as speaker").tag(Mode.speaker)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(source.running)
                .help(source.running ? "Stop playing first" : "Choose what this Mac does")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: toggle) {
                    Label(running ? "Stop" : "Start", systemImage: running ? "stop.fill" : "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .onAppear { source.browse() }
        .onChange(of: mode) { _, mode in
            // Choosing "Use as speaker" makes this Mac available at once.
            if mode == .speaker { speaker.start() } else { speaker.stop() }
        }
    }

    private func toggle() {
        switch mode {
        case .source: source.running ? source.stop() : source.start()
        case .speaker: speaker.running ? speaker.stop() : speaker.start()
        }
    }
}

// MARK: - The Mac playing the movie

struct SourceView: View {
    @ObservedObject var engine: SourceEngine
    /// Nil selects this Mac.
    @State private var selected: String?

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 210, ideal: 220, max: 300)
        } detail: {
            VStack(spacing: 12) {
                RoomMap(engine: engine, selected: $selected).frame(maxWidth: .infinity, maxHeight: .infinity)
                if let message = engine.message { messageRow(message) }
                statusRow
            }
            .padding(16)
            .inspector(isPresented: .constant(true)) {
                inspector.inspectorColumnWidth(min: 270, ideal: 280, max: 340)
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        // The list needs a value for this Mac, so it uses an empty name.
        List(selection: Binding<String?>(get: { selected ?? "" }, set: { selected = ($0 ?? "").isEmpty ? nil : $0 })) {
            Section("In this room") {
                MacRow(name: "This Mac", detail: engine.outputs[0].role.rawValue).tag("")
                ForEach(engine.room.speakers) { speaker in
                    HStack {
                        MacRow(name: speaker.name, detail: engine.state(of: speaker.name)).opacity(engine.isOffline(speaker.name) ? 0.6 : 1)
                        Spacer(minLength: 4)
                        if engine.isOffline(speaker.name) {
                            Button("Remove", systemImage: "minus.circle") { remove(speaker.name) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove from room")
                        }
                    }
                    .tag(speaker.name)
                    .contextMenu { Button("Remove from Room") { remove(speaker.name) } }
                }
            }
            Section("Nearby") {
                if engine.nearby.isEmpty {
                    Text(engine.found.isEmpty
                        ? "No other Macs found. Open MacSurround on another Mac and choose “Use as speaker”."
                        : "All nearby Macs are in the room.")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                        .selectionDisabled()
                }
                ForEach(engine.nearby, id: \.self) { name in
                    HStack {
                        MacRow(name: name, detail: nil)
                        Spacer(minLength: 4)
                        Button("Add") {
                            engine.add(name)
                            selected = name
                        }
                        .controlSize(.small)
                    }
                    .selectionDisabled()
                    .draggable(name)
                    .help("Drag into the room, or click Add")
                }
            }
        }
        .onDeleteCommand { if let selected { remove(selected) } }
    }

    private func remove(_ name: String) {
        if selected == name { selected = nil }
        engine.remove(name)
    }

    // MARK: Status

    private var statusRow: some View {
        HStack(spacing: 12) {
            Text(status).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            LevelIndicator(level: engine.level).frame(width: 120).opacity(engine.running ? 1 : 0)
        }
        .font(.callout)
        // Always two lines tall, so the map does not jump when the text changes.
        .frame(height: 32)
    }

    private var status: String {
        guard engine.running else {
            return engine.room.speakers.isEmpty ? "Add a Mac from the sidebar, then click Start." : "Click Start, then play your movie."
        }
        if engine.level < 0.0001 {
            return "No sound yet. If a movie is playing, allow MacSurround in System Settings > Privacy & Security > Screen & System Audio Recording."
        }
        let macs = 1 + engine.room.speakers.filter { engine.isConnected($0.name) }.count
        return macs == 1 ? "Playing on this Mac only" : "Playing on \(macs) Macs"
    }

    private func messageRow(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Dismiss") { engine.message = nil }.controlSize(.small)
        }
        .font(.callout)
    }

    // MARK: Inspector

    @ViewBuilder private var inspector: some View {
        if let i = engine.room.speakers.firstIndex(where: { $0.name == selected }) {
            let speaker = engine.room.speakers[i]
            SpeakerInspector(engine: engine, speaker: binding(for: speaker), output: engine.outputs[i + 1]) { remove(speaker.name) }
                .id(speaker.name)
        } else {
            thisMac
        }
    }

    /// Looks the Mac up by name each time, so it stays safe after the Mac is removed.
    private func binding(for speaker: SourceEngine.Placed) -> Binding<SourceEngine.Placed> {
        Binding(get: { engine.room.speakers.first { $0.name == speaker.name } ?? speaker }, set: { new in
            if let i = engine.room.speakers.firstIndex(where: { $0.name == speaker.name }) { engine.room.speakers[i] = new }
        })
    }

    private var thisMac: some View {
        Form {
            Section("This Mac") {
                Picker("Position", selection: position) {
                    ForEach([Role.left, .centre, .right], id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                DistanceRow(output: engine.outputs[0])
            }
            Section("Sound") {
                SoundControls(speaker: $engine.room.source)
                Button("Play test sound") { engine.identify(nil) }.disabled(!engine.running)
            }
            Section {
                LabeledContent("Delay") { Text("\(Int(engine.room.delayMs)) ms").monospacedDigit() }
                Slider(value: $engine.room.delayMs, in: 30...300).labelsHidden().accessibilityLabel("Delay")
            } footer: {
                Text("Lower keeps the sound closer to the picture. Raise it if you hear gaps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Where this Mac sits, even while it plays the full mix. Nothing is chosen when it is behind you.
    private var position: Binding<Role?> {
        Binding(get: {
            let role = Role(angle: Room(seat: engine.room.seat).angle(of: engine.room.source.place))
            return [.left, .centre, .right].contains(role) ? role : nil
        }, set: { role in
            if let role { withAnimation { engine.moveThisMac(to: role) } }
        })
    }
}

struct MacRow: View {
    let name: String
    let detail: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: {
            Image(systemName: "laptopcomputer")
        }
        .help(name)
    }
}

struct DistanceRow: View {
    let output: Room.Output

    var body: some View {
        LabeledContent("Distance from you") { Text("\(output.distance, specifier: "%.1f") m").monospacedDigit() }
    }
}

struct SoundControls: View {
    @Binding var speaker: SourceEngine.Placed

    var body: some View {
        Slider(value: $speaker.volume, in: 0...1) { Text("Volume") } minimumValueLabel: {
            Image(systemName: "speaker.fill")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill")
        }
        .labelsHidden()
        .foregroundStyle(.secondary)
        Toggle("Play the full mix", isOn: $speaker.fullMix)
            .help("Plays the whole soundtrack instead of the part for this position")
    }
}

struct SpeakerInspector: View {
    @ObservedObject var engine: SourceEngine
    @Binding var speaker: SourceEngine.Placed
    let output: Room.Output
    let remove: () -> Void
    @State private var showDetails = false

    private var connected: Bool { engine.isConnected(speaker.name) }

    var body: some View {
        Form {
            Section(speaker.name) {
                LabeledContent("Status", value: engine.state(of: speaker.name))
                LabeledContent("Position", value: output.role.rawValue)
                DistanceRow(output: output)
            }
            Section("Sound") {
                SoundControls(speaker: $speaker)
                Button("Play test sound") { engine.identify(speaker.name) }.disabled(!connected || engine.measuring != nil)
            }
            Section {
                if engine.measuring == speaker.name {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Listening for 12 seconds…").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Measure sync") { engine.measure(speaker.name) }.disabled(!connected || engine.measuring != nil)
                }
                if let r = engine.results[speaker.name] { result(r) }
                if speaker.trimMs != 0 {
                    LabeledContent("Correction") {
                        Text("\(speaker.trimMs, specifier: "%.2f") ms").monospacedDigit()
                        Button("Clear") { speaker.trimMs = 0 }.controlSize(.small)
                    }
                }
                if connected, let s = engine.status[speaker.name]?.stats {
                    DisclosureGroup("Connection details", isExpanded: $showDetails) { StatsRows(stats: s) }
                }
            } header: {
                Text("Timing")
            } footer: {
                Text("To measure, put the two Macs side by side.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Remove from room", role: .destructive, action: remove)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func result(_ r: SyncTest.Result) -> some View {
        if r.isSteady {
            LabeledContent("Result") {
                Text("\(abs(r.offsetMs), specifier: "%.2f") ms \(r.offsetMs >= 0 ? "late" : "early")").monospacedDigit()
                Button("Correct") { engine.applyCorrection(speaker.name) }.controlSize(.small)
            }
        } else {
            Text("The result is not reliable: the chirps disagree by \(r.spreadMs, specifier: "%.1f") ms. This Mac moved \(r.sourceSpreadMs, specifier: "%.1f") ms and the speaker \(r.speakerSpreadMs, specifier: "%.1f") ms.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - A speaker Mac

struct SpeakerView: View {
    @ObservedObject var engine: SpeakerEngine
    @State private var showDetails = false

    var body: some View {
        // Margins instead of a narrower form, so the toolbar looks the same across the window.
        GeometryReader { geometry in
            form.contentMargins(.horizontal, max(0, (geometry.size.width - 560) / 2), for: .scrollContent)
        }
    }

    private var form: some View {
        Form {
            Section {
                LabeledContent("Status", value: engine.running ? (engine.playing ? "Playing" : "Ready") : "Off")
                LabeledContent("Name", value: engine.name)
                if let s = engine.stats {
                    DisclosureGroup("Connection details", isExpanded: $showDetails) { StatsRows(stats: s) }
                }
                if let message = engine.message {
                    Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Speaker")
            } footer: {
                Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var help: String {
        if !engine.running { return "Click Start to let another Mac play sound here." }
        if engine.playing { return "Sound is coming from another Mac." }
        return "On the Mac playing your movie, add this Mac from the sidebar. While this is on, any Mac on your network can play sound here."
    }
}

struct StatsRows: View {
    let stats: SpeakerStats

    var body: some View {
        row("Network round trip", String(format: "%.1f ms", stats.roundTripMs))
        row("Sound waiting to play", String(format: "%.0f ms", stats.bufferedMs))
        row("Timing error", String(format: "%.2f ms", stats.errorMs))
        row("Dropouts", "\(stats.missingBlocks)")
    }

    private func row(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).monospacedDigit() }.font(.callout)
    }
}
