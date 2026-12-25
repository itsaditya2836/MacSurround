import SwiftUI

/// The room from above, with the screen at the top. It fills the window behind the controls, but keeps every Mac in
/// the part they leave free. Drag a Mac to where it really is, or off the map to disconnect it.
struct RoomMap: View {
    /// The part of the room that always fits, in metres.
    private static let width = 5.6
    private static let height = 4.6

    @ObservedObject var engine: SourceEngine
    /// An empty name is this Mac.
    @Binding var selected: String?
    @State private var leaving: String?
    @FocusState private var focus: Item?
    /// What was clicked last. It gets no focus ring, which is only useful with the keyboard.
    @State private var clicked: Item?
    @State private var hadFocus = false

    private enum Item: Hashable {
        case seat
        case mac(String)
    }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let free = CGRect(origin: CGPoint(x: insets.leading, y: insets.top), size: geometry.size)
            let window = CGSize(width: free.maxX + insets.trailing, height: free.maxY + insets.bottom)
            room(Layout(free: free, window: window)).ignoresSafeArea()
        }
    }

    /// Converts between metres and the window.
    private struct Layout {
        let free: CGRect
        let window: CGSize
        var scale: CGFloat { max(1, min(free.width / RoomMap.width, free.height / RoomMap.height)) }
        private var left: CGFloat { free.midX - RoomMap.width * scale / 2 }

        func point(_ p: Place) -> CGPoint { inside(CGPoint(x: left + p.x * scale, y: free.minY + p.y * scale)) }

        func place(_ p: CGPoint) -> Place {
            let q = inside(p)
            return Place((q.x - left) / scale, (q.y - free.minY) / scale)
        }

        /// Where something dragged to `p` goes. Close to the middle, in line with the screen, it settles exactly there.
        func dropped(_ p: CGPoint) -> Place {
            place(CGPoint(x: abs(p.x - free.midX) <= 8 ? free.midX : p.x, y: p.y))
        }

        /// Leaves room for a Mac's name at the edges, and for the screen at the top.
        private func inside(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, free.minX + 80), free.maxX - 80), y: min(max(p.y, free.minY + 82), free.maxY - 42))
        }

        /// Past the window's edge, or under the panel.
        func isOutside(_ p: CGPoint) -> Bool {
            !CGRect(x: 0, y: 0, width: free.maxX, height: window.height).insetBy(dx: -15, dy: -15).contains(p)
        }
    }

    private func room(_ layout: Layout) -> some View {
        let outputs = engine.outputs
        let seat = layout.point(engine.room.seat)
        return ZStack {
            floor(layout, seat: seat)
            if let (place, output) = chosen(outputs) { distance(from: seat, to: layout.point(place), output) }
            seatIcon
                .focusable()
                .focused($focus, equals: .seat)
                .focusEffectDisabled(clicked == .seat)
                .onKeyPress(keys: arrows) { nudge(.seat, $0.key, layout) }
                .position(seat)
                .gesture(move(layout, .seat) { engine.room.seat = $0 })
            ForEach(Array(zip(engine.room.speakers, outputs.dropFirst())), id: \.0.id) { speaker, output in
                token(speaker.id, name: speaker.name, symbol: speaker.symbol, output, layout)
                    .onDeleteCommand { remove(speaker.id) }
                    .opacity(leaving == speaker.id ? 0.35 : 1)
                    .position(layout.point(speaker.place))
                    .gesture(drag(speaker.id, layout))
                    .onTapGesture { choose(speaker.id) }
                    .accessibilityAction(named: "Remove from room") { remove(speaker.id) }
                    .contextMenu { Button("Remove from Room") { remove(speaker.id) } }
            }
            token("", name: "This Mac", symbol: "laptopcomputer", outputs[0], layout)
                .position(layout.point(engine.room.source.place))
                .gesture(move(layout, .mac("")) {
                    selected = ""
                    engine.room.source.place = $0
                })
                .onTapGesture { choose("") }
        }
        .frame(width: layout.window.width, height: layout.window.height)
        .coordinateSpace(name: "room")
        // Lets the first click work while another app, such as the movie, is in front.
        .allowsWindowActivationEvents(true)
        .onChange(of: focus) { _, item in
            // The window focuses something by itself when it opens.
            if !hadFocus { clicked = item } else if item != clicked { clicked = nil }
            hadFocus = true
        }
        .dropDestination(for: String.self) { names, location in
            // Text dragged in from elsewhere is ignored: only what is listed under "Nearby" can be added.
            guard let name = names.first, engine.nearby.contains(name) || engine.nearbyOutputs.contains(where: { $0.id == name }), !layout.isOutside(location) else { return false }
            engine.add(name, at: layout.dropped(location)) { selected = name }
            return true
        }
    }

    private func token(_ id: String, name: String, symbol: String, _ output: Room.Output, _ layout: Layout) -> some View {
        let offline = !id.isEmpty && engine.isOffline(id)
        let problem = id.isEmpty ? nil : engine.obstacle(id).map { $0 == .needsPairing ? "Needs pairing" : "Needs an update" }
        return MacToken(name: name, symbol: symbol, detail: problem ?? (offline ? "Offline" : output.role.rawValue), offline: offline || problem != nil, selected: selected == id)
            .accessibilityAction { choose(id) }
            .focusable()
            .focused($focus, equals: .mac(id))
            .focusEffectDisabled(clicked == .mac(id))
            .onKeyPress(keys: arrows) { nudge(.mac(id), $0.key, layout) }
            .onKeyPress(keys: [.space, .return], phases: .down) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                selected = id
                return .handled
            }
    }

    private func choose(_ id: String) {
        point(at: .mac(id))
        selected = id
    }

    private func point(at item: Item) {
        clicked = item
        hadFocus = true
        if focus != item { focus = item }
    }

    private func remove(_ name: String) {
        if selected == name { selected = "" }
        engine.remove(name)
    }

    // MARK: Scenery

    private func floor(_ layout: Layout, seat: CGPoint) -> some View {
        ZStack {
            Rectangle().fill(.background)
            // One ring for every metre from the seat.
            Path { path in
                let reach = hypot(layout.window.width, layout.window.height)
                for radius in stride(from: layout.scale, to: reach, by: layout.scale) {
                    path.addEllipse(in: CGRect(x: seat.x - radius, y: seat.y - radius, width: radius * 2, height: radius * 2))
                }
            }
            .stroke(.separator.opacity(0.7), lineWidth: 1)
            VStack(spacing: 4) {
                Capsule().fill(.secondary).frame(width: layout.free.width * 0.38, height: 6)
                Text("Screen").font(.callout).foregroundStyle(.secondary)
            }
            .position(x: layout.free.midX, y: layout.free.minY + 24)
        }
        .accessibilityHidden(true)
    }

    private func chosen(_ outputs: [Room.Output]) -> (Place, Room.Output)? {
        if selected == "" { return (engine.room.source.place, outputs[0]) }
        guard let i = engine.room.speakers.firstIndex(where: { $0.id == selected }) else { return nil }
        return (engine.room.speakers[i].place, outputs[i + 1])
    }

    private func distance(from seat: CGPoint, to mac: CGPoint, _ output: Room.Output) -> some View {
        ZStack {
            Path { path in
                path.move(to: seat)
                path.addLine(to: mac)
            }
            .stroke(.tint, lineWidth: 1.5)
            Text("\(output.distance, specifier: "%.1f") m")
                .font(.callout).fontWeight(.semibold).monospacedDigit().foregroundStyle(.tint)
                .padding(.horizontal, 6)
                .background(.background, in: Capsule())
                .position(x: (seat.x + mac.x) / 2, y: (seat.y + mac.y) / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var seatIcon: some View {
        VStack(spacing: 2) {
            Image(systemName: "person.fill").font(.system(size: 28)).frame(height: 32)
            Text("You").fontWeight(.medium)
        }
        .padding(6)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 10))
        .help("Drag to where you sit")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your seat")
        .accessibilityHint("Use the arrow keys to move it")
    }

    // MARK: Moving

    private let arrows: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow]

    private func nudge(_ item: Item, _ key: KeyEquivalent, _ layout: Layout) -> KeyPress.Result {
        clicked = nil
        let step = 0.1 * layout.scale
        func moved(_ place: Place) -> Place {
            var p = layout.point(place)
            switch key {
            case .leftArrow: p.x -= step
            case .rightArrow: p.x += step
            case .upArrow: p.y -= step
            default: p.y += step
            }
            return layout.place(p)
        }
        switch item {
        case .seat: engine.room.seat = moved(engine.room.seat)
        case .mac(""): engine.room.source.place = moved(engine.room.source.place)
        case .mac(let name):
            if let i = engine.room.speakers.firstIndex(where: { $0.id == name }) {
                engine.room.speakers[i].place = moved(engine.room.speakers[i].place)
            }
        }
        return .handled
    }

    private func move(_ layout: Layout, _ item: Item, _ update: @escaping (Place) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("room")).onChanged {
            point(at: item)
            update(layout.dropped($0.location))
        }
    }

    private func drag(_ name: String, _ layout: Layout) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("room"))
            .onChanged { value in
                choose(name)
                leaving = layout.isOutside(value.location) ? name : nil
                if let i = engine.room.speakers.firstIndex(where: { $0.id == name }) {
                    engine.room.speakers[i].place = layout.dropped(value.location)
                }
            }
            .onEnded { value in
                leaving = nil
                if layout.isOutside(value.location) { remove(name) }
            }
    }
}

private struct MacToken: View {
    let name: String
    let symbol: String
    /// Its position, or "Offline".
    let detail: String
    let offline: Bool
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(offline ? AnyShapeStyle(.secondary) : selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .frame(height: 36)
            Text(name)
                .fontWeight(.medium)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : offline ? .secondary : .primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
                .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: Capsule())
            Text(detail).font(.callout).foregroundStyle(.secondary).contentTransition(.identity)
        }
        .padding(4)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 156)
        // Moves the token as one piece, so a changing label does not drift away from it.
        .geometryGroup()
        .contentShape(Rectangle())
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 10))
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(detail)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
