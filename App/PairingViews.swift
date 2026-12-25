import Combine
import SwiftUI

/// The wait after too many wrong PINs, counting down. The same on both Macs.
private struct PINCountdown: View {
    let until: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { time in
            let left = Int(max(1, until.timeIntervalSince(time.date).rounded(.up)))
            Text("Try again in \(left < 60 ? "\(left) s" : String(format: "%d:%02d", left / 60, left % 60))")
                .monospacedDigit()
        }
    }
}

/// On the playing Mac: asks for the PIN that the speaker shows.
struct PINSheet: View {
    @ObservedObject var session: PairingSession
    let cancel: () -> Void
    @State private var pin = ""
    @FocusState private var typing: Bool

    private var canType: Bool { session.phase == .typing }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("Enter PIN").font(.headline)
                Text("Shown on \(session.name)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            TextField("PIN", text: $pin, prompt: Text(verbatim: ""))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .font(.title).monospacedDigit()
                .multilineTextAlignment(.center)
                .frame(width: 120)
                .focused($typing)
                .disabled(!canType)
                .onSubmit(pair)
                .onChange(of: pin) { _, text in
                    // Also cleans up a pasted "12 34".
                    let digits = String(text.compactMap(\.wholeNumberValue).map { String($0) }.joined().prefix(4))
                    if digits != text { pin = digits }
                }
                .accessibilityLabel("PIN, four digits")
            // Always takes up its line, so the sheet never changes size.
            ZStack {
                Text(verbatim: " ").accessibilityHidden(true)
                status
            }
            .font(.callout)
            .lineLimit(1)
            HStack {
                Button(role: .cancel, action: cancel) { Text("Cancel").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
                if session.phase == .failed {
                    Button { session.retry() } label: { Text("Try Again").frame(maxWidth: .infinity) }.keyboardShortcut(.defaultAction)
                } else {
                    Button(action: pair) { Text("Pair").frame(maxWidth: .infinity) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canType || pin.count != 4)
                }
            }
            .controlSize(.large)
        }
        .frame(width: 240)
        .padding(20)
        .onChange(of: session.phase, initial: true) { _, phase in
            if phase != .typing, phase != .checking { pin = "" }
            // Once the field is enabled again.
            if phase == .typing { DispatchQueue.main.async { typing = true } }
        }
        .onChange(of: session.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private func pair() { session.enter(pin) }

    @ViewBuilder private var status: some View {
        switch session.phase {
        case .waiting(let until): PINCountdown(until: until)
        case .checking: Text("Pairing…").foregroundStyle(.secondary)
        case .asking where session.problem == nil: Text("Connecting…").foregroundStyle(.secondary)
        default:
            // Gone as soon as the next try begins.
            Text(pin.isEmpty ? session.problem ?? "" : "")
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
                Text(visitor.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text("wants to connect").foregroundStyle(.secondary)
            }
            Group {
                switch visitor.status {
                case .pin(let pin):
                    let digits = visitor.digits(pin)
                    Text(digits)
                        .font(.system(size: 48, weight: .medium)).monospacedDigit().kerning(8)
                        // The space after the last digit would push it off centre.
                        .padding(.leading, 8)
                        .accessibilityLabel("PIN: " + digits.map { String($0) }.joined(separator: " "))
                case .waiting(let until):
                    PINCountdown(until: until)
                }
            }
            .frame(height: 58)
            Button("Don’t Allow", action: refuse).controlSize(.large)
        }
        .frame(width: 240)
        .padding(20)
    }
}

private extension SpeakerEngine.Visitor {
    func digits(_ pin: Int) -> String { String(format: "%04d", pin) }

    var announcement: String {
        guard case .pin(let pin) = status else { return "Too many wrong tries. Wait for a new PIN." }
        return "\(name) wants to connect. The PIN is \(digits(pin).map { String($0) }.joined(separator: " "))."
    }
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
            content.safeAreaRegions = []
            content.sizingOptions = .preferredContentSize
            if let panel = self.panel {
                panel.contentViewController = content
            } else {
                let panel = NSPanel(contentViewController: content)
                panel.styleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
                panel.title = "MacSurround"
                panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent = true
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
            AccessibilityNotification.Announcement(visitor.announcement).post()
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
