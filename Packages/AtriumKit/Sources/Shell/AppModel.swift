import Core
import DesignSystem
import Encryption
import Foundation
import ModuleKit
import Observation

/// State shared by every Atrium window: the modules, the owner, the clock, the time-of-day preview and encryption.
///
/// What a window shows lives in its own `WindowModel`, so two windows can show different modules
/// (PLAN.md §4.4, "multiple windows"). The shell knows modules only through `ModuleRegistry`, so adding
/// a module never changes this type.
@Observable
@MainActor
public final class AppModel {
    public let registry: ModuleRegistry
    public let owner: OwnerConfig
    public let launch: LaunchOptions
    /// The key and the recovery code (ADR 0018), or `nil` where nothing needs them, such as most tests.
    public let encryption: EncryptionModel?

    /// A time of day chosen for preview, or `nil` to follow the clock.
    public private(set) var phaseOverride: DayPhase?
    /// The time of day by the clock. A `-AtriumDayPhase` launch argument pins it, so screenshots show that
    /// time of day as it really looks, not as a preview.
    public private(set) var clockPhase: DayPhase
    /// When each time of day starts. Changing it updates the clock phase at once.
    public var schedule: DayPhase.Schedule {
        didSet { isClockRunning ? restartClock() : refreshClock() }
    }

    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let calendar: @MainActor () -> Calendar
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var timeChangeObservers: [any NSObjectProtocol] = []

    @ObservationIgnored private var recentWindows: [WeakWindow] = []
    @ObservationIgnored private var hasOpenedWindow = false
    @ObservationIgnored private var nextWindowModule: ModuleID?

    /// `now` and `calendar` are read each time the clock updates; tests pass fixed ones. The calendar
    /// should follow the system's time zone (`.autoupdatingCurrent`), so travel and daylight saving work.
    public init(
        registry: ModuleRegistry,
        owner: OwnerConfig = .generic,
        launch: LaunchOptions = .none,
        encryption: EncryptionModel? = nil,
        schedule: DayPhase.Schedule = .standard,
        now: @escaping @MainActor () -> Date = { .now },
        calendar: @escaping @MainActor () -> Calendar = { .autoupdatingCurrent }
    ) {
        self.registry = registry
        self.owner = owner
        self.launch = launch
        self.encryption = encryption
        self.schedule = schedule
        self.now = now
        self.calendar = calendar
        self.clockPhase = launch.dayPhase ?? DayPhase.at(now(), calendar: calendar(), schedule: schedule)
    }

    /// The time of day the design shows.
    public var phase: DayPhase { phaseOverride ?? clockPhase }

    /// Whether a time of day other than the clock's is being previewed.
    public var isPreviewingDayPhase: Bool { phaseOverride != nil }

    /// Previews a time of day. Choosing the clock's own phase, or `nil`, goes back to following the clock,
    /// so a preview never sticks once it matches the clock.
    public func previewDayPhase(_ phase: DayPhase?) {
        phaseOverride = phase == clockPhase ? nil : phase
    }

    /// Accessibility settings forced on by launch arguments, for screenshots.
    public var forcedAccessibility: AtriumAccessibility {
        AtriumAccessibility(
            reduceTransparency: launch.reduceTransparency,
            increaseContrast: launch.increaseContrast,
            reduceMotion: launch.reduceMotion
        )
    }

    /// The module behind the Assistant button, if this build has one.
    public var assistant: ModuleDescriptor? { registry.assistant }

    /// What Atrium needs the owner to know, such as "Waiting for your key". Today shows them at the top.
    public var notices: [AtriumNotice] {
        guard let encryption, let notice = encryption.notice else { return [] }
        return [
            AtriumNotice(
                id: "encryption.\(notice.rawValue)",
                title: notice.title,
                message: notice.message,
                systemImage: notice.systemImage,
                kind: notice.kind,
                actionTitle: notice.actionTitle,
                action: { Task { await encryption.act(on: notice) } }
            )
        ]
    }

    // MARK: Windows

    /// The open window used most recently. The menu bar and the Mac's Settings window act on it.
    var activeWindow: WindowModel? {
        recentWindows.lazy.compactMap(\.model).first
    }

    /// Notes a window that opened. It counts as the most recent once the owner uses it.
    func windowOpened(_ window: WindowModel) {
        recentWindows.removeAll { $0.model == nil }
        if !recentWindows.contains(where: { $0.model === window }) {
            recentWindows.append(WeakWindow(model: window))
        }
    }

    /// Notes that the owner is using `window`.
    func windowBecameActive(_ window: WindowModel) {
        recentWindows.removeAll { $0.model == nil || $0.model === window }
        recentWindows.insert(WeakWindow(model: window), at: 0)
    }

    /// Asks the next window that opens to show `module` first, for when no window is open.
    func showInNextWindow(_ module: ModuleID?) {
        nextWindowModule = module
    }

    /// What a new window shows first: the launch arguments for the first window, then any module asked
    /// for with `showInNextWindow(_:)`. Each is handed out once.
    func takeOpening() -> WindowOpening {
        var opening = WindowOpening()
        if !hasOpenedWindow {
            hasOpenedWindow = true
            opening.module = launch.module.map(ModuleID.init(rawValue:))
            opening.link = launch.link.flatMap(URL.init(string:))
            opening.opensPalette = launch.opensPalette
            opening.runsTour = launch.runsTour
        }
        if let module = nextWindowModule {
            opening.module = module
            opening.link = nil
            nextWindowModule = nil
        }
        return opening
    }

    // MARK: Clock

    /// Updates the clock phase now.
    public func refreshClock() {
        clockPhase = launch.dayPhase ?? DayPhase.at(now(), calendar: calendar(), schedule: schedule)
    }

    /// Keeps the clock phase current: it wakes when the phase changes, and at once when the time zone or
    /// the system clock changes. Calling it again does nothing.
    public func startClock() {
        guard !isClockRunning else { return }
        restartClock()
        let center = NotificationCenter.default
        timeChangeObservers = [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restartClock() }
            }
        }
    }

    public func stopClock() {
        clockTask?.cancel()
        clockTask = nil
        timeChangeObservers.forEach(NotificationCenter.default.removeObserver)
        timeChangeObservers = []
    }

    /// Whether `startClock()` is keeping the phase current.
    public var isClockRunning: Bool { clockTask != nil }

    private func restartClock() {
        clockTask?.cancel()
        refreshClock()
        clockTask = Task { [weak self] in
            while !Task.isCancelled, let delay = self?.secondsUntilNextChange() {
                try? await Task.sleep(for: .seconds(delay))
                self?.refreshClock()
            }
        }
    }

    /// A moment past the next phase change, and never less than a second.
    private func secondsUntilNextChange() -> Double {
        let date = now()
        let next = DayPhase.nextChange(after: date, calendar: calendar(), schedule: schedule)
        return max(1, next.timeIntervalSince(date) + 0.5)
    }
}

/// What a new window shows first.
struct WindowOpening: Equatable {
    var module: ModuleID?
    /// An `atrium://` link, from a launch argument.
    var link: URL?
    var opensPalette = false
    /// Runs the smoothness tour, from a launch argument.
    var runsTour = false
}

private struct WeakWindow {
    weak var model: WindowModel?
}
