import SwiftUI

@main
struct MacSurroundApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("MacSurround", id: "main") {
            ContentView(model: model)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1120, height: 710)

        MenuBarExtra("MacSurround", systemImage: "laptopcomputer") {
            MenuBarView(model: model, source: model.source, speaker: model.speaker)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The sound keeps playing without the window. The menu bar brings it back, or quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// What the window and the menu bar share.
final class AppModel: ObservableObject {
    enum Mode { case source, speaker }

    let source = SourceEngine()
    let speaker = SpeakerEngine()

    @Published var mode = Mode.source {
        didSet {
            guard mode != oldValue else { return }
            // Choosing "Use as speaker" makes this Mac available at once.
            if mode == .speaker { speaker.start() } else { speaker.stop() }
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            switch model.mode {
            case .source: SourceView(engine: model.source)
            case .speaker: SpeakerView(engine: model.speaker)
            }
        }
        .frame(minWidth: 940, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        // The room and the panel run up behind the title bar.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .principal) { ModePicker(model: model, source: model.source) }
        }
        .onAppear { model.source.browse() }
    }
}

private struct ModePicker: View {
    @ObservedObject var model: AppModel
    @ObservedObject var source: SourceEngine

    var body: some View {
        Picker("What this Mac does", selection: $model.mode) {
            Text("Play from this Mac").tag(AppModel.Mode.source)
            Text("Use as speaker").tag(AppModel.Mode.speaker)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(source.running)
        .help(source.running ? "Stop playing first" : "Choose what this Mac does")
    }
}
