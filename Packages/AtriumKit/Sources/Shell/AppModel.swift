import Core
import DesignSystem
import Encryption
import Foundation
import ModuleKit
import Observation
import SwiftUI
import Sync

/// State shared by every Atrium window: the modules, the owner, the clock, the time-of-day preview, encryption and sync.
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
    /// Sync (ADR 0024), or `nil` if this build has no address to sync with.
    public let sync: SyncModel?

    /// A time of day chosen for preview, or `nil` to follow the clock.
    public private(set) var phaseOverride: DayPhase?
    /// The time of day by the clock. A `-AtriumDayPhase` launch argument pins it, so screenshots show that
    /// time of day as it really looks, not as a preview.
    public private(set) var clockPhase: DayPhase
    /// When each time of day starts. Changing it updates the clock phase at once.
    public var schedule: DayPhase.Schedule {
        didSet { isClockRunning ? restartClock() : refreshClock() }
    }

    #if os(macOS)
    /// The tab that the Settings window shows.
    var settingsTab = SettingsTab.appearance
    /// Whether the system says that a window shows. On the Mac that's so behind another app too.
    @ObservationIgnored private var isOnScreen = false
    @ObservationIgnored private var activationObservers: [any NSObjectProtocol] = []
    #endif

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
        sync: SyncModel? = nil,
        schedule: DayPhase.Schedule = .standard,
        now: @escaping @MainActor () -> Date = { .now },
        calendar: @escaping @MainActor () -> Calendar = { .autoupdatingCurrent }
    ) {
        self.registry = registry
        self.owner = owner
        self.launch = launch
        self.encryption = encryption
        self.sync = sync
        self.schedule = schedule
        self.now = now
        self.calendar = calendar
        self.clockPhase = launch.dayPhase ?? DayPhase.at(now(), calendar: calendar(), schedule: schedule)
        // Neither knows the other, and the locked copy of the keys goes where sync goes.
        sync?.afterSync = { [weak encryption] in await encryption?.syncEnded() }
        sync?.signIn?.whenIn = { [weak encryption] in await encryption?.signedIn() }
        // Both use one database. If it didn't open, neither started.
        encryption?.afterRetry = { [weak sync] in await sync?.start() }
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

    /// What encryption needs the owner to know, such as "Waiting for your key". A window adds what sync does
    /// (`WindowModel.notices`), because those notices open Settings over it.
    var notices: [AtriumNotice] {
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
            opening.settings = SyncDemo(launchValue: launch.sync)?.pages
        }
        if let module = nextWindowModule {
            opening.module = module
            opening.link = nil
            nextWindowModule = nil
        }
        return opening
    }

    // MARK: Sync

    /// Opens Atrium's database, reads the keys and starts syncing.
    func startData() async {
        await encryption?.start()
        // With the key read first, sync never says that it waits for one that's here.
        await sync?.start()
    }

    /// Tells sync where Atrium is on the screen: whether any window shows (`phase`), and on the Mac whether another app is
    /// in front of it.
    public func scenePhaseChanged(to phase: ScenePhase) {
        #if os(macOS)
        isOnScreen = phase == .active
        if activationObservers.isEmpty {
            let changes = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification]
            activationObservers = changes.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updatePresence() }
                }
            }
        }
        updatePresence()
        #else
        switch phase {
        case .active:
            sync?.enter(.front)
        case .background:
            sync?.enter(.away)
            leaveScreen()
        // Control Center, a call or the app switcher covers Atrium for a moment.
        case .inactive: break
        @unknown default: break
        }
        #endif
    }

    #if os(macOS)
    private func updatePresence() {
        sync?.enter(!isOnScreen ? .away : NSApp?.isActive == true ? .front : .behind)
    }
    #endif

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
    /// Settings with these pages of sync open, from a launch argument.
    var settings: [SyncPage]?
}

private struct WeakWindow {
    weak var model: WindowModel?
}
