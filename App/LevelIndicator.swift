import SwiftUI

/// The standard macOS level indicator, showing how loud the captured sound is.
struct LevelIndicator: View {
    @ObservedObject var meter: Meter

    var body: some View { Indicator(level: meter.level) }

    private struct Indicator: NSViewRepresentable {
        let level: Float

        func makeNSView(context: Context) -> NSLevelIndicator {
            let view = NSLevelIndicator()
            view.levelIndicatorStyle = .discreteCapacity
            view.minValue = 0
            view.maxValue = 12
            view.fillColor = .controlAccentColor
            view.controlSize = .small
            view.setAccessibilityLabel("Captured sound")
            return view
        }

        func updateNSView(_ view: NSLevelIndicator, context: Context) {
            view.doubleValue = Double(min(level * 1.4, 1)) * 12
        }
    }
}
