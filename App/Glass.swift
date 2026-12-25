import SwiftUI

// Everything that needs macOS 26 is in this file. The glass types are wrapped in AnyView, so they never become part
// of a view's type, which macOS 15 would otherwise have to look up. Earlier systems get standard buttons and materials.

extension View {
    /// The large Start, Stop, Turn on and Turn off buttons.
    func mainButton(prominent: Bool) -> some View {
        modifier(MainButton(prominent: prominent)).controlSize(.extraLarge).buttonBorderShape(.capsule)
    }

    /// A capsule of glass behind a control that floats over the map.
    func glassCapsule() -> some View { modifier(GlassCapsule()) }

    /// Lets a segmented control use the whole width of the panel.
    func fillsWidth() -> some View { modifier(FillsWidth()) }

    /// Groups neighbouring pieces of glass, so the system draws them together.
    func glassGroup() -> some View { modifier(GlassGroup()) }
}

private struct MainButton: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            glass(content)
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }

    @available(macOS 26, *)
    private func glass(_ content: Content) -> AnyView {
        prominent ? AnyView(content.buttonStyle(.glassProminent)) : AnyView(content.buttonStyle(.glass))
    }
}

private struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            glass(content)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }

    @available(macOS 26, *)
    private func glass(_ content: Content) -> AnyView { AnyView(content.glassEffect(.regular, in: Capsule())) }
}

private struct FillsWidth: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            AnyView(content.buttonSizing(.flexible))
        } else {
            content
        }
    }
}

private struct GlassGroup: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            glass(content)
        } else {
            content
        }
    }

    @available(macOS 26, *)
    private func glass(_ content: Content) -> AnyView { AnyView(GlassEffectContainer { content }) }
}
