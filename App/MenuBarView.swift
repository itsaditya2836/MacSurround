import SwiftUI

/// The menu bar panel: the same controls as the window, for when it is closed or behind the movie.
struct MenuBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var source: SourceEngine
    @ObservedObject var speaker: SpeakerEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.mode {
            case .source:
                header(source.statusTitle, source.statusDetail) { StartButton(engine: source) }
                if let message = source.message { problem(message) }
                Divider()
                volume("All \(source.noun)s", $source.room.master)
                volume("This Mac", $source.room.source.volume)
                ForEach(source.room.speakers.filter { !source.isOffline($0.id) && source.obstacle($0.id) == nil }) { speaker in
                    volume(speaker.name, source.binding(for: speaker).volume)
                }
                Divider()
                VStack(spacing: 10) {
                    VoicesPicker(voices: $source.room.voices)
                    NightSwitch(isOn: $source.room.nightMode)
                }
                .labeledContentStyle(SpreadRow())
            case .speaker:
                header(speaker.statusTitle, speaker.name) { SpeakerButton(engine: speaker) }
                if let message = speaker.message { problem(message) }
            }
            Divider()
            HStack {
                Button("Open MacSurround") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear { source.browse() }
    }

    private func header(_ title: String, _ detail: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            button().controlSize(.large)
        }
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func volume(_ name: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: value, in: 0...1) { Text("\(name) volume") }.labelsHidden()
        }
    }
}
