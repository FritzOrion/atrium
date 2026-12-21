import Core
import ModuleKit
import Testing

@testable import Shell

@MainActor
@Suite("Smoothness tour")
struct SmoothnessTourTests {
    /// What the window showed at each pause.
    final class Recorder {
        var modules: [ModuleID] = []
        var phases: Set<DayPhase> = []
        var palettePauses = 0
        var scrolls: [ModuleID] = []
        var finished = false
    }

    private func tour(recording recorder: Recorder, in window: WindowModel) -> SmoothnessTour {
        var tour = SmoothnessTour()
        tour.pause = { _ in
            recorder.modules.append(window.selection)
            recorder.phases.insert(window.app.phase)
            if window.isPaletteOpen { recorder.palettePauses += 1 }
        }
        tour.scroll = { recorder.scrolls.append($0.selection) }
        tour.finish = { recorder.finished = true }
        return tour
    }

    @Test("Shows every module but the Assistant, each time of day and the palette")
    func visits() async {
        let window = Fixtures.window()
        let recorder = Recorder()
        await tour(recording: recorder, in: window).run(in: window)

        let expected = window.registry.sidebarModules.map(\.id).filter { $0 != .assistant }
        #expect(Set(recorder.modules).isSuperset(of: expected))
        #expect(!recorder.modules.contains(.assistant))
        #expect(recorder.phases == Set(DayPhase.allCases))
        #expect(recorder.palettePauses == 3)
        #expect(recorder.scrolls == [.today, .gallery])
        #expect(recorder.finished)
    }

    @Test("Ends where it started: on Today, with ⌘K closed and the clock's time of day")
    func endsClean() async {
        let window = Fixtures.window()
        await tour(recording: Recorder(), in: window).run(in: window)
        #expect(window.selection == .today)
        #expect(!window.isPaletteOpen)
        #expect(!window.app.isPreviewingDayPhase)
    }

    @Test("Only a launch argument starts it, and only in the first window")
    func startsFromLaunch() {
        let app = Fixtures.app(launch: LaunchOptions(runsTour: true))
        #expect(app.takeOpening().runsTour)
        #expect(!app.takeOpening().runsTour)
        #expect(!Fixtures.app().takeOpening().runsTour)
    }
}
