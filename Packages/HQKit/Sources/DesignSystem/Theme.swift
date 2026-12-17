import Core
import CoreGraphics

/// A complete set of design tokens (ADR 0012, `docs/design/tokens.md`).
///
/// Views read tokens through the environment (`hqStyle`) and never use literal colors or sizes.
/// A theme may change values, but not the semantic roles, the contrast minimums or the accessibility
/// behavior; `DesignSystemTests` checks every theme.
public struct Theme: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public var canvas: CanvasTokens
    public var surface: SurfaceTokens
    public var stroke: StrokeTokens
    public var text: TextTokens
    public var status: StatusTokens
    public var accents: [AccentRole: AccentTokens]
    public var radius: RadiusTokens
    public var spacing: SpacingTokens
    public var metrics: MetricTokens
    public var motion: MotionTokens
    public var elevation: ElevationTokens

    public init(
        id: String,
        name: String,
        canvas: CanvasTokens,
        surface: SurfaceTokens,
        stroke: StrokeTokens,
        text: TextTokens,
        status: StatusTokens,
        accents: [AccentRole: AccentTokens],
        radius: RadiusTokens,
        spacing: SpacingTokens,
        metrics: MetricTokens,
        motion: MotionTokens,
        elevation: ElevationTokens
    ) {
        self.id = id
        self.name = name
        self.canvas = canvas
        self.surface = surface
        self.stroke = stroke
        self.text = text
        self.status = status
        self.accents = accents
        self.radius = radius
        self.spacing = spacing
        self.metrics = metrics
        self.motion = motion
        self.elevation = elevation
    }

    /// The tokens for `role`, falling back to the neutral role.
    public func accent(_ role: AccentRole) -> AccentTokens {
        accents[role] ?? accents[.neutral]
            ?? AccentTokens(accent: text.primary, fill: .white(0.16), onFill: text.primary)
    }
}

// MARK: - Token groups

/// The dark canvas behind everything. It is dark-only.
public struct CanvasTokens: Equatable, Sendable {
    /// The solid canvas. Reduce Transparency uses it instead of the mesh.
    public var base: RGBA
    public var dawn: CanvasPalette
    public var day: CanvasPalette
    public var dusk: CanvasPalette
    public var night: CanvasPalette

    public init(base: RGBA, dawn: CanvasPalette, day: CanvasPalette, dusk: CanvasPalette, night: CanvasPalette) {
        self.base = base
        self.dawn = dawn
        self.day = day
        self.dusk = dusk
        self.night = night
    }

    /// Morning → dawn, Day → day, Evening → dusk, Night → night.
    public func palette(for phase: DayPhase) -> CanvasPalette {
        switch phase {
        case .morning: dawn
        case .day: day
        case .evening: dusk
        case .night: night
        }
    }

    public var palettes: [CanvasPalette] { [dawn, day, dusk, night] }
}

/// One time-of-day palette for the mesh canvas.
public struct CanvasPalette: Equatable, Sendable {
    public var name: String
    /// The five swatches from `tokens.md`, in order: base, then the top-left, top-right,
    /// bottom-right and bottom-left glows.
    public var base: RGBA
    public var topLeading: RGBA
    public var topTrailing: RGBA
    public var bottomTrailing: RGBA
    public var bottomLeading: RGBA
    /// The soft light on the hero surface. `SurfaceTokens.heroGlowOpacity` sets its strength.
    public var glow: RGBA

    public init(
        name: String,
        base: RGBA,
        topLeading: RGBA,
        topTrailing: RGBA,
        bottomTrailing: RGBA,
        bottomLeading: RGBA,
        glow: RGBA
    ) {
        self.name = name
        self.base = base
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomTrailing = bottomTrailing
        self.bottomLeading = bottomLeading
        self.glow = glow
    }

    public var swatches: [RGBA] { [base, topLeading, topTrailing, bottomTrailing, bottomLeading] }

    /// The brightest swatch. No point of the mesh is brighter (see `meshColors`).
    public var brightestSwatch: RGBA { swatches.max { $0.relativeLuminance < $1.relativeLuminance } ?? base }

    /// The 3×3 mesh colors, row by row. Each one mixes the swatches, so none is brighter than the
    /// brightest swatch (sRGB mixing never raises luminance above the brighter input).
    public var meshColors: [RGBA] {
        func edge(_ first: RGBA, _ second: RGBA) -> RGBA {
            first.mixed(with: second, by: 0.5).mixed(with: base, by: 0.55)
        }
        let center = base.mixed(with: topLeading, by: 0.45)
        return [
            topLeading, edge(topLeading, topTrailing), topTrailing,
            edge(topLeading, bottomLeading), center, edge(topTrailing, bottomTrailing),
            bottomLeading, edge(bottomLeading, bottomTrailing), bottomTrailing,
        ]
    }

    /// Where the 3×3 mesh's points sit. Edge points stay on the edges.
    public static let meshPoints: [SIMD2<Float>] = [
        [0, 0], [0.45, 0], [1, 0],
        [0, 0.55], [0.55, 0.42], [1, 0.48],
        [0, 1], [0.52, 1], [1, 1],
    ]
}

/// Content surfaces and the small fills that sit on them. They're "smoked" fills, never glass.
public struct SurfaceTokens: Equatable, Sendable {
    /// A card's fill is a gentle top-to-bottom gradient (about white 6% overall).
    public var cardTop: RGBA
    public var cardBottom: RGBA
    /// Hover, drag and focus.
    public var raised: RGBA
    /// Wells and inputs.
    public var inset: RGBA
    /// The hero's fill. The palette's glow lies on top of it.
    public var heroTop: RGBA
    public var heroBottom: RGBA
    /// The strongest the palette's glow gets on the hero. Text sits on it, so it counts toward contrast.
    public var heroGlowOpacity: Double
    /// Small controls such as "Join" or "Write", and count badges.
    public var control: RGBA
    /// Neutral chips such as "Arrives in Phase 1".
    public var chip: RGBA
    /// The empty part of a progress ring, and under Increase Contrast.
    public var track: RGBA
    public var trackHighContrast: RGBA
    /// The selected item in a sidebar, switch or list, and under Increase Contrast.
    public var selection: RGBA
    public var selectionHighContrast: RGBA
    /// The dimming behind a floating panel such as ⌘K.
    public var scrim: RGBA
    /// Reduce Transparency fallbacks.
    public var opaque: RGBA
    public var opaqueRaised: RGBA

    public init(
        cardTop: RGBA,
        cardBottom: RGBA,
        raised: RGBA,
        inset: RGBA,
        heroTop: RGBA,
        heroBottom: RGBA,
        heroGlowOpacity: Double,
        control: RGBA,
        chip: RGBA,
        track: RGBA,
        trackHighContrast: RGBA,
        selection: RGBA,
        selectionHighContrast: RGBA,
        scrim: RGBA,
        opaque: RGBA,
        opaqueRaised: RGBA
    ) {
        self.cardTop = cardTop
        self.cardBottom = cardBottom
        self.raised = raised
        self.inset = inset
        self.heroTop = heroTop
        self.heroBottom = heroBottom
        self.heroGlowOpacity = heroGlowOpacity
        self.control = control
        self.chip = chip
        self.track = track
        self.trackHighContrast = trackHighContrast
        self.selection = selection
        self.selectionHighContrast = selectionHighContrast
        self.scrim = scrim
        self.opaque = opaque
        self.opaqueRaised = opaqueRaised
    }

    /// How a surface of `kind` is filled. `HQSurface` draws it and the contrast tests measure it, so
    /// the two can't disagree.
    public func fill(for kind: HQSurfaceKind, reduceTransparency: Bool) -> SurfaceFill {
        if reduceTransparency {
            switch kind {
            case .card: return .solid(opaque)
            case .raised, .hero: return .solid(opaqueRaised)
            case .inset: return .solid(inset.over(opaque))
            }
        }
        switch kind {
        case .card: return .gradient(top: cardTop, bottom: cardBottom)
        case .raised: return .solid(raised)
        case .hero: return .gradient(top: heroTop, bottom: heroBottom)
        case .inset: return .solid(inset)
        }
    }
}

/// How a surface is filled: one color, or a gentle top-to-bottom gradient.
public enum SurfaceFill: Equatable, Sendable {
    case solid(RGBA)
    case gradient(top: RGBA, bottom: RGBA)

    public var colors: [RGBA] {
        switch self {
        case .solid(let color): [color]
        case .gradient(let top, let bottom): [top, bottom]
        }
    }

    /// The brightest the fill gets over `background`.
    public func brightest(over background: RGBA) -> RGBA {
        colors.map { $0.over(background) }.max { $0.relativeLuminance < $1.relativeLuminance } ?? background
    }
}

public struct StrokeTokens: Equatable, Sendable {
    /// A card's decorative edge fades from `hairlineTop` to `hairlineBottom`.
    public var hairlineTop: RGBA
    public var hairlineBottom: RGBA
    /// Raised cards and the hero.
    public var raised: RGBA
    /// Increase Contrast and focus rings.
    public var strong: RGBA
    public var separator: RGBA
    /// The edge of a small control.
    public var control: RGBA
    /// The light catching the top edge of a primary button.
    public var highlight: RGBA
    /// A decorative rule, such as the lines either side of "That's all for today."
    public var rule: RGBA

    public init(
        hairlineTop: RGBA,
        hairlineBottom: RGBA,
        raised: RGBA,
        strong: RGBA,
        separator: RGBA,
        control: RGBA,
        highlight: RGBA,
        rule: RGBA
    ) {
        self.hairlineTop = hairlineTop
        self.hairlineBottom = hairlineBottom
        self.raised = raised
        self.strong = strong
        self.separator = separator
        self.control = control
        self.highlight = highlight
        self.rule = rule
    }
}

public struct TextTokens: Equatable, Sendable {
    public var primary: RGBA
    public var secondary: RGBA
    public var secondaryHighContrast: RGBA
    /// Secondary text on a fill (a chip, a badge, a control), which sits brighter than the surface
    /// under it.
    public var secondaryOnFill: RGBA
    /// Large or non-essential text only.
    public var tertiary: RGBA
    public var tertiaryHighContrast: RGBA

    /// `secondaryOnFill` defaults to `secondaryHighContrast`.
    public init(
        primary: RGBA,
        secondary: RGBA,
        secondaryHighContrast: RGBA,
        secondaryOnFill: RGBA? = nil,
        tertiary: RGBA,
        tertiaryHighContrast: RGBA
    ) {
        self.primary = primary
        self.secondary = secondary
        self.secondaryHighContrast = secondaryHighContrast
        self.secondaryOnFill = secondaryOnFill ?? secondaryHighContrast
        self.tertiary = tertiary
        self.tertiaryHighContrast = tertiaryHighContrast
    }
}

/// Status colors. Always pair them with an icon shape (`HQStatusLabel` does).
public struct StatusTokens: Equatable, Sendable {
    public var success: RGBA
    public var warning: RGBA
    public var danger: RGBA
    public var info: RGBA

    public init(success: RGBA, warning: RGBA, danger: RGBA, info: RGBA) {
        self.success = success
        self.warning = warning
        self.danger = danger
        self.info = info
    }
}

public struct AccentTokens: Equatable, Sendable {
    /// Text and icons on a card.
    public var accent: RGBA
    /// Filled or prominent buttons.
    public var fill: RGBA
    /// The label on `fill`.
    public var onFill: RGBA
    /// `accent` under Increase Contrast.
    public var accentHighContrast: RGBA
    /// A soft fill in the accent, behind a chip or a module glyph.
    public var tint: RGBA
    /// The edge of `tint`.
    public var tintStroke: RGBA
    /// Accent text and icons on something brighter than a card: `tint`, a control or the hero.
    public var onTint: RGBA

    /// The defaults: `accentHighContrast` and `onTint` lift the accent 35% toward white, `tint` is the
    /// accent at 15% and `tintStroke` at 25%.
    public init(
        accent: RGBA,
        fill: RGBA,
        onFill: RGBA,
        accentHighContrast: RGBA? = nil,
        tint: RGBA? = nil,
        tintStroke: RGBA? = nil,
        onTint: RGBA? = nil
    ) {
        let lifted = accent.mixed(with: .white(1), by: 0.35)
        self.accent = accent
        self.fill = fill
        self.onFill = onFill
        self.accentHighContrast = accentHighContrast ?? lifted
        self.tint = tint ?? accent.opacity(0.15)
        self.tintStroke = tintStroke ?? accent.opacity(0.25)
        self.onTint = onTint ?? lifted
    }
}

public struct RadiusTokens: Equatable, Sendable {
    public var card: CGFloat
    public var inner: CGFloat
    public var field: CGFloat
    public var chip: CGFloat
    public var panel: CGFloat

    public init(card: CGFloat, inner: CGFloat, field: CGFloat, chip: CGFloat, panel: CGFloat) {
        self.card = card
        self.inner = inner
        self.field = field
        self.chip = chip
        self.panel = panel
    }
}

/// The 4-pt spacing scale and where each step is used.
public struct SpacingTokens: Equatable, Sendable {
    public var xxSmall: CGFloat
    public var xSmall: CGFloat
    public var small: CGFloat
    public var medium: CGFloat
    public var large: CGFloat
    public var xLarge: CGFloat
    public var xxLarge: CGFloat
    public var cardPadding: CGFloat
    public var cardPaddingTight: CGFloat
    /// Between dashboard cards: compact width (iPhone) and regular width (iPad, Mac).
    public var gutterCompact: CGFloat
    public var gutterRegular: CGFloat
    /// Around a screen's content.
    public var contentInsetCompact: CGFloat
    public var contentInsetRegular: CGFloat

    public init(
        xxSmall: CGFloat,
        xSmall: CGFloat,
        small: CGFloat,
        medium: CGFloat,
        large: CGFloat,
        xLarge: CGFloat,
        xxLarge: CGFloat,
        cardPadding: CGFloat,
        cardPaddingTight: CGFloat,
        gutterCompact: CGFloat,
        gutterRegular: CGFloat,
        contentInsetCompact: CGFloat,
        contentInsetRegular: CGFloat
    ) {
        self.xxSmall = xxSmall
        self.xSmall = xSmall
        self.small = small
        self.medium = medium
        self.large = large
        self.xLarge = xLarge
        self.xxLarge = xxLarge
        self.cardPadding = cardPadding
        self.cardPaddingTight = cardPaddingTight
        self.gutterCompact = gutterCompact
        self.gutterRegular = gutterRegular
        self.contentInsetCompact = contentInsetCompact
        self.contentInsetRegular = contentInsetRegular
    }

    public func gutter(compact: Bool) -> CGFloat { compact ? gutterCompact : gutterRegular }
    public func contentInset(compact: Bool) -> CGFloat { compact ? contentInsetCompact : contentInsetRegular }
}

/// Control and layout sizes. Hit targets are at least 44 pt on iOS and 28 pt on the Mac.
public struct MetricTokens: Equatable, Sendable {
    /// The minimum hit target.
    public var minimumHitTarget: CGFloat
    /// The visible height of a segment in a switch; its hit target is still `minimumHitTarget`.
    public var segmentHeight: CGFloat
    public var primaryButtonHeight: CGFloat
    /// The visible height of a small button; its hit target is still `minimumHitTarget`.
    public var miniButtonHeight: CGFloat
    /// The narrowest a dashboard column gets at the default text size. Larger text widens it.
    public var dashboardColumnMinWidthCompact: CGFloat
    public var dashboardColumnMinWidthRegular: CGFloat
    public var dashboardRowMinHeight: CGFloat
    public var contentMaxWidth: CGFloat
    /// A screen of reading content, such as a module's "coming soon" card.
    public var readableMaxWidth: CGFloat
    /// The hero's side column at the default text size, and the narrowest the hero can be to show it.
    public var heroSideColumnWidth: CGFloat
    public var heroSideBySideMinWidth: CGFloat

    public init(
        minimumHitTarget: CGFloat,
        segmentHeight: CGFloat,
        primaryButtonHeight: CGFloat,
        miniButtonHeight: CGFloat,
        dashboardColumnMinWidthCompact: CGFloat,
        dashboardColumnMinWidthRegular: CGFloat,
        dashboardRowMinHeight: CGFloat,
        contentMaxWidth: CGFloat,
        readableMaxWidth: CGFloat,
        heroSideColumnWidth: CGFloat,
        heroSideBySideMinWidth: CGFloat
    ) {
        self.minimumHitTarget = minimumHitTarget
        self.segmentHeight = segmentHeight
        self.primaryButtonHeight = primaryButtonHeight
        self.miniButtonHeight = miniButtonHeight
        self.dashboardColumnMinWidthCompact = dashboardColumnMinWidthCompact
        self.dashboardColumnMinWidthRegular = dashboardColumnMinWidthRegular
        self.dashboardRowMinHeight = dashboardRowMinHeight
        self.contentMaxWidth = contentMaxWidth
        self.readableMaxWidth = readableMaxWidth
        self.heroSideColumnWidth = heroSideColumnWidth
        self.heroSideBySideMinWidth = heroSideBySideMinWidth
    }

    public func dashboardColumnMinWidth(compact: Bool) -> CGFloat {
        compact ? dashboardColumnMinWidthCompact : dashboardColumnMinWidthRegular
    }
}

public struct MotionTokens: Equatable, Sendable {
    public var micro: Double
    public var standard: Double
    public var emphasized: Double
    public var emphasizedBounce: Double
    public var celebrate: Double
    /// How long a canvas palette change takes.
    public var canvas: Double
    /// The crossfade that replaces all motion under Reduce Motion.
    public var reducedCrossfade: Double

    public init(
        micro: Double,
        standard: Double,
        emphasized: Double,
        emphasizedBounce: Double,
        celebrate: Double,
        canvas: Double,
        reducedCrossfade: Double
    ) {
        self.micro = micro
        self.standard = standard
        self.emphasized = emphasized
        self.emphasizedBounce = emphasizedBounce
        self.celebrate = celebrate
        self.canvas = canvas
        self.reducedCrossfade = reducedCrossfade
    }
}

public struct ShadowToken: Equatable, Sendable {
    public var color: RGBA
    public var radius: CGFloat
    public var y: CGFloat

    public init(color: RGBA, radius: CGFloat, y: CGFloat) {
        self.color = color
        self.radius = radius
        self.y = y
    }
}

/// In dark mode, lift comes from luminance plus the stroke; shadows only help.
public struct ElevationTokens: Equatable, Sendable {
    public var card: ShadowToken
    public var raised: ShadowToken
    public var hero: ShadowToken
    /// The colored glow under a primary button. Only its color's opacity is used: the glow takes the
    /// button's fill color.
    public var accentGlow: ShadowToken
    public var raisedScale: CGFloat

    public init(
        card: ShadowToken, raised: ShadowToken, hero: ShadowToken, accentGlow: ShadowToken, raisedScale: CGFloat
    ) {
        self.card = card
        self.raised = raised
        self.hero = hero
        self.accentGlow = accentGlow
        self.raisedScale = raisedScale
    }
}

extension Theme {
    /// The contrast of `text` (which may be translucent) drawn on an opaque `background`.
    public static func contrast(of text: RGBA, on background: RGBA) -> Double {
        RGBA.contrast(text.over(background), background)
    }

    /// The opaque color of a surface at its brightest, for the given settings: over the brightest canvas
    /// color of any time of day, and for the hero at the peak of its glow. Text on the surface must pass
    /// against it. Under Reduce Transparency surfaces are opaque; under Increase Contrast the hero has no
    /// glow.
    public func brightestComposite(of kind: HQSurfaceKind, accessibility: HQAccessibility = .standard) -> RGBA {
        if accessibility.reduceTransparency {
            return surface.fill(for: kind, reduceTransparency: true).colors[0]
        }
        let candidates = DayPhase.allCases.map {
            brightestComposite(of: kind, at: $0, withGlow: !accessibility.increaseContrast)
        }
        return candidates.max { $0.relativeLuminance < $1.relativeLuminance } ?? canvas.base
    }

    /// The opaque color of a translucent surface at its brightest at one time of day.
    public func brightestComposite(of kind: HQSurfaceKind, at phase: DayPhase, withGlow: Bool = true) -> RGBA {
        let palette = canvas.palette(for: phase)
        // An inset sits inside a card, which may be raised.
        let below = kind == .inset ? brightestComposite(of: .raised, at: phase) : palette.brightestSwatch
        let surfaceColor = surface.fill(for: kind, reduceTransparency: false).brightest(over: below)
        guard kind == .hero, withGlow else { return surfaceColor }
        return palette.glow.opacity(surface.heroGlowOpacity).over(surfaceColor)
    }
}

extension Theme: CustomStringConvertible {
    /// The theme's name, which keeps logs and test output short.
    public var description: String { name }
}
