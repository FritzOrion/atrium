import Core
import SwiftUI

/// The dark time-of-day canvas behind every screen.
///
/// It's a static mesh gradient whose palette follows the time of day and eases over about two seconds.
/// Under Reduce Transparency it becomes the solid base color.
public struct AtriumCanvasBackground: View {
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumDayPhase) private var phase

    public init() {}

    public var body: some View {
        ZStack {
            if style.accessibility.reduceTransparency {
                style.theme.canvas.base.color
            } else {
                AtriumMeshCanvas(palette: style.theme.canvas.palette(for: phase))
            }
        }
        .animation(style.animation(.canvas), value: phase)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// One canvas palette drawn as a 3×3 mesh. The gallery uses it for swatches.
public struct AtriumMeshCanvas: View {
    public var palette: CanvasPalette

    public init(palette: CanvasPalette) {
        self.palette = palette
    }

    public var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: CanvasPalette.meshPoints,
            colors: palette.meshColors.map(\.color),
            background: palette.base.color,
            smoothsColors: true
        )
    }
}

extension View {
    /// Draws the canvas behind a navigation stack's screens. Apply it to the stack's root view.
    ///
    /// On iOS a stack paints an opaque background over anything behind it, so the canvas takes that
    /// background's place. On the Mac the window's canvas already shows through, except in a sheet, which is a
    /// window of its own: pass `inSheet` there.
    public func atriumNavigationCanvas(inSheet: Bool = false) -> some View {
        modifier(NavigationCanvas(inSheet: inSheet))
    }
}

private struct NavigationCanvas: ViewModifier {
    let inSheet: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        content.containerBackground(for: .navigation) { AtriumCanvasBackground() }
        #else
        if inSheet {
            content.background { AtriumCanvasBackground() }
        } else {
            content
        }
        #endif
    }
}
