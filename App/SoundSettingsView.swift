import SwiftUI

/// The "Sound" section: changes to the movie's sound itself, for all speakers together.
struct SoundSettingsView: View {
    @ObservedObject var engine: SourceEngine

    private var alone: Bool { engine.room.speakers.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                VoicesPicker(voices: $engine.room.voices)
                Text("Lifts speech over music and effects.").hint()
            }
            VStack(alignment: .leading, spacing: 4) {
                NightSwitch(isOn: $engine.room.nightMode)
                Text("Softens loud scenes and lifts quiet ones.").hint()
            }
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Deep sound from") {
                    Picker("Deep sound from", selection: $engine.room.deepFrom) {
                        Text("Every \(engine.noun)").tag(String?.none)
                        Text("This Mac").tag(Optional(""))
                        ForEach(engine.room.speakers) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 150, alignment: .trailing)
                    .disabled(alone)
                }
                Text(deepHint).hint()
            }
            Button { engine.playBassTest() } label: { Text(testTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity) }
                .disabled(!engine.running || engine.measuring != nil || engine.bassTesting != nil)
                .help(engine.running ? "Plays a low sweep from each \(engine.noun) in turn, instead of the movie" : "Click Start first")
        }
        .labeledContentStyle(SpreadRow())
    }

    private var testTitle: String {
        guard let name = engine.bassTesting else { return "Play bass test" }
        return "Playing on \(engine.name(name))…"
    }

    private var deepHint: String {
        if alone { return "Add another speaker to choose which one plays the bass." }
        if let name = engine.room.deepFrom, !name.isEmpty {
            if engine.isOffline(name) { return "\(engine.name(name)) is offline. Deep sound is coming from every \(engine.noun) for now." }
            if engine.running, engine.deepSoundFrom == nil { return "Connecting to \(engine.name(name)). Deep sound is coming from every \(engine.noun) for now." }
        }
        return "Play the bass test, then choose the \(engine.noun) that sounds best."
    }
}

struct VoicesPicker: View {
    @Binding var voices: SoundSettings.Voices

    var body: some View {
        LabeledContent("Clearer voices") {
            Picker("Clearer voices", selection: $voices) {
                Text("Off").tag(SoundSettings.Voices.off)
                Text("Low").tag(SoundSettings.Voices.low)
                Text("High").tag(SoundSettings.Voices.high)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 144)
        }
    }
}

struct NightSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        LabeledContent("Night mode") {
            Toggle("Night mode", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }
}
