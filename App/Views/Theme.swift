import SwiftUI

/// Shared look for the "Full side-eye" personality: chunky ink outlines like the mascot,
/// hard offset "sticker" shadows, rounded type, and a little bounce. Professional mode gets
/// the plain native look from the same modifiers.
enum Theme {
    static let ink = Color.primary.opacity(0.85)
    static let outline: CGFloat = 2
    static let corner: CGFloat = 14

    /// A barely-warm background, so the fun mode doesn't feel like stock gray.
    static let warmBackground = Color(nsColor: .windowBackgroundColor).mix(with: .yellow, by: 0.05)

    static func titleFont(_ style: Font.TextStyle, fun: Bool, weight: Font.Weight = .bold) -> Font {
        fun ? .system(style, design: .rounded, weight: weight) : .system(style, weight: weight)
    }
}

/// A card with an ink outline and a hard offset shadow (fun), or a soft rounded box (professional).
struct StickerCard: ViewModifier {
    @Environment(\.personality) private var personality
    var tint: Color = .clear
    var corner: CGFloat = Theme.corner

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if personality.isFun {
            content
                .background(shape.fill(Color(nsColor: .controlBackgroundColor).mix(with: tint, by: 0.12)))
                .overlay(shape.strokeBorder(Theme.ink, lineWidth: Theme.outline))
                .background(shape.fill(Theme.ink).offset(x: 3, y: 3))
        } else {
            content
                .background(shape.fill(tint == .clear ? Color.secondary.opacity(0.06) : tint.opacity(0.08)))
                .overlay(shape.strokeBorder(tint == .clear ? Color.secondary.opacity(0.2) : tint.opacity(0.3)))
        }
    }
}

extension View {
    func stickerCard(tint: Color = .clear, corner: CGFloat = Theme.corner) -> some View {
        modifier(StickerCard(tint: tint, corner: corner))
    }
}

/// Buttons squish a little when pressed.
struct BouncyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.5), value: configuration.isPressed)
    }
}
