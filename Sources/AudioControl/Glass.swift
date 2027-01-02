import SwiftUI

// Liquid Glass on macOS 26 and later, and something plainer before that.

extension EnvironmentValues {
    /// Whether the window is made of glass itself, like the one that opens from the menu bar. Glass on glass is hard to read.
    @Entry var isOnGlass = false
}

extension View {
    /// Things that belong together.
    func card(_ tint: Color = .noTint) -> some View { modifier(Card(tint: tint)) }

    /// For what floats over other apps.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// For what's in a window. There's nothing behind that to shine through, so older versions of macOS just get the color.
    @ViewBuilder func glass(_ tint: Color, in shape: some Shape) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint), in: shape)
        } else {
            background(tint, in: shape)
        }
    }

    @ViewBuilder func glassButtons() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.bordered)
        }
    }
}

private struct Card: ViewModifier {
    let tint: Color
    @Environment(\.isOnGlass) private var isOnGlass

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        let padded = content.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 12).clipShape(shape)
        if isOnGlass { padded.background(tint, in: shape) } else { padded.glass(tint, in: shape) }
    }
}

extension Color {
    static let noTint = Color.primary.opacity(0.06)
}

extension ShapeStyle where Self == Color {
    /// For less important text on glass, where macOS's own secondary color is hard to read.
    static var quiet: Color { .primary.opacity(0.8) }
}
