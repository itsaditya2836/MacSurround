import SwiftUI

/// A Mac that plays sound sent by another one.
struct SpeakerView: View {
    @ObservedObject var engine: SpeakerEngine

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
                .frame(maxWidth: 330)
            if let message = engine.message { Notice(text: message).frame(maxWidth: 420) }
            SpeakerButton(engine: engine).padding(.top, 10)
        }
        .padding(24)
    }
}

/// The right panel of a speaker Mac: how to play sound on it, and how well that is going.
struct SpeakerPanel: View {
    @ObservedObject var engine: SpeakerEngine
    let forget: (DeviceID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader("Play sound here").padding(.top, 19).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 8) {
                        PanelStep(number: 1, text: "Open MacSurround on the Mac with the movie.")
                        PanelStep(number: 2, text: "Choose “Play from this Mac” there.")
                        PanelStep(number: 3, text: "Add this Mac to the room there.")
                        PanelStep(number: 4, text: "The first time, enter the PIN that appears here.")
                    }
                    .padding(.horizontal, 10)
                    PanelHeader("Connection").padding(.top, 20)
                    Group {
                        if let stats = engine.stats {
                            StatsRows(stats: stats)
                        } else {
                            Text("No Mac is playing here.").foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    PanelHeader("Sound output").padding(.top, 20)
                    VStack(alignment: .leading, spacing: 8) {
                        OutputPicker(outputs: engine.outputs)
                        AlsoPicker(engine: engine, outputs: engine.outputs)
                    }
                    .labeledContentStyle(SpreadRow())
                    .padding(.horizontal, 10)
                    PairedMacs(pairings: engine.pairings, forget: forget)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
            .clipped()
        }
        .padding(.horizontal, 10)
        .ignoresSafeArea(.container, edges: .top)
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
        return "Your paired Macs can play sound here."
    }
}

struct StatsRows: View {
    let stats: SpeakerStats
    var isLocal = false

    var body: some View {
        VStack(spacing: 4) {
            if !isLocal { row("Network round trip", String(format: "%.1f ms", stats.roundTripMs)) }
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
