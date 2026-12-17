import Core
import SwiftUI

/// The accessibility settings HQ's design reacts to.
public struct HQAccessibility: Equatable, Sendable {
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool

    public init(reduceTransparency: Bool = false, increaseContrast: Bool = false, reduceMotion: Bool = false) {
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
    }

    public static let standard = HQAccessibility()

    /// A setting is on if it's on in either value.
    public func union(_ other: HQAccessibility) -> HQAccessibility {
        HQAccessibility(
            reduceTransparency: reduceTransparency || other.reduceTransparency,
            increaseContrast: increaseContrast || other.increaseContrast,
            reduceMotion: reduceMotion || other.reduceMotion
        )
    }
}

extension EnvironmentValues {
    @Entry public var hqTheme: Theme = .glassAndDepth
    @Entry public var hqDayPhase: DayPhase = .morning
    /// Settings forced on for previews, screenshots and tests, on top of the system's.
    @Entry public var hqForcedAccessibility: HQAccessibility = .standard

    /// The settings HQ's design follows: the system's, plus any forced on. It's read from the environment
    /// wherever it's used, so every scene and extension follows the system without extra setup.
    public var hqAccessibility: HQAccessibility {
        HQAccessibility(
            reduceTransparency: accessibilityReduceTransparency,
            increaseContrast: colorSchemeContrast == .increased,
            reduceMotion: accessibilityReduceMotion
        )
        .union(hqForcedAccessibility)
    }

    /// The current theme resolved for the current accessibility settings.
    public var hqStyle: HQStyle { HQStyle(theme: hqTheme, accessibility: hqAccessibility) }

    /// Whether the layout is narrow: an iPhone, or an iPad window in compact width. Never on the Mac.
    public var hqIsCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }
}

/// Tokens resolved for the current accessibility settings. Views take colors from here, never literals.
///
/// `rgba` decides which token each role uses; the `Color` properties below only convert. Tests check
/// `rgba`, so what they measure is what's drawn.
public struct HQStyle: Equatable, Sendable {
    public let theme: Theme
    public let accessibility: HQAccessibility

    public init(theme: Theme, accessibility: HQAccessibility) {
        self.theme = theme
        self.accessibility = accessibility
    }

    public var rgba: Resolved { Resolved(theme: theme, accessibility: accessibility) }

    /// Each role's color for the current settings.
    public struct Resolved: Equatable, Sendable {
        let theme: Theme
        let accessibility: HQAccessibility

        private var increaseContrast: Bool { accessibility.increaseContrast }

        public var textPrimary: RGBA { theme.text.primary }
        public var textSecondary: RGBA {
            increaseContrast ? theme.text.secondaryHighContrast : theme.text.secondary
        }
        /// Secondary text on a chip, badge or control fill.
        public var textSecondaryOnFill: RGBA { increaseContrast ? theme.text.primary : theme.text.secondaryOnFill }
        /// Large or non-essential text only.
        public var textTertiary: RGBA {
            increaseContrast ? theme.text.tertiaryHighContrast : theme.text.tertiary
        }
        public var separator: RGBA { increaseContrast ? theme.stroke.strong : theme.stroke.separator }
        /// The fill behind the selected item in a sidebar, switch or list.
        public var selection: RGBA {
            increaseContrast ? theme.surface.selectionHighContrast : theme.surface.selection
        }
        public var controlFill: RGBA { theme.surface.control }
        public var controlStroke: RGBA { increaseContrast ? theme.stroke.strong : theme.stroke.control }
        public var chipFill: RGBA { theme.surface.chip }
        public var track: RGBA { increaseContrast ? theme.surface.trackHighContrast : theme.surface.track }
        public var rule: RGBA { increaseContrast ? theme.stroke.strong : theme.stroke.rule }
        public var highlight: RGBA { theme.stroke.highlight }
        public var scrim: RGBA { theme.surface.scrim }

        /// Accent text and icons on a card.
        public func accent(_ role: AccentRole) -> RGBA {
            let tokens = theme.accent(role)
            return increaseContrast ? tokens.accentHighContrast : tokens.accent
        }
        /// Accent text and icons on something brighter than a card: a tint, a control or the hero.
        public func accentOnTint(_ role: AccentRole) -> RGBA { theme.accent(role).onTint }
        public func tint(_ role: AccentRole) -> RGBA { theme.accent(role).tint }
        public func tintStroke(_ role: AccentRole) -> RGBA {
            increaseContrast ? theme.stroke.strong : theme.accent(role).tintStroke
        }
        public func fill(_ role: AccentRole) -> RGBA { theme.accent(role).fill }
        public func onFill(_ role: AccentRole) -> RGBA { theme.accent(role).onFill }

        public func status(_ kind: HQStatusKind) -> RGBA {
            switch kind {
            case .success: theme.status.success
            case .warning: theme.status.warning
            case .danger: theme.status.danger
            case .info: theme.status.info
            }
        }
    }

    public var textPrimary: Color { rgba.textPrimary.color }
    public var textSecondary: Color { rgba.textSecondary.color }
    public var textSecondaryOnFill: Color { rgba.textSecondaryOnFill.color }
    public var textTertiary: Color { rgba.textTertiary.color }
    public var separator: Color { rgba.separator.color }
    public var selection: Color { rgba.selection.color }
    public var controlFill: Color { rgba.controlFill.color }
    public var controlStroke: Color { rgba.controlStroke.color }
    public var chipFill: Color { rgba.chipFill.color }
    public var track: Color { rgba.track.color }
    public var rule: Color { rgba.rule.color }
    public var highlight: Color { rgba.highlight.color }
    public var scrim: Color { rgba.scrim.color }
    public func accent(_ role: AccentRole) -> Color { rgba.accent(role).color }
    public func accentOnTint(_ role: AccentRole) -> Color { rgba.accentOnTint(role).color }
    public func tint(_ role: AccentRole) -> Color { rgba.tint(role).color }
    public func tintStroke(_ role: AccentRole) -> Color { rgba.tintStroke(role).color }
    public func fill(_ role: AccentRole) -> Color { rgba.fill(role).color }
    public func onFill(_ role: AccentRole) -> Color { rgba.onFill(role).color }
    public func status(_ kind: HQStatusKind) -> Color { rgba.status(kind).color }
}

extension View {
    /// Sets up HQ's design environment: the theme, the time of day, and any accessibility settings to
    /// force on (`forcing`) on top of the system's. Apply it once at the root of each window.
    public func hqDesignRoot(
        theme: Theme = .glassAndDepth,
        phase: DayPhase,
        forcing forced: HQAccessibility = .standard
    ) -> some View {
        self
            .foregroundStyle(theme.text.primary.color)
            .environment(\.hqTheme, theme)
            .environment(\.hqDayPhase, phase)
            .environment(\.hqForcedAccessibility, forced)
            .preferredColorScheme(.dark)
    }
}
