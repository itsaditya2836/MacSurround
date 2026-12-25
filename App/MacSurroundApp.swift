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
    private let pinWindow: PINWindow

    init() { pinWindow = PINWindow(speaker) }

    func forget(_ id: DeviceID) {
        source.forget(id)
        speaker.forget(id)
    }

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
    /// The Mac whose settings are open. An empty name is this Mac, nil is none.
    @State private var selected: String? = ""

    var body: some View {
        Group {
            switch model.mode {
            case .source: SourceView(engine: model.source, selected: $selected)
            case .speaker: SpeakerView(engine: model.speaker)
            }
        }
        // Always there and always this wide. The system centres the mode switch over the rest of the window, so it lines
        // up with the room below it and stays in the same place in both modes.
        .inspector(isPresented: .constant(true)) {
            Group {
                switch model.mode {
                case .source: RoomPanel(engine: model.source, selected: $selected, forget: model.forget)
                case .speaker: SpeakerPanel(engine: model.speaker, forget: model.forget)
                }
            }
            .inspectorColumnWidth(300)
        }
        // Narrower than this, the switch would run into the window's name and leave the centre.
        .frame(minWidth: 1080, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        // The room and the panel run up behind the title bar.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .principal) { ModePicker(model: model, source: model.source) }
        }
        .modifier(PairingSheet(engine: model.source))
        .onAppear { model.source.browse() }
    }
}

private struct PairingSheet: ViewModifier {
    @ObservedObject var engine: SourceEngine

    func body(content: Content) -> some View {
        content.sheet(item: $engine.pairingSession) { session in
            PINSheet(session: session) {
                session.cancel()
                engine.pairingSession = nil
            }
            .interactiveDismissDisabled()
        }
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
