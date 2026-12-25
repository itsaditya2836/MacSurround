// Only for scripts/screenshots.sh, which adds this file to a temporary copy of the project. The app never contains it.
// Shows the app's real views with example Macs, in windows far off the screen, and writes them as PNG files.
import AppKit
import SwiftUI

/// Used in place of this Mac's own outputs, so their names stay out of the pictures.
let exampleOutputs: [Outputs.Device] = [
    .init(object: 0, uid: "mac", name: "MacBook Air Speakers", kind: .mac, isBuiltIn: true, rate: 48_000, latencyNs: 13_000_000, leadNs: 11_000_000),
    .init(object: 0, uid: "bluetooth", name: "Bluetooth speaker", kind: .speaker, isBuiltIn: false, rate: 48_000, latencyNs: 150_000_000, leadNs: 11_000_000),
]

/// Drawn as if it were in front. Otherwise the controls would be grey.
private final class FrontWindow: NSWindow {
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    @objc(_hasActiveAppearance) var activeAppearance: Bool { true }
    @objc(_hasKeyAppearance) var keyAppearance: Bool { true }
    @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    @objc(hasMainAppearance) var hasMainAppearance: Bool { true }
}

/// Screenshots <main|pin|menu> <light|dark> <file.png>
@main
enum Screenshots {
    static func main() {
        let arguments = CommandLine.arguments
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: arguments[2] == "dark" ? .darkAqua : .aqua)
        let model = AppModel()
        fill(model.source)
        let window: () -> NSWindow
        switch arguments[1] {
        case "main":
            let w = open(ContentView(model: model), [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            w.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as! String
            w.titlebarAppearsTransparent = true
            w.setFrame(NSRect(x: -20_000, y: 0, width: 1120, height: 720), display: true)
            window = { w }
        case "menu":
            let view = MenuBarView(model: model, source: model.source, speaker: model.speaker)
                .background(.background).clipShape(RoundedRectangle(cornerRadius: 12))
            let w = open(view, [.borderless])
            w.isOpaque = false
            w.hasShadow = true
            w.backgroundColor = .clear
            w.setContentSize(w.contentViewController!.view.fittingSize)
            window = { w }
        default:
            // The app opens this window by itself when another Mac asks to connect.
            DispatchQueue.main.async { model.speaker.visitor = .init(name: "MacBook Air", status: .pin(4827)) }
            window = { app.windows.first { $0 is NSPanel && $0.isVisible }! }
        }
        var tries = 0
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            tries += 1
            if save(window(), to: arguments[3]) { exit(0) }
            if tries == 10 { exit(1) }
        }
        app.run()
    }

    private static func open(_ view: some View, _ style: NSWindow.StyleMask) -> NSWindow {
        let host = NSHostingController(rootView: view)
        host.sceneBridgingOptions = [.all]
        let window = FrontWindow(contentViewController: host)
        window.styleMask = style
        window.setFrameOrigin(NSPoint(x: -20_000, y: 0))
        window.orderFrontRegardless()
        return window
    }

    private static func fill(_ engine: SourceEngine) {
        func mac(_ name: String, _ x: Double, _ y: Double, _ volume: Double) -> SourceEngine.Placed {
            .init(name: name, place: Place(x, y), volume: volume)
        }
        var room = SourceEngine.Saved()
        room.source.name = "MacBook Air"
        room.source.place = Place(2.8, 0.9)
        room.seat = Place(2.8, 2.7)
        room.speakers = [
            mac("iMac", 0.9, 1.3, 0.8), mac("Mac mini", 4.7, 1.3, 0.8), mac("Living room Mac", 1.0, 4.3, 0.6),
            .init(name: "Bluetooth speaker", place: Place(4.6, 4.3), volume: 0.6, device: "bluetooth", kind: .speaker),
        ]
        room.master = 0.8
        engine.room = room
        for speaker in room.speakers {
            engine.status[speaker.id] = .init(
                stats: SpeakerStats(roundTripMs: 3, errorMs: 0.1, bufferedMs: 90, missingBlocks: 0, lateBlocks: 0), lastHeard: .distantFuture)
        }
        engine.running = true
        engine.meter.level = 0.5
    }

    /// False if the window was still moving into place, which cuts it off at one side.
    private static func save(_ window: NSWindow, to path: String) -> Bool {
        // Not offered to Swift any more. A program may always picture its own windows, without a permission.
        typealias Picture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let picture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Picture.self)
        // With the shadow, so a light window stands out on a white page.
        let image = picture(.null, 8, UInt32(window.windowNumber), 0)!.takeRetainedValue()
        // In sRGB, so the picture does not carry the name of this Mac's display.
        let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // The solid part of the middle row must have the same margin left and right.
        let row = canvas.data!.assumingMemoryBound(to: UInt8.self) + image.height / 2 * canvas.bytesPerRow
        let solid = (0..<image.width).filter { row[$0 * 4 + 3] > 250 }
        guard let first = solid.first, let last = solid.last, first > 0, abs(first - (image.width - 1 - last)) <= 2 else { return false }
        try! NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        print(path.split(separator: "/").last!, image.width, "x", image.height, "at", window.backingScaleFactor)
        return true
    }
}
