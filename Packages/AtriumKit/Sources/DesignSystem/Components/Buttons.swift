import SwiftUI

/// The single primary action on a screen: a capsule in a module's fill color.
public struct AtriumPrimaryButtonStyle: ButtonStyle {
    private let accent: AccentRole

    public init(accent: AccentRole = .today) {
        self.accent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        AtriumPrimaryButton(configuration: configuration, accent: accent)
    }
}

private struct AtriumPrimaryButton: View {
    let configuration: ButtonStyleConfiguration
    let accent: AccentRole
    @Environment(\.atriumStyle) private var style
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let fill = style.rgba.fill(accent)
        let glow = style.theme.elevation.accentGlow
        let glowColor = fill.opacity(isEnabled ? glow.color.alpha : 0).color
        configuration.label
            .font(.atrium(.body).weight(.semibold))
            .foregroundStyle(style.onFill(accent))
            // A title too long for one line, at a large text size, stays centered.
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .frame(minHeight: style.theme.metrics.primaryButtonHeight)
            .background {
                Capsule()
                    // The glow falls from the fill alone. A `.shadow` on the whole button gave each of its layers,
                    // the label included, a shadow of its own, and scrolling past them made frames late (ADR 0022).
                    .fill(fill.color.shadow(.drop(color: glowColor, radius: glow.radius, y: glow.y)))
                    .overlay {
                        // A thin top highlight, like light catching the edge.
                        Capsule()
                            .strokeBorder(
                                LinearGradient(colors: [style.highlight, .clear], startPoint: .top, endPoint: .center),
                                lineWidth: 1
                            )
                    }
                    .overlay {
                        if style.accessibility.increaseContrast {
                            Capsule().strokeBorder(style.theme.stroke.strong.color, lineWidth: 1)
                        }
                    }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !style.accessibility.reduceMotion ? 0.97 : 1)
            .animation(style.animation(.micro), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A small secondary action inside a card, such as "Join" or "Write".
public struct AtriumMiniButtonStyle: ButtonStyle {
    private let accent: AccentRole?

    public init(accent: AccentRole? = nil) {
        self.accent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        AtriumMiniButton(configuration: configuration, accent: accent)
    }
}

private struct AtriumMiniButton: View {
    let configuration: ButtonStyleConfiguration
    let accent: AccentRole?
    @Environment(\.atriumStyle) private var style
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let metrics = style.theme.metrics
        configuration.label
            .font(.atrium(.callout).weight(.semibold))
            // The control's fill is brighter than the card, so an accent label uses its on-tint variant.
            .foregroundStyle(accent.map { style.accentOnTint($0) } ?? style.textPrimary)
            .padding(.horizontal, 10)
            .frame(minHeight: metrics.miniButtonHeight)
            .background {
                Capsule().fill(style.controlFill)
                    .overlay { Capsule().strokeBorder(style.controlStroke, lineWidth: 1) }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            // The button looks small, but its hit target is at least the platform minimum.
            .frame(minWidth: metrics.minimumHitTarget, minHeight: metrics.minimumHitTarget)
            .contentShape(Rectangle())
    }
}

/// A screen's second action, beside its primary one, such as "Print": a glass capsule, opaque under Reduce
/// Transparency.
public struct AtriumSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        AtriumSecondaryButton(configuration: configuration)
    }
}

private struct AtriumSecondaryButton: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.atriumStyle) private var style
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let accessibility = style.accessibility
        configuration.label
            .font(.atrium(.body).weight(.semibold))
            .foregroundStyle(style.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .frame(minHeight: style.theme.metrics.primaryButtonHeight)
            .atriumFloatingGlass(in: Capsule())
            .overlay {
                // Glass has no edge of its own, so Increase Contrast adds one. The opaque fill under Reduce
                // Transparency has its own.
                if accessibility.increaseContrast && !accessibility.reduceTransparency {
                    Capsule().strokeBorder(style.theme.stroke.strong.color, lineWidth: 1)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && !accessibility.reduceMotion ? 0.97 : 1)
            .animation(style.animation(.micro), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A quiet action that reads as a link, such as "Show the code again": accent text with no fill.
public struct AtriumLinkButtonStyle: ButtonStyle {
    private let accent: AccentRole

    public init(accent: AccentRole = .today) {
        self.accent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        AtriumLinkButton(configuration: configuration, accent: accent)
    }
}

private struct AtriumLinkButton: View {
    let configuration: ButtonStyleConfiguration
    let accent: AccentRole
    @Environment(\.atriumStyle) private var style
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let metrics = style.theme.metrics
        configuration.label
            .font(.atrium(.body).weight(.medium))
            .foregroundStyle(style.accent(accent))
            .multilineTextAlignment(.center)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.5)
            // The text looks small, but its hit target is at least the platform minimum.
            .frame(minWidth: metrics.minimumHitTarget, minHeight: metrics.minimumHitTarget)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == AtriumPrimaryButtonStyle {
    /// The screen's one primary action, in `accent`'s fill color.
    public static func atriumPrimary(_ accent: AccentRole = .today) -> AtriumPrimaryButtonStyle {
        AtriumPrimaryButtonStyle(accent: accent)
    }
}

extension ButtonStyle where Self == AtriumMiniButtonStyle {
    /// A small action inside a card.
    public static func atriumMini(_ accent: AccentRole? = nil) -> AtriumMiniButtonStyle {
        AtriumMiniButtonStyle(accent: accent)
    }
}

extension ButtonStyle where Self == AtriumSecondaryButtonStyle {
    /// A screen's second action, on glass.
    public static var atriumSecondary: AtriumSecondaryButtonStyle { AtriumSecondaryButtonStyle() }
}

extension ButtonStyle where Self == AtriumLinkButtonStyle {
    /// A quiet action that reads as a link, in `accent`'s color.
    public static func atriumLink(_ accent: AccentRole = .today) -> AtriumLinkButtonStyle {
        AtriumLinkButtonStyle(accent: accent)
    }
}
