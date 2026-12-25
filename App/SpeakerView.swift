import SwiftUI

/// A Mac that plays sound sent by another one.
struct SpeakerView: View {
    @ObservedObject var engine: SpeakerEngine
    @State private var showDetails = false

    var body: some View {
        // Scrolls only if the details do not fit.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content.frame(maxWidth: .infinity) }.scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        VStack(spacing: 14) {
            Image(systemName: "laptopcomputer")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 110, weight: .ultraLight))
                .foregroundStyle(engine.running ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(engine.statusTitle).font(.largeTitle).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Text(engine.name).font(.title3).foregroundStyle(.secondary)
            }
            Text(engine.statusDetail)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
            if let message = engine.message { Notice(text: message).frame(maxWidth: 420) }
            SpeakerButton(engine: engine).padding(.top, 10)
            if let stats = engine.stats {
                DisclosureGroup("Connection details", isExpanded: $showDetails) { StatsRows(stats: stats) }
                    .frame(width: 280)
                    .padding(.top, 10)
            }
        }
        .padding(24)
    }
}

struct SpeakerButton: View {
    @ObservedObject var engine: SpeakerEngine

    var body: some View {
        Button(engine.running ? "Turn off" : "Turn on") { engine.running ? engine.stop() : engine.start() }
            .mainButton(prominent: !engine.running)
            .keyboardShortcut(.return, modifiers: .command)
            .fixedSize()
    }
}

extension SpeakerEngine {
    var statusTitle: String { running ? (playing ? "Playing" : "Ready to play") : "Speaker is off" }

    var statusDetail: String {
        if !running { return "Turn it on to let another Mac play sound here." }
        if playing { return "Sound is coming from another Mac." }
        return "On the Mac playing your movie, add this Mac to the room. Any Mac on your network can play sound here while this is on."
    }
}

struct StatsRows: View {
    let stats: SpeakerStats

    var body: some View {
        VStack(spacing: 4) {
            row("Network round trip", String(format: "%.1f ms", stats.roundTripMs))
            row("Sound waiting to play", String(format: "%.0f ms", stats.bufferedMs))
            row("Timing error", String(format: "%.2f ms", stats.errorMs))
            row("Dropouts", "\(stats.missingBlocks)")
        }
        .labeledContentStyle(SpreadRow())
        .font(.callout)
        .padding(.top, 4)
    }

    private func row(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).monospacedDigit() }
    }
}
