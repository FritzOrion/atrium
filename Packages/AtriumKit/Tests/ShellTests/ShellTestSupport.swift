import Core
import DesignSystem
import Foundation
import ModuleKit
import SwiftUI
import Testing

@testable import Shell

/// A stand-in module that can also add its own palette commands.
@MainActor
struct FakeModule: AtriumModule {
    let descriptor: ModuleDescriptor
    var commands: @MainActor (ModuleContext) -> [PaletteCommand] = { _ in [] }

    init(
        _ id: ModuleID,
        title: String? = nil,
        group: SidebarGroup = .plan,
        order: Int = 0,
        placement: PhonePlacement = .library,
        visibility: ModuleVisibility = .sidebar,
        summary: String = "A test module.",
        commands: @escaping @MainActor (ModuleContext) -> [PaletteCommand] = { _ in [] }
    ) {
        descriptor = ModuleDescriptor(
            id: id,
            title: title ?? id.rawValue.capitalized,
            systemImage: "square",
            accent: .neutral,
            group: group,
            order: order,
            phonePlacement: placement,
            visibility: visibility,
            summary: summary
        )
        self.commands = commands
    }

    func rootView(context: ModuleContext) -> AnyView { AnyView(Text(descriptor.title)) }

    func paletteCommands(context: ModuleContext) -> [PaletteCommand] { commands(context) }
}

/// A clock the tests move by hand, on a calendar in UTC so results never depend on the machine.
@MainActor
final class TestClock {
    var now: Date
    let calendar: Calendar

    init(hour: Int, minute: Int = 0) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        self.calendar = calendar
        self.now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: hour, minute: minute))!
    }

    func set(hour: Int, minute: Int = 0) {
        now = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
    }
}

@MainActor
enum Fixtures {
    /// A small app: a home tab, an Assistant, two inbox modules, a library module and a palette-only tool.
    static func registry() -> ModuleRegistry {
        do {
            return try ModuleRegistry(validating: modules)
        } catch {
            fatalError("The test modules are invalid: \(error)")
        }
    }

    /// The app model on the fixture registry, at 08:00 unless a clock is given.
    static func app(launch: LaunchOptions = .none, clock: TestClock = TestClock(hour: 8)) -> AppModel {
        AppModel(registry: registry(), launch: launch, now: { clock.now }, calendar: { clock.calendar })
    }

    /// A window of `app` that has opened, as `RootView` opens it.
    static func window(in app: AppModel) -> WindowModel {
        let window = WindowModel(app: app)
        app.windowOpened(window)
        window.start(with: app.takeOpening())
        return window
    }

    /// A window in a fresh app.
    static func window(launch: LaunchOptions = .none) -> WindowModel {
        window(in: app(launch: launch))
    }

    private static var modules: [any AtriumModule] {
        [
            FakeModule("today", title: "Today", group: .main, placement: .tab),
            FakeModule("assistant", title: "Assistant", group: .main, order: 1, placement: .assistant),
            FakeModule("journal", title: "Journal", group: .reflect, summary: "Write and reflect."),
            FakeModule("email", title: "Email", group: .inbox, placement: .inbox),
            FakeModule("news", title: "News", group: .inbox, order: 1, placement: .inbox),
            FakeModule("gallery", title: "Design Gallery", group: .tools, visibility: .paletteOnly),
        ]
    }
}
