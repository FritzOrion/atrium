import Core
import SwiftUI

/// The dark time-of-day canvas behind every screen.
///
/// It's a static mesh gradient whose palette follows the time of day and eases over about two seconds.
/// Under Reduce Transparency it becomes the solid base color.
public struct HQCanvasBackground: View {
    @Environment(\.hqStyle) private var style
    @Environment(\.hqDayPhase) private var phase

    public init() {}

    public var body: some View {
        ZStack {
            if style.accessibility.reduceTransparency {
                style.theme.canvas.base.color
            } else {
                HQMeshCanvas(palette: style.theme.canvas.palette(for: phase))
            }
        }
        .animation(style.animation(.canvas), value: phase)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// One canvas palette drawn as a 3×3 mesh. The gallery uses it for swatches.
public struct HQMeshCanvas: View {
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
