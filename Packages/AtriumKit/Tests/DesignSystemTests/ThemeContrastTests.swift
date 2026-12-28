import Core
import Testing

@testable import DesignSystem

/// The contrast and luminance rules in docs/design/tokens.md, checked for every theme.
/// A theme can't weaken contrast or accessibility behavior (ADR 0012).
///
/// Every check measures against the worst case: a surface at its brightest, over the brightest canvas
/// color of any time of day, and for the hero at the peak of its glow. Fills such as chips and controls
/// are measured on top of each surface they can sit on. Increase Contrast tokens are measured on the
/// Increase Contrast surfaces, where the hero has no glow.
@Suite("Theme contrast")
struct ThemeContrastTests {
    static let themes: [Theme] = [.glassAndDepth]

    /// The surfaces content sits on.
    static let contentSurfaces: [AtriumSurfaceKind] = [.card, .raised, .hero]
    /// Cards, which get the stricter minimums for secondary text and accents.
    static let cards: [AtriumSurfaceKind] = [.card, .raised]
    static let increased = AtriumAccessibility(increaseContrast: true)

    private func contrast(_ text: RGBA, on background: RGBA) -> Double {
        Theme.contrast(of: text, on: background)
    }

    private func styles(_ theme: Theme) -> (standard: AtriumStyle.Resolved, increased: AtriumStyle.Resolved) {
        (
            AtriumStyle(theme: theme, accessibility: .standard).rgba,
            AtriumStyle(theme: theme, accessibility: Self.increased).rgba
        )
    }

    @Test("Canvas colors stay dark enough for white text", arguments: themes)
    func canvasLuminance(theme: Theme) {
        for palette in theme.canvas.palettes {
            for color in palette.swatches + palette.meshColors {
                #expect(color.relativeLuminance <= 0.017, "\(palette.name) \(color) is too bright")
            }
        }
        #expect(theme.canvas.base.relativeLuminance <= 0.017)
    }

    @Test("Each time of day has its own palette", arguments: themes)
    func palettesPerPhase(theme: Theme) {
        let palettes = DayPhase.allCases.map { theme.canvas.palette(for: $0) }
        #expect(Set(palettes.map(\.name)).count == DayPhase.allCases.count)
        #expect(palettes.allSatisfy { $0.meshColors.count == CanvasPalette.meshPoints.count })
    }

    @Test("The hero's worst case includes its glow", arguments: themes)
    func heroIncludesGlow(theme: Theme) {
        for phase in DayPhase.allCases {
            let palette = theme.canvas.palette(for: phase)
            let withoutGlow = theme.surface.fill(for: .hero, reduceTransparency: false)
                .brightest(over: palette.brightestSwatch)
            #expect(
                theme.brightestComposite(of: .hero, at: phase).relativeLuminance > withoutGlow.relativeLuminance,
                "\(phase)")
        }
    }

    @Test("Primary text is at least 11:1 on cards and 7:1 on the hero", arguments: themes)
    func primaryText(theme: Theme) {
        for kind in Self.cards {
            let ratio = contrast(theme.text.primary, on: theme.brightestComposite(of: kind))
            #expect(ratio >= 11, "\(kind): \(ratio)")
        }
        #expect(contrast(theme.text.primary, on: theme.brightestComposite(of: .hero)) >= 7)
    }

    @Test("Secondary text is at least 5.4:1 on cards and 4.5:1 on the hero", arguments: themes)
    func secondaryText(theme: Theme) {
        for kind in Self.cards {
            let ratio = contrast(theme.text.secondary, on: theme.brightestComposite(of: kind))
            #expect(ratio >= 5.4, "\(kind): \(ratio)")
        }
        let hero = contrast(theme.text.secondary, on: theme.brightestComposite(of: .hero))
        #expect(hero >= 4.5, "hero: \(hero)")
    }

    @Test("Increase Contrast reaches 7:1 for secondary text", arguments: themes)
    func highContrastText(theme: Theme) {
        for kind in Self.contentSurfaces {
            let background = theme.brightestComposite(of: kind, accessibility: Self.increased)
            let ratio = contrast(theme.text.secondaryHighContrast, on: background)
            #expect(ratio >= 7, "\(kind): \(ratio)")
        }
    }

    @Test("Reduce Transparency surfaces keep text readable", arguments: themes)
    func opaqueSurfaces(theme: Theme) {
        for kind in AtriumSurfaceKind.allCases {
            let background = theme.brightestComposite(
                of: kind, accessibility: AtriumAccessibility(reduceTransparency: true))
            #expect(background.alpha == 1)
            #expect(contrast(theme.text.primary, on: background) >= 11, "\(kind)")
            #expect(contrast(theme.text.secondary, on: background) >= 4.5, "\(kind)")
        }
    }

    @Test("Every module has its own accent", arguments: themes)
    func everyRoleHasTokens(theme: Theme) {
        for role in AccentRole.allCases {
            #expect(theme.accents[role] != nil, "\(role) has no accent")
        }
    }

    @Test("Accents are at least 5.2:1 on a card and 4.5:1 on a raised card", arguments: themes)
    func accents(theme: Theme) {
        let (standard, increased) = styles(theme)
        let card = theme.brightestComposite(of: .card)
        let raised = theme.brightestComposite(of: .raised)
        for role in AccentRole.allCases {
            #expect(contrast(standard.accent(role), on: card) >= 5.2, "\(role) on a card")
            #expect(contrast(standard.accent(role), on: raised) >= 4.5, "\(role) on a raised card")
            #expect(
                contrast(increased.accent(role), on: raised) >= contrast(standard.accent(role), on: raised),
                "\(role): Increase Contrast must not lower contrast"
            )
        }
    }

    @Test("Accent text on the hero, a tint or a control is at least 4.5:1", arguments: themes)
    func accentsOnTints(theme: Theme) {
        let (standard, increased) = styles(theme)
        for role in AccentRole.allCases {
            for kind in Self.contentSurfaces {
                for (resolved, accessibility) in [
                    (standard, AtriumAccessibility.standard), (increased, Self.increased),
                ] {
                    let surface = theme.brightestComposite(of: kind, accessibility: accessibility)
                    let text = resolved.accentOnTint(role)
                    #expect(contrast(text, on: surface) >= 4.5, "\(role) on the \(kind)")
                    #expect(contrast(text, on: resolved.tint(role).over(surface)) >= 4.5, "\(role) chip on \(kind)")
                    #expect(
                        contrast(text, on: resolved.controlFill.over(surface)) >= 4.5, "\(role) button on \(kind)")
                }
            }
        }
    }

    @Test("Text on chips, badges and controls is at least 4.5:1", arguments: themes)
    func textOnFills(theme: Theme) {
        let (standard, increased) = styles(theme)
        for kind in Self.contentSurfaces {
            let surface = theme.brightestComposite(of: kind)
            for fill in [standard.chipFill, standard.controlFill] {
                let background = fill.over(surface)
                let ratio = contrast(standard.textSecondaryOnFill, on: background)
                #expect(ratio >= 4.5, "secondary on \(fill) over \(kind): \(ratio)")
                #expect(contrast(standard.textPrimary, on: background) >= 4.5, "primary on \(fill) over \(kind)")
                #expect(
                    contrast(increased.textSecondaryOnFill, on: background) >= ratio,
                    "Increase Contrast must not lower contrast on \(fill) over \(kind)")
            }
        }
    }

    @Test("Labels on accent fills are at least 4.5:1", arguments: themes)
    func fills(theme: Theme) {
        for role in AccentRole.allCases {
            let tokens = theme.accent(role)
            #expect(tokens.fill.alpha == 1, "\(role) fill must be opaque")
            #expect(contrast(tokens.onFill, on: tokens.fill) >= 4.5, "\(role)")
        }
    }

    @Test("Status colors are at least 3:1 for icons, and 4.5:1 except danger", arguments: themes)
    func statusColors(theme: Theme) {
        let raised = theme.brightestComposite(of: .raised)
        let status = theme.status
        for color in [status.success, status.warning, status.danger, status.info] {
            #expect(contrast(color, on: raised) >= 3, "\(color)")
        }
        for color in [status.success, status.warning, status.info] {
            #expect(contrast(color, on: raised) >= 4.5, "\(color)")
        }
    }

    /// The last two are the system's, measured in screenshots: a form's row in a sheet under Increase Contrast, and the
    /// Mac's button with the destructive role.
    @Test("The label of a button that destroys something is at least 4.5:1", arguments: themes)
    func dangerText(theme: Theme) {
        let raised = theme.brightestComposite(of: .raised)
        for background in [raised, RGBA(hex: 0x363638), RGBA(hex: 0x533837)] {
            let ratio = contrast(theme.status.dangerText, on: background)
            #expect(ratio >= 4.5, "on \(background): \(ratio)")
        }
    }

    @Test("Strong strokes mark boundaries at 3:1 under Increase Contrast", arguments: themes)
    func strongStroke(theme: Theme) {
        for kind in Self.contentSurfaces {
            let background = theme.brightestComposite(of: kind, accessibility: Self.increased)
            #expect(RGBA.contrast(theme.stroke.strong.over(background), background) >= 3, "\(kind)")
        }
    }

    @Test("Selection gets stronger under Increase Contrast, and text on it stays at 7:1", arguments: themes)
    func selection(theme: Theme) {
        let (standard, increased) = styles(theme)
        #expect(increased.selection.alpha > standard.selection.alpha)
        // The selection sits on glass over the canvas; measure over the canvas's brightest color.
        let canvas = theme.canvas.palettes.map(\.brightestSwatch).max {
            $0.relativeLuminance < $1.relativeLuminance
        }!
        for resolved in [standard, increased] {
            #expect(contrast(theme.text.primary, on: resolved.selection.over(canvas)) >= 7)
        }
    }
}
