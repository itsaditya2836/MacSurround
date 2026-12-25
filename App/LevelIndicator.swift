import SwiftUI

/// The standard macOS level indicator, showing how loud the captured sound is.
struct LevelIndicator: NSViewRepresentable {
    let level: Float

    func makeNSView(context: Context) -> NSLevelIndicator {
        let view = NSLevelIndicator()
        view.levelIndicatorStyle = .continuousCapacity
        view.minValue = 0
        view.maxValue = 1
        view.controlSize = .small
        view.setAccessibilityLabel("Captured sound")
        return view
    }

    func updateNSView(_ view: NSLevelIndicator, context: Context) {
        view.doubleValue = Double(min(level * 1.4, 1))
    }
}
