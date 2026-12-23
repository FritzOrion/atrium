import Core
import SwiftUI
import Testing

@testable import DesignSystem

/// How the theme's tokens resolve for each accessibility setting, and how motion follows Reduce Motion.
@Suite("Style resolution")
struct StyleTests {
    let theme = Theme.glassAndDepth

    private func resolved(_ accessibility: AtriumAccessibility) -> AtriumStyle.Resolved {
        AtriumStyle(theme: theme, accessibility: accessibility).rgba
    }

    @Test("Standard settings use the standard tokens")
    func standard() {
        let style = resolved(.standard)
        #expect(style.textSecondary == theme.text.secondary)
        #expect(style.textSecondaryOnFill == theme.text.secondaryOnFill)
        #expect(style.separator == theme.stroke.separator)
        #expect(style.selection == theme.surface.selection)
        #expect(style.controlStroke == theme.stroke.control)
        #expect(style.track == theme.surface.track)
        #expect(style.rule == theme.stroke.rule)
        #expect(style.accent(.journal) == theme.accent(.journal).accent)
        #expect(style.tintStroke(.journal) == theme.accent(.journal).tintStroke)
    }

    @Test("Increase Contrast switches to the stronger tokens")
    func increaseContrast() {
        let style = resolved(AtriumAccessibility(increaseContrast: true))
        #expect(style.textSecondary == theme.text.secondaryHighContrast)
        #expect(style.textSecondaryOnFill == theme.text.primary)
        #expect(style.separator == theme.stroke.strong)
        #expect(style.selection == theme.surface.selectionHighContrast)
        #expect(style.controlStroke == theme.stroke.strong)
        #expect(style.track == theme.surface.trackHighContrast)
        #expect(style.rule == theme.stroke.strong)
        #expect(style.accent(.journal) == theme.accent(.journal).accentHighContrast)
        #expect(style.tintStroke(.journal) == theme.stroke.strong)
    }

    @Test("Roles without their own accent fall back to neutral")
    func accentFallback() {
        var theme = theme
        theme.accents[.news] = nil
        #expect(theme.accent(.news) == theme.accent(.neutral))
    }

    @Test("A forced setting adds to the system's; it never turns one off")
    func union() {
        let system = AtriumAccessibility(reduceTransparency: true)
        let forced = AtriumAccessibility(increaseContrast: true)
        #expect(system.union(forced) == AtriumAccessibility(reduceTransparency: true, increaseContrast: true))
        #expect(system.union(.standard) == system)
        #expect(AtriumAccessibility.standard.union(.standard) == .standard)
    }

    @Test("Reduce Motion turns every motion into the short crossfade")
    func reduceMotion() {
        let motion = theme.motion
        let crossfade = Animation.easeInOut(duration: motion.reducedCrossfade)
        for role in [AtriumMotion.micro, .standard, .emphasized, .celebrate, .canvas] {
            #expect(motion.animation(role, reduceMotion: true) == crossfade, "\(role)")
            #expect(motion.animation(role, reduceMotion: false) != crossfade, "\(role)")
        }
    }

    @Test("Each motion role uses its own duration")
    func motionRoles() {
        let motion = theme.motion
        #expect(motion.animation(.micro, reduceMotion: false) == .snappy(duration: motion.micro))
        #expect(motion.animation(.standard, reduceMotion: false) == .smooth(duration: motion.standard))
        #expect(
            motion.animation(.emphasized, reduceMotion: false)
                == .spring(duration: motion.emphasized, bounce: motion.emphasizedBounce))
        #expect(motion.animation(.canvas, reduceMotion: false) == .easeInOut(duration: motion.canvas))
    }
}
