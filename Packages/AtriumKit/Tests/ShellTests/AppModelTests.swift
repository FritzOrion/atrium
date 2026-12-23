import Core
import Foundation
import ModuleKit
import Testing

@testable import Shell

@MainActor
@Suite("App model")
struct AppModelTests {
    @Test("The first window gets the launch options")
    func launchOptions() {
        let launch = LaunchOptions(dayPhase: .evening, increaseContrast: true, module: "gallery", opensPalette: true)
        let app = Fixtures.app(launch: launch)
        #expect(app.phase == .evening)
        #expect(app.forcedAccessibility.increaseContrast)
        #expect(!app.forcedAccessibility.reduceTransparency)

        let first = Fixtures.window(in: app)
        #expect(first.selection == "gallery")
        #expect(first.isPaletteOpen)

        // Later windows open to the home module.
        let second = Fixtures.window(in: app)
        #expect(second.selection == "today")
        #expect(!second.isPaletteOpen)
    }

    @Test("A launch phase pins the clock, so screenshots show it as it is, not as a preview")
    func launchPhase() {
        let clock = TestClock(hour: 8)
        let app = Fixtures.app(launch: LaunchOptions(dayPhase: .night), clock: clock)
        #expect(app.clockPhase == .night)
        #expect(!app.isPreviewingDayPhase)
        clock.set(hour: 13)
        app.refreshClock()
        #expect(app.phase == .night)
        // Previews still work on top of it.
        app.previewDayPhase(.day)
        #expect(app.phase == .day)
    }

    @Test("A launch link opens a screen inside a module, as a launch request")
    func launchLink() throws {
        let window = Fixtures.window(launch: LaunchOptions(link: "atrium://journal/entry/7"))
        #expect(window.selection == "journal")
        let request = try #require(window.context(for: "journal").request)
        #expect(request.route.path == ["entry", "7"])
        #expect(request.origin == .launchArgument)
    }

    @Test(
        "Unknown launch modules and links leave the window at home",
        arguments: [
            LaunchOptions(module: "missing"), LaunchOptions(link: "atrium://missing"),
            LaunchOptions(link: "not a link"),
        ])
    func badLaunchOptions(launch: LaunchOptions) {
        let window = Fixtures.window(launch: launch)
        #expect(window.selection == "today")
        #expect(window.requests.isEmpty)
    }

    @Test("A window starts only once")
    func startsOnce() {
        let app = Fixtures.app(launch: LaunchOptions(module: "journal"))
        let window = Fixtures.window(in: app)
        window.select("email")
        window.start(with: WindowOpening(module: "news", opensPalette: true))
        #expect(window.selection == "email")
        #expect(!window.isPaletteOpen)
    }

    @Test("A module asked for with no window open shows in the next window, once")
    func nextWindow() {
        let app = Fixtures.app(launch: LaunchOptions(link: "atrium://journal"))
        app.showInNextWindow("email")
        let first = Fixtures.window(in: app)
        // The request beats the launch link.
        #expect(first.selection == "email")
        #expect(first.requests.isEmpty)
        let second = Fixtures.window(in: app)
        #expect(second.selection == "today")
    }

    @Test("Tracks the window used most recently, and forgets closed ones")
    func activeWindow() {
        let app = Fixtures.app()
        #expect(app.activeWindow == nil)
        let first = Fixtures.window(in: app)
        #expect(app.activeWindow === first)

        var second: WindowModel? = Fixtures.window(in: app)
        // Opening doesn't make a window the most recent; using it does.
        #expect(app.activeWindow === first)
        app.windowBecameActive(second!)
        #expect(app.activeWindow === second)

        second = nil
        #expect(app.activeWindow === first)
    }

    @Test("The clock sets the phase unless a preview overrides it")
    func clock() {
        let clock = TestClock(hour: 8)
        let app = Fixtures.app(clock: clock)
        #expect(app.phase == .morning)
        #expect(!app.isPreviewingDayPhase)

        clock.set(hour: 18)
        app.refreshClock()
        #expect(app.clockPhase == .evening)
        #expect(app.phase == .evening)

        app.previewDayPhase(.day)
        #expect(app.phase == .day)
        #expect(app.isPreviewingDayPhase)
        #expect(app.clockPhase == .evening)
    }

    @Test("Previewing the clock's own phase, or nothing, follows the clock")
    func previewClockPhase() {
        let app = Fixtures.app(clock: TestClock(hour: 22))
        app.previewDayPhase(.morning)
        #expect(app.phaseOverride == .morning)
        app.previewDayPhase(.night)
        #expect(app.phaseOverride == nil)
        app.previewDayPhase(.morning)
        app.previewDayPhase(nil)
        #expect(app.phaseOverride == nil)
    }

    @Test("A new schedule moves the clock phase at once")
    func schedule() throws {
        let app = Fixtures.app(clock: TestClock(hour: 10, minute: 30))
        #expect(app.clockPhase == .morning)
        app.schedule = try #require(DayPhase.Schedule(morning: 6 * 60, day: 10 * 60, evening: 18 * 60, night: 22 * 60))
        #expect(app.clockPhase == .day)
    }

    @Test("The clock starts once and stops")
    func clockLifecycle() {
        let app = Fixtures.app()
        #expect(!app.isClockRunning)
        app.startClock()
        app.startClock()
        #expect(app.isClockRunning)
        app.stopClock()
        #expect(!app.isClockRunning)
    }

    @Test("The running clock follows a time zone change")
    func timeZoneChange() async {
        let clock = TestClock(hour: 8)
        let app = Fixtures.app(clock: clock)
        app.startClock()
        defer { app.stopClock() }
        clock.set(hour: 23)
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        // The observer runs on the main queue; give it a moment.
        for _ in 0..<100 where app.clockPhase != .night {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(app.clockPhase == .night)
    }
}
