import Combine
import SwiftUI

/// On the playing Mac: asks for the PIN that the speaker shows.
struct PINSheet: View {
    @ObservedObject var session: PairingSession
    let cancel: () -> Void
    @State private var pin = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text("You only need to do this once for each Mac.").hint()
            }
            TextField("PIN", text: $pin, prompt: Text("PIN"))
                .textFieldStyle(.roundedBorder)
                .font(.title.monospacedDigit())
                .multilineTextAlignment(.center)
                .frame(width: 120)
                .frame(maxWidth: .infinity)
                .focused($typing)
                .disabled(session.phase != .typing)
                .onSubmit(pair)
                .onChange(of: pin) { _, text in
                    // Also cleans up a pasted "12 34".
                    let digits = String(text.compactMap(\.wholeNumberValue).map { String($0) }.joined().prefix(4))
                    if digits != text { pin = digits }
                }
            status
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                if session.phase == .failed {
                    Button("Try Again") { session.retry() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Pair", action: pair).keyboardShortcut(.defaultAction).disabled(session.phase != .typing || pin.count != 4)
                }
            }
        }
        .padding(20)
        .frame(width: 340)
        .onChange(of: session.phase) { _, phase in
            if phase == .asking { pin = "" }
            if phase == .typing { typing = true }
        }
        .onChange(of: session.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private var title: String { "Enter the PIN shown on \(session.name)" }

    private func pair() { session.enter(pin) }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let problem = session.problem { Text(problem).font(.callout).fixedSize(horizontal: false, vertical: true) }
            switch session.phase {
            case .asking where session.problem == nil: progress("Asking \(session.name) for a PIN…")
            case .checking: progress("Checking…")
            case .waiting(let until):
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let left = Int(max(0, until.timeIntervalSince(time.date)).rounded(.up))
                    Text("Wait \(Duration.seconds(left).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))).")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            default: EmptyView()
            }
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// On the speaker: who is asking, and the PIN to type there.
struct PINView: View {
    let visitor: SpeakerEngine.Visitor
    let refuse: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("“\(visitor.name)” wants to play sound on this Mac")
                    .font(.headline).multilineTextAlignment(.center).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text("To allow it, enter this PIN there.").foregroundStyle(.secondary)
            }
            Text(digits)
                .font(.system(size: 56, weight: .semibold, design: .rounded)).monospacedDigit().kerning(10)
                // The space after the last digit would push the number off centre.
                .padding(.leading, 10)
                .accessibilityLabel("PIN: " + digits.map { String($0) }.joined(separator: " "))
            Button("Don’t Allow", action: refuse).controlSize(.large)
        }
        .padding(24)
        .frame(width: 400)
    }

    private var digits: String { String(format: "%04d", visitor.pin) }
}

/// Shows `PINView` in front of everything, even while the main window is closed. It does not take the keyboard away
/// from what is being used, so nobody dismisses it by typing.
final class PINWindow {
    private var panel: NSPanel?
    private var watch: AnyCancellable?

    init(_ engine: SpeakerEngine) {
        watch = engine.$visitor.removeDuplicates().sink { [weak self, weak engine] visitor in
            guard let self else { return }
            guard let visitor, let engine else {
                self.panel?.close()
                self.panel = nil
                return
            }
            let content = NSHostingController(rootView: PINView(visitor: visitor) { engine.refuseVisitor() })
            content.sizingOptions = .preferredContentSize
            if let panel = self.panel {
                panel.contentViewController = content
            } else {
                let panel = NSPanel(contentViewController: content)
                panel.styleMask = [.titled, .nonactivatingPanel]
                panel.title = "MacSurround"
                panel.level = .floating
                panel.hidesOnDeactivate = false
                panel.becomesKeyOnlyIfNeeded = true
                panel.isReleasedWhenClosed = false
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                panel.setContentSize(content.view.fittingSize)
                panel.center()
                self.panel = panel
            }
            self.panel?.orderFrontRegardless()
            AccessibilityNotification.Announcement("\(visitor.name) wants to play sound on this Mac. The PIN is \(String(format: "%04d", visitor.pin).map { String($0) }.joined(separator: " ")).").post()
        }
    }
}

/// The section of the right panel with every Mac that needs no PIN any more.
struct PairedMacs: View {
    @ObservedObject var pairings: Pairings
    let forget: (DeviceID) -> Void

    var body: some View {
        if !pairings.macs.isEmpty || pairings.problem != nil {
            VStack(alignment: .leading, spacing: 4) {
                PanelHeader("Paired Macs").padding(.top, 20)
                ForEach(pairings.macs) { mac in
                    HStack(spacing: 8) {
                        Text(mac.name).lineLimit(1).truncationMode(.middle).help(mac.name)
                        Spacer(minLength: 4)
                        Button("Forget") { forget(mac.id) }
                            .controlSize(.small)
                            .help("Ends its connection. It needs a PIN to connect again.")
                            .accessibilityLabel("Forget \(mac.name)")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
                }
                if let problem = pairings.problem { Text(problem).hint().padding(.horizontal, 10) }
            }
        }
    }
}
