import Core
import DesignSystem
import ModuleKit
import Testing

@testable import DesignGallery

@Suite("Design gallery")
struct GalleryTests {
    @Test("atrium://gallery/<section> scrolls to that section", arguments: GalleryAnchor.allCases)
    func anchors(anchor: GalleryAnchor) {
        let request = RouteRequest(Route(.gallery, path: [anchor.rawValue]), origin: .external)
        #expect(GalleryView.anchor(for: request) == anchor)
    }

    @Test("Unknown or missing sections stay at the top")
    func noAnchor() {
        #expect(GalleryView.anchor(for: nil) == nil)
        #expect(GalleryView.anchor(for: RouteRequest(Route(.gallery), origin: .inApp)) == nil)
        #expect(GalleryView.anchor(for: RouteRequest(Route(.gallery, path: ["nope"]), origin: .inApp)) == nil)
    }

    @Test("A swatch names its palette and time of day once each")
    func swatchNames() {
        let dawn = PhaseSwatches.names(palette: "Dawn", phase: .morning)
        #expect(dawn.title == "Dawn · Morning")
        #expect(dawn.spoken == "Dawn palette, Morning")
        let day = PhaseSwatches.names(palette: "Day", phase: .day)
        #expect(day.title == "Day")
        #expect(day.spoken == "Day palette")
    }

    @Test("Every time of day has a palette with a name")
    func paletteNames() {
        for phase in DayPhase.allCases {
            #expect(!Theme.glassAndDepth.canvas.palette(for: phase).name.isEmpty)
        }
    }
}
