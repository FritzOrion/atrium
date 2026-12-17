import Core
import SwiftUI

/// The kinds of content surface. None of them is glass: glass is for chrome only.
public enum HQSurfaceKind: CaseIterable, Sendable {
    /// Dashboard and module cards.
    case card
    /// Hover, drag and focus.
    case raised
    /// The Today hero and other headline panels. It carries the time of day's glow, except under Reduce
    /// Transparency and Increase Contrast.
    case hero
    /// Wells and inputs.
    case inset
}

/// A "smoked" surface: a soft white fill, a hairline edge and a shadow.
/// Under Reduce Transparency it's opaque; under Increase Contrast the edge is strong.
public struct HQSurface: View {
    private let kind: HQSurfaceKind
    private let cornerRadius: CGFloat?
    @Environment(\.hqStyle) private var style
    @Environment(\.hqDayPhase) private var phase

    public init(_ kind: HQSurfaceKind = .card, cornerRadius: CGFloat? = nil) {
        self.kind = kind
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadow = self.shadow
        shape
            .fill(fillStyle)
            .overlay {
                // The glow is decoration that lowers contrast, so it goes under Reduce Transparency and
                // Increase Contrast.
                if kind == .hero && !style.accessibility.reduceTransparency && !style.accessibility.increaseContrast {
                    HeroGlow(color: style.theme.canvas.palette(for: phase).glow, theme: style.theme)
                        .clipShape(shape)
                }
            }
            .overlay { shape.strokeBorder(stroke, lineWidth: 1) }
            .shadow(color: shadow?.color.color ?? .clear, radius: shadow?.radius ?? 0, y: shadow?.y ?? 0)
            // The glow changes color with the canvas, at the same pace.
            .animation(style.animation(.canvas), value: phase)
    }

    private var radius: CGFloat {
        if let cornerRadius { return cornerRadius }
        switch kind {
        case .card, .raised: return style.theme.radius.card
        case .hero: return style.theme.radius.panel
        case .inset: return style.theme.radius.field
        }
    }

    private var fillStyle: AnyShapeStyle {
        switch style.theme.surface.fill(for: kind, reduceTransparency: style.accessibility.reduceTransparency) {
        case .solid(let color):
            AnyShapeStyle(color.color)
        case .gradient(let top, let bottom):
            AnyShapeStyle(LinearGradient(colors: [top.color, bottom.color], startPoint: .top, endPoint: .bottom))
        }
    }

    private var stroke: AnyShapeStyle {
        let stroke = style.theme.stroke
        if style.accessibility.increaseContrast { return AnyShapeStyle(stroke.strong.color) }
        switch kind {
        case .card, .inset:
            return AnyShapeStyle(
                LinearGradient(
                    colors: [stroke.hairlineTop.color, stroke.hairlineBottom.color],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .raised, .hero:
            return AnyShapeStyle(stroke.raised.color)
        }
    }

    private var shadow: ShadowToken? {
        switch kind {
        case .card: style.theme.elevation.card
        case .raised: style.theme.elevation.raised
        case .hero: style.theme.elevation.hero
        case .inset: nil
        }
    }
}

/// The time of day's soft light on the hero: strongest near the top trailing corner, fading out.
/// Its peak opacity is a token (`surface.heroGlowOpacity`) that the contrast tests include.
private struct HeroGlow: View {
    let color: RGBA
    let theme: Theme

    /// Where the light is centered, as a fraction of the hero's size.
    private static let center = UnitPoint(x: 0.82, y: 0.15)
    /// How far it reaches: a share of the hero's width, but never less than `minimumRadius`.
    private static let widthShare: CGFloat = 0.45
    private static let minimumRadius: CGFloat = 220

    var body: some View {
        GeometryReader { proxy in
            RadialGradient(
                colors: [color.opacity(theme.surface.heroGlowOpacity).color, color.opacity(0).color],
                center: Self.center,
                startRadius: 0,
                endRadius: max(proxy.size.width * Self.widthShare, Self.minimumRadius)
            )
        }
    }
}

/// A content card: padding plus an `HQSurface` behind it. It fills the space it's offered, so cards in a
/// dashboard row share one height.
public struct HQCard<Content: View>: View {
    private let kind: HQSurfaceKind
    private let padding: CGFloat?
    private let content: Content
    @Environment(\.hqStyle) private var style

    public init(_ kind: HQSurfaceKind = .card, padding: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding ?? style.theme.spacing.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { HQSurface(kind) }
    }
}

/// Glass for floating controls (the time switch, the ⌘K palette). It turns opaque under Reduce Transparency.
private struct HQFloatingGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.hqStyle) private var style

    func body(content: Content) -> some View {
        if style.accessibility.reduceTransparency {
            content
                .background { shape.fill(style.theme.surface.opaqueRaised.color) }
                .overlay {
                    shape.strokeBorder(
                        (style.accessibility.increaseContrast ? style.theme.stroke.strong : style.theme.stroke.raised)
                            .color,
                        lineWidth: 1
                    )
                }
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    /// Liquid Glass for a floating control, or an opaque fill under Reduce Transparency.
    public func hqFloatingGlass(in shape: some InsettableShape) -> some View {
        modifier(HQFloatingGlass(shape: shape))
    }
}
