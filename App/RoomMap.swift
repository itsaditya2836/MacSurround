import SwiftUI

/// The room from above, with the screen at the top. Drag a Mac to where it really is, or off the map to disconnect it.
struct RoomMap: View {
    static let width = 5.6
    static let height = 4.6

    @ObservedObject var engine: SourceEngine
    /// Nil selects this Mac.
    @Binding var selected: String?
    @State private var leaving: String?

    var body: some View {
        GeometryReader { geometry in
            room(size: geometry.size, scale: geometry.size.width / Self.width)
        }
        .aspectRatio(Self.width / Self.height, contentMode: .fit)
    }

    private func room(size: CGSize, scale: CGFloat) -> some View {
        let outputs = engine.outputs
        let seat = point(engine.room.seat, size, scale)
        return ZStack {
            floor(size: size, seat: seat, scale: scale)
            screen(size: size)
            seatIcon
                .position(seat)
                .gesture(move(size, scale) { engine.room.seat = $0 })
            ForEach(Array(engine.room.speakers.enumerated()), id: \.element.id) { i, p in
                MacToken(name: p.name, detail: engine.isOffline(p.name) ? "Offline" : outputs[i + 1].role.rawValue,
                         dimmed: engine.isOffline(p.name), selected: selected == p.name)
                    .opacity(leaving == p.name ? 0.35 : 1)
                    .position(point(p.place, size, scale))
                    .gesture(drag(p.name, size, scale))
                    .onTapGesture { selected = p.name }
            }
            MacToken(name: "This Mac", detail: outputs[0].role.rawValue, dimmed: false, selected: selected == nil)
                .position(point(engine.room.source.place, size, scale))
                .gesture(move(size, scale) {
                    selected = nil
                    engine.room.source.place = $0
                })
                .onTapGesture { selected = nil }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "room")
        // Lets the first click work while another app, such as the movie, is in front.
        .allowsWindowActivationEvents(true)
        .dropDestination(for: String.self) { names, location in
            // Text dragged in from elsewhere is ignored: only Macs found on the network can be added.
            guard let name = names.first, engine.nearby.contains(name) else { return false }
            engine.add(name, at: place(location, size, scale))
            selected = name
            return true
        }
    }

    // MARK: Scenery

    private func floor(size: CGSize, seat: CGPoint, scale: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color(nsColor: .controlBackgroundColor))
            ForEach(1..<4, id: \.self) { metre in
                let radius = CGFloat(metre) * scale
                Circle()
                    .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                    .frame(width: radius * 2, height: radius * 2)
                    .position(seat)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
        .accessibilityHidden(true)
    }

    private func screen(size: CGSize) -> some View {
        VStack(spacing: 4) {
            Rectangle().fill(.secondary).frame(width: size.width * 0.4, height: 2)
            Text("Screen").font(.caption).foregroundStyle(.secondary)
        }
        .position(x: size.width / 2, y: 22)
        .accessibilityHidden(true)
    }

    private var seatIcon: some View {
        VStack(spacing: 2) {
            Image(systemName: "person.fill").font(.system(size: 20)).foregroundStyle(.secondary).frame(height: 26)
            Text("You").font(.caption).foregroundStyle(.secondary)
        }
        .padding(6)
        .contentShape(Rectangle())
        .help("Drag to where you sit")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your seat")
    }

    // MARK: Dragging

    private func point(_ p: Place, _ size: CGSize, _ scale: CGFloat) -> CGPoint {
        keepInside(CGPoint(x: p.x * scale, y: p.y * scale), size)
    }

    private func place(_ p: CGPoint, _ size: CGSize, _ scale: CGFloat) -> Place {
        let q = keepInside(p, size)
        return Place(q.x / scale, q.y / scale)
    }

    /// Leaves room for a Mac's name at the edges, and for the screen at the top.
    private func keepInside(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(p.x, 77), size.width - 77), y: min(max(p.y, 78), size.height - 44))
    }

    private func move(_ size: CGSize, _ scale: CGFloat, _ update: @escaping (Place) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("room")).onChanged { update(place($0.location, size, scale)) }
    }

    private func drag(_ name: String, _ size: CGSize, _ scale: CGFloat) -> some Gesture {
        func isOutside(_ p: CGPoint) -> Bool { !CGRect(origin: .zero, size: size).insetBy(dx: -15, dy: -15).contains(p) }
        return DragGesture(minimumDistance: 3, coordinateSpace: .named("room"))
            .onChanged { value in
                selected = name
                leaving = isOutside(value.location) ? name : nil
                if let i = engine.room.speakers.firstIndex(where: { $0.name == name }) {
                    engine.room.speakers[i].place = place(value.location, size, scale)
                }
            }
            .onEnded { value in
                leaving = nil
                if isOutside(value.location) {
                    selected = nil
                    engine.remove(name)
                }
            }
    }
}

private struct MacToken: View {
    let name: String
    /// Its position, or "Offline".
    let detail: String
    let dimmed: Bool
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 30))
                .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                .frame(height: 36)
            Text(name)
                .font(.callout)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 4))
            Text(detail).font(.caption).foregroundStyle(.secondary).contentTransition(.identity)
        }
        .frame(maxWidth: 150)
        .opacity(dimmed ? 0.5 : 1)
        // Moves the token as one piece, so a changing label does not drift away from it.
        .geometryGroup()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(detail)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
