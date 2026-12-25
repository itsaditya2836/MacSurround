import SwiftUI

/// "Plays through": which sound output this Mac's own part comes from.
struct OutputPicker: View {
    @ObservedObject var outputs: Outputs
    /// Outputs with a place of their own in the room.
    var taken: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Plays through") {
                Picker("Plays through", selection: choice) {
                    Text("Same as macOS").tag(String?.none)
                    Divider()
                    ForEach(outputs.devices.filter { !taken.contains($0.uid) }) { Text($0.name).tag(Optional($0.uid)) }
                    if let missing { Text(missing.name).tag(Optional(missing.uid)) }
                }
                .labelsHidden()
                .frame(maxWidth: 160, alignment: .trailing)
            }
            if let hint { Text(hint).hint() }
        }
    }

    /// The choice, if it cannot be used now.
    private var missing: Outputs.Chosen? {
        outputs.chosen.flatMap { c in outputs.device(c.uid) == nil || taken.contains(c.uid) ? c : nil }
    }

    private var choice: Binding<String?> {
        Binding(get: { outputs.chosen?.uid }, set: { uid in
            if let uid, uid == outputs.chosen?.uid { return }
            outputs.chosen = uid.flatMap(outputs.device).map { .init(uid: $0.uid, name: $0.name) }
        })
    }

    private var hint: String? {
        guard let own = outputs.own(taken: taken) else { return nil }
        if let missing {
            return taken.contains(missing.uid) ? "\(missing.name) has its own place in the room, so this Mac plays through \(own.name)."
                : "\(missing.name) is not connected. Playing through \(own.name) until it is back."
        }
        if outputs.chosen == nil, let system = outputs.system, system.uid != own.uid {
            return "\(system.name) has its own place in the room, so this Mac plays through \(own.name)."
        }
        if own.isShared { return "On this Mac the headphone jack replaces the built-in speakers. Only one of the two can play." }
        return outputs.chosen == nil && outputs.devices.count > 1 ? "Now \(own.name)." : nil
    }
}

/// "Also through": a second output that plays the same part, on a Mac used as a speaker.
struct AlsoPicker: View {
    @ObservedObject var engine: SpeakerEngine
    @ObservedObject var outputs: Outputs

    var body: some View {
        let others = outputs.devices.filter { $0.uid != outputs.own()?.uid }
        if !others.isEmpty || engine.also != nil {
            LabeledContent("Also through") {
                Picker("Also through", selection: choice) {
                    Text("None").tag(String?.none)
                    Divider()
                    ForEach(others) { Text($0.name).tag(Optional($0.uid)) }
                    if let also = engine.also, !others.contains(where: { $0.uid == also.uid }) {
                        Text(also.name).tag(Optional(also.uid))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 160, alignment: .trailing)
            }
            if let also = engine.also, outputs.device(also.uid) == nil {
                Text("\(also.name) is not connected. It joins again by itself.").hint()
            }
        }
    }

    private var choice: Binding<String?> {
        Binding(get: { engine.also?.uid }, set: { uid in
            if let uid, uid == engine.also?.uid { return }
            engine.also = uid.flatMap(outputs.device).map { .init(uid: $0.uid, name: $0.name) }
        })
    }
}
