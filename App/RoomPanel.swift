import SwiftUI

/// The one list of Macs. Choosing a Mac here or on the map opens its settings inside its row.
struct RoomPanel: View {
    @ObservedObject var engine: SourceEngine
    @Binding var selected: String?
    let forget: (DeviceID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Stays put beside the title bar, which takes the clicks up here. Everything clickable scrolls below it.
            PanelHeader("In this room").padding(.top, 19).padding(.bottom, 4)
            list
        }
        .padding(.horizontal, 10)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    MacRow(name: "This Mac", output: engine.outputs[0], offline: false, open: open(""),
                           volume: $engine.room.source.volume) {
                        ThisMacSettings(engine: engine)
                    }
                    .id("")
                    ForEach(Array(zip(engine.room.speakers, engine.outputs.dropFirst())), id: \.0.id) { speaker, output in
                        MacRow(name: speaker.name, output: output, offline: engine.isOffline(speaker.name),
                               problem: engine.obstacle(speaker.name) == nil ? nil : engine.state(of: speaker.name),
                               pair: engine.obstacle(speaker.name) == .needsPairing ? { engine.pair(speaker.name) } : nil,
                               open: open(speaker.name), volume: engine.binding(for: speaker).volume) {
                            SpeakerSettings(engine: engine, speaker: engine.binding(for: speaker)) {
                                selected = ""
                                engine.remove(speaker.name)
                            }
                        }
                        .id(speaker.name)
                    }
                    PanelHeader("Nearby").padding(.top, 14)
                    nearby
                    PanelHeader("Sound").padding(.top, 20)
                    SoundSettingsView(engine: engine).padding(.horizontal, 10)
                    PairedMacs(pairings: engine.pairings, forget: forget)
                }
                .padding(.bottom, 18)
            }
            // Never shown, whatever the setting in System Settings. Scrolling itself still works.
            .scrollIndicators(.never)
            // Without this, rows would scroll over the heading.
            .clipped()
            .onChange(of: selected) { _, name in
                if let name { withAnimation { scroll.scrollTo(name) } }
            }
        }
    }

    private func open(_ name: String) -> Binding<Bool> {
        Binding(get: { selected == name }, set: { selected = $0 ? name : nil })
    }

    @ViewBuilder private var nearby: some View {
        ForEach(engine.nearby, id: \.self) { name in
            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer").symbolRenderingMode(.monochrome).font(.title3).frame(width: 28).accessibilityHidden(true)
                Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button("Add") {
                    engine.add(name) { selected = name }
                }
                .accessibilityLabel("Add \(name)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .draggable(name)
            .help("\(name). Drag into the room, or click Add.")
        }
        if engine.nearby.isEmpty {
            Group {
                if engine.room.speakers.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Looking for other Macs…").fontWeight(.semibold)
                        PanelStep(number: 1, text: "Open MacSurround on another Mac on this Wi-Fi.")
                        PanelStep(number: 2, text: "Choose “Use as speaker” there.")
                        PanelStep(number: 3, text: "It appears here. Click Add.")
                    }
                } else {
                    Text("No other Macs nearby.").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
        }
    }
}

/// The name of a section in the right panel.
struct PanelHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline).fontWeight(.semibold).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One line of numbered instructions.
struct PanelStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(number).").monospacedDigit()
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// One Mac: its name, place and volume, and its settings while it is open.
private struct MacRow<Settings: View>: View {
    let name: String
    let output: Room.Output
    let offline: Bool
    /// Why it cannot play yet, although it is on the network.
    var problem: String?
    var pair: (() -> Void)?
    @Binding var open: Bool
    @Binding var volume: Double
    @ViewBuilder let settings: Settings

    private var detail: String {
        problem ?? (offline ? "Offline" : "\(output.role.rawValue), \(output.distance.formatted(.number.precision(.fractionLength(1)))) m away")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 6) {
                Button { open.toggle() } label: { title }
                    .buttonStyle(.plain)
                    .help(name)
                    .accessibilityLabel(name)
                    .accessibilityValue(detail)
                    .accessibilityHint(open ? "Hides its settings" : "Shows its settings")
                if let pair {
                    Button(action: pair) { Text("Pair…").frame(maxWidth: .infinity) }
                        .padding(.leading, 38)
                        .accessibilityLabel("Pair with \(name)")
                } else if !offline, problem == nil {
                    HStack(spacing: 8) {
                        Slider(value: $volume, in: 0...1) { Text("\(name) volume") }.labelsHidden().controlSize(.small)
                        Text(volume, format: .percent.precision(.fractionLength(0)))
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    .padding(.leading, 38)
                }
            }
            if open {
                Divider()
                settings.labeledContentStyle(SpreadRow())
            }
        }
        .padding(10)
        .background(open ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 12))
    }

    private var title: some View {
        HStack(spacing: 10) {
            Image(systemName: "laptopcomputer").symbolRenderingMode(.monochrome).font(.title3).frame(width: 28)
                .foregroundStyle(offline ? .secondary : .primary)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).fontWeight(.semibold).foregroundStyle(.secondary)
                .rotationEffect(.degrees(open ? 90 : 0))
        }
        .contentShape(Rectangle())
    }
}

private struct ThisMacSettings: View {
    @ObservedObject var engine: SourceEngine

    var body: some View {
        Picker("Position", selection: position) {
            ForEach([Role.left, .centre, .right], id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fillsWidth()
        HStack(spacing: 8) {
            Text("Delay")
            Slider(value: $engine.room.delayMs, in: 30...300) { Text("Delay") }.labelsHidden().controlSize(.small)
            Text("\(Int(engine.room.delayMs)) ms").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
        Text("Lower keeps the sound closer to the picture. Raise it if you hear gaps.").hint()
        FullMixSwitch(isOn: $engine.room.source.fullMix)
        Button { engine.identify(nil) } label: { Text("Test sound").frame(maxWidth: .infinity) }
            .disabled(!engine.running || engine.measuring != nil || engine.bassTesting != nil)
            .help(engine.running ? "Plays three chirps from this Mac" : "Click Start first")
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

private struct SpeakerSettings: View {
    @ObservedObject var engine: SourceEngine
    @Binding var speaker: SourceEngine.Placed
    let remove: () -> Void
    @State private var showDetails = false

    private var connected: Bool { engine.isConnected(speaker.name) }
    private var canTest: Bool { connected && engine.measuring == nil && engine.bassTesting == nil }

    var body: some View {
        if engine.isOffline(speaker.name) {
            Text("Open MacSurround on that Mac and choose “Use as speaker”. It reconnects by itself.").hint()
        } else if let obstacle = engine.obstacle(speaker.name) {
            switch obstacle {
            case .needsPairing: Text("Click Pair, then enter the PIN shown on that Mac. It keeps its place and settings.").hint()
            case .needsUpdate: Text("That Mac has an older MacSurround, which cannot connect to this one.").hint()
            case .thisMacNeedsUpdate: Text("That Mac has a newer MacSurround, which cannot connect to this one.").hint()
            }
        } else {
            LabeledContent("Status", value: engine.state(of: speaker.name))
            FullMixSwitch(isOn: $speaker.fullMix)
            HStack(spacing: 8) {
                Button { engine.identify(speaker.name) } label: { Text("Test sound").frame(maxWidth: .infinity) }
                    .help(engine.running ? "Plays three chirps from \(speaker.name)" : "Click Start first")
                Button { engine.measure(speaker.name) } label: { Text("Measure sync").frame(maxWidth: .infinity) }
                    .help(engine.running ? "Listens for 12 seconds to compare the two Macs" : "Click Start first")
            }
            .disabled(!canTest)
            measurement
        }
        if speaker.trimMs != 0 {
            LabeledContent("Correction") {
                Text("\(speaker.trimMs, specifier: "%.2f") ms").monospacedDigit()
                Button("Clear") { speaker.trimMs = 0 }.controlSize(.small).accessibilityLabel("Clear correction")
            }
        }
        if connected, let stats = engine.status[speaker.name]?.stats {
            DisclosureGroup("Connection details", isExpanded: $showDetails) { StatsRows(stats: stats) }
        }
        Button("Remove from room", role: .destructive, action: remove)
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
    }

    @ViewBuilder private var measurement: some View {
        if engine.measuring == speaker.name {
            HStack {
                ProgressView().controlSize(.small)
                Text("Listening for 12 seconds…").foregroundStyle(.secondary)
            }
        } else if let r = engine.results[speaker.name] {
            if r.isSteady {
                LabeledContent("Result") {
                    Text("\(abs(r.offsetMs), specifier: "%.2f") ms \(r.offsetMs >= 0 ? "late" : "early")").monospacedDigit()
                    Button("Correct") { engine.applyCorrection(speaker.name) }.controlSize(.small)
                }
            } else {
                Text("The result is not reliable: the chirps disagree by \(r.spreadMs, specifier: "%.1f") ms. This Mac moved \(r.sourceSpreadMs, specifier: "%.1f") ms and the speaker \(r.speakerSpreadMs, specifier: "%.1f") ms.").hint()
            }
        } else {
            Text("To measure, put the two Macs side by side.").hint()
        }
    }
}

/// A label on the left and its value or control on the right.
struct SpreadRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 8)
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

private struct FullMixSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        LabeledContent("Play the full mix") {
            Toggle("Play the full mix", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        .help("Plays the whole soundtrack instead of the part for this position")
    }
}

extension Text {
    func hint() -> some View {
        font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

extension SourceEngine {
    /// Looks the Mac up by name each time, so it stays safe after the Mac is removed.
    func binding(for speaker: Placed) -> Binding<Placed> {
        Binding(get: { self.room.speakers.first { $0.name == speaker.name } ?? speaker }, set: { new in
            if let i = self.room.speakers.firstIndex(where: { $0.name == speaker.name }) { self.room.speakers[i] = new }
        })
    }
}
