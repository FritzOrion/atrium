import Core
import DesignSystem
import Foundation
import GRDB
import Observation
import Persistence

/// Syncs when it's time to (`SyncSchedule`), and holds what Settings › Sync, the kept texts and Today show (ADR 0024).
///
/// Making a model has no side effects: `start()` opens Atrium's database. Nothing here reads or writes the database on the
/// main thread.
@Observable
@MainActor
public final class SyncModel {
    /// How sync stands on this device.
    public enum Status: Equatable, Sendable {
        /// Atrium hasn't heard from the service since it opened, or since the owner asked it to try again.
        case checking
        /// This device is signed out of sync, so it asks nothing. What the owner changes waits.
        case signedOut(SignedOut)
        case upToDate
        /// This many items have changes to send.
        case sending(Int)
        case cantConnect
        /// The clocks are this far apart. It's positive if this device is ahead.
        case clockWrong(by: TimeInterval)
        case waitingForKey
        /// Something in Atrium or the service needs fixing, or someone tampered with the service.
        case failed
    }

    /// Where Atrium is on the screen.
    public enum Presence: Sendable {
        case front
        /// On the Mac, a window shows behind another app.
        case behind
        case away
    }

    /// What the last sync came to, or `nil` before the first one ends and while Atrium tries again.
    private var outcome: SyncOutcome?
    /// Whether this device has a key, or `nil` before Atrium has looked.
    private var hasKey: Bool?
    private var changes = LocalChanges.none
    /// When a sync last finished. The database has it only now and then (`SyncState.recordSync(at:in:)`).
    private(set) var lastSynced: Date?
    /// The kept texts, newest first, or `nil` until Atrium has read them.
    private(set) var kept: [KeptEntry]?
    /// Whether Atrium couldn't read the kept texts just now, so `kept` may miss some.
    private(set) var isKeptOutdated = false
    /// The kept texts that the owner has seen on this device.
    private var seen: Set<KeptKey> = []

    /// How this device signs in and out, or `nil` if its service takes anyone, as the sync test app's does.
    public let access: DeviceAccess?
    /// The screens for that, and the list of devices. It's there whenever `access` is.
    public let signIn: SignInModel?

    @ObservationIgnored let clock: SyncClock
    @ObservationIgnored private let open: @Sendable () async throws -> (SharedDatabase.Opened, Synchronizer)
    @ObservationIgnored private var schedule = SyncSchedule()
    @ObservationIgnored private var database: (any DatabaseWriter)?
    @ObservationIgnored private var mirror = SealedMirror([])
    @ObservationIgnored private var synchronizer: Synchronizer?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var watching: [Task<Void, Never>] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    /// Those who wait until the sync they asked for has ended.
    @ObservationIgnored private var waiting: [AsyncStream<Void>.Continuation] = []
    @ObservationIgnored private var readingKept: Task<Void, Never>?
    @ObservationIgnored private var shouldReadKeptAgain = false
    /// How far this device and the service were when Atrium last read the kept texts.
    @ObservationIgnored private var keptPosition: Position?
    /// The kept texts removed here. A reading that began before a removal would bring one back.
    @ObservationIgnored private var removed: Set<KeptKey> = []

    /// What else to do once a sync has ended well, because the service is there then. The app sets it (`AppModel`).
    @ObservationIgnored public var afterSync: (@MainActor () async -> Void)?

    /// How many syncs couldn't reach the service since Atrium opened. Only the sync test app's script asks.
    @ObservationIgnored package private(set) var failedConnections = 0

    /// What a demo does once the model has started (`demo(_:timeZone:)`).
    @ObservationIgnored var demoSteps: (@MainActor (SyncModel) async -> Void)?

    init(
        clock: SyncClock = .system, access: DeviceAccess? = nil, memory: SignInMemory = .inMemory(),
        unlockMethod: String = DeviceName.unlockMethod,
        open: @escaping @Sendable () async throws -> (SharedDatabase.Opened, Synchronizer)
    ) {
        self.clock = clock
        self.access = access
        signIn = access.map {
            SignInModel(access: $0, memory: memory, unlockMethod: unlockMethod, uptime: clock.uptime)
        }
        self.open = open
    }

    /// The app's model: `database` syncs with the owner's service at `host`, over HTTPS, once this device is signed in.
    public static func live(database: SharedDatabase, host: String) -> SyncModel? {
        guard let connection = ServiceConnection(host: host) else { return nil }
        let login = DeviceLogin(store: KeychainLoginStore(host: host))
        let access = DeviceAccess(connection: connection, login: login, passkeys: ApplePasskeys(), kind: .current)
        return SyncModel(
            database: database, service: SyncService(connection, login: login), access: access,
            memory: .stored(in: .standard, for: host))
    }

    /// The sync test app's model: `database` syncs through the service at a port of this Mac, which asks for no sign-in.
    package static func onThisMac(database: SharedDatabase, port: Int) -> SyncModel {
        // `App/SyncTest/Support/Info.plist` allows plain HTTP to this name and to nothing else.
        var address = URLComponents()
        (address.scheme, address.host, address.port) = ("http", "localhost", port)
        guard let url = address.url else { preconditionFailure("\(port) isn't a port") }
        return SyncModel(database: database, service: SyncService(onThisMac: url), access: nil)
    }

    private convenience init(
        database: SharedDatabase, service: SyncService, access: DeviceAccess?, memory: SignInMemory = .inMemory()
    ) {
        self.init(access: access, memory: memory) {
            let opened = try await database.open()
            return (
                opened,
                Synchronizer(database: opened.database, keys: opened.keys, mirror: opened.mirror, service: service)
            )
        }
    }

    isolated deinit {
        watching.forEach { $0.cancel() }
        timer?.cancel()
    }

    // MARK: - What to show

    public var status: Status {
        if hasKey != nil, let reason = access?.login.signedOut { return .signedOut(reason) }
        return switch (hasKey, outcome) {
        case (nil, _): .checking
        case (false, _), (true, .stopped(.noKey)): .waitingForKey
        case (true, .stopped(.cantConnect)): .cantConnect
        case (true, .stopped(.clockWrong(let difference))): .clockWrong(by: difference)
        case (true, .stopped(.failed)): .failed
        case (true, _) where changes.unsentCount > 0: .sending(changes.unsentCount)
        case (true, .done): .upToDate
        // It was signed out, and has just signed in again.
        case (true, nil), (true, .stopped(.signedOut)): .checking
        }
    }

    /// How many items have changes that the service doesn't have.
    var unsentCount: Int { changes.unsentCount }

    /// The changes that Atrium refused, until the owner has seen that.
    var refused: RefusedChanges? { changes.refused }

    /// The kept texts themselves, or `nil` until Atrium has read them. Only the sync test app's script asks.
    package var keptTexts: [String]? { kept?.map(\.text.text) }

    /// The kept texts that the owner hasn't seen on this device.
    var unseenKept: [KeptEntry] {
        (kept ?? []).filter { !seen.contains($0.id) }
    }

    // MARK: - Starting

    /// Opens Atrium's database and starts syncing. Only the first call opens it; later ones wait for it. After a failure,
    /// the next call tries again.
    public func start() async {
        if starting == nil {
            starting = Task { await load() }
        }
        await starting?.value
        if let demoSteps {
            self.demoSteps = nil
            await demoSteps(self)
        }
    }

    private func load() async {
        do {
            let (opened, synchronizer) = try await open()
            let state = try await opened.database.read(SyncState.read)
            lastSynced = lastSynced ?? state.lastSynced
            seen = KeptKey.set(from: state.seenKept)
            database = opened.database
            mirror = opened.mirror
            self.synchronizer = synchronizer
            if let access {
                await Self.read(access.login)
                note(isSignedOut: access.login.signedOut != nil)
            }
            note(hasKey: opened.keys.keyring != nil)
            watch(opened)
        } catch {
            // `EncryptionModel` opens the same database, and tells the owner what's wrong.
            Log.sync.error("Atrium's database didn't open, so nothing syncs")
            starting = nil
        }
    }

    /// Reads the login off the main thread. If that fails, the first sync tries again.
    @concurrent private static func read(_ login: DeviceLogin) async {
        _ = try? login.read()
    }

    private func watch(_ opened: SharedDatabase.Opened) {
        watching = [
            Task { [weak self] in
                for await hasKey in Observations({ opened.keys.keyring != nil }) {
                    self?.note(hasKey: hasKey)
                }
            },
            Task { [weak self] in
                do {
                    for try await changes in opened.mirror.localChanges(in: opened.database) {
                        self?.note(changes)
                    }
                } catch {
                    Log.sync.error("Atrium can't see what's left to send")
                }
            },
            Task { [weak self, access] in
                guard let access else { return }
                for await isSignedOut in Observations({ access.login.signedOut != nil }) {
                    self?.note(isSignedOut: isSignedOut)
                }
            },
        ]
    }

    // MARK: - What happens

    /// The key is here or not. A second key that arrives may open more of what the service has, so that asks for a sync too.
    private func note(hasKey: Bool) {
        self.hasKey = hasKey
        schedule.hasKey = hasKey
        if hasKey { schedule.ask(at: clock.uptime()) }
        plan()
    }

    /// The device signed in or out. What the owner changed meanwhile goes as soon as it's in.
    private func note(isSignedOut: Bool) {
        guard isSignedOut != schedule.isSignedOut else { return }
        schedule.isSignedOut = isSignedOut
        // The last sync says nothing about how it stands from here on.
        outcome = nil
        if !isSignedOut { schedule.ask(at: clock.uptime()) }
        plan()
        endWaiting()
    }

    private func note(_ new: LocalChanges) {
        // Changes are leaving, so there's a connection after all.
        if isSyncing, outcome == .stopped(.cantConnect), new.unsentCount < changes.unsentCount { outcome = nil }
        if let edit = new.latestEdit, changes.latestEdit.map({ $0 < edit }) ?? true {
            schedule.noteEdit(at: clock.uptime())
        } else if new.unsentCount == 0 {
            schedule.noteNothingUnsent()
        }
        changes = new
        plan()
    }

    /// Atrium came to the front, went behind another app, or left the screen.
    public func enter(_ presence: Presence) {
        schedule.enter(presence, at: clock.uptime())
        plan()
    }

    /// The owner's "Sync now", "Try now" or "Check the clock again".
    func syncNow() {
        outcome = nil
        schedule.ask(at: clock.uptime())
        plan()
    }

    /// Sends what's left, as Atrium leaves the screen of an iPhone or iPad. It returns once that sync has ended, or at once
    /// if everything was sent.
    public func syncBeforeSleep() async {
        guard let database, let count = try? await database.read(mirror.unsentCount), count > 0 else { return }
        await syncToTheEnd()
    }

    /// Syncs once while iOS lets Atrium refresh in the background.
    public func syncInBackground() async {
        await start()
        await syncToTheEnd()
    }

    /// Asks for a sync and waits until it has ended. It returns at once without a key or a sign-in, or when its task is
    /// cancelled because iOS gives Atrium no more time.
    func syncToTheEnd() async {
        guard schedule.canSync else { return }
        let (ended, end) = AsyncStream.makeStream(of: Void.self)
        waiting.append(end)
        schedule.ask(at: clock.uptime())
        plan()
        for await _ in ended {}
    }

    // MARK: - Syncing

    /// Wakes when it's time for the next sync. Whatever changes the schedule calls this.
    private func plan() {
        timer?.cancel()
        timer = nil
        guard !isSyncing, synchronizer != nil, let next = schedule.next else { return }
        timer = Task { [weak self, clock] in
            try? await clock.sleep(next)
            guard !Task.isCancelled else { return }
            self?.beginSync()
        }
    }

    /// The sync has a task of its own, because the timer's is cancelled when the schedule changes.
    private func beginSync() {
        guard let synchronizer, !isSyncing else { return }
        isSyncing = true
        timer = nil
        schedule.begin()
        Task { await sync(with: synchronizer) }
    }

    private func sync(with synchronizer: Synchronizer) async {
        let outcome = await synchronizer.sync()
        isSyncing = false
        schedule.end(at: clock.uptime(), with: outcome)
        self.outcome = outcome
        if outcome == .done { lastSynced = clock.now() }
        if outcome == .stopped(.cantConnect) { failedConnections += 1 }
        plan()
        endWaiting()
        if outcome == .done {
            await readKeptIfNeeded()
            await signIn?.syncEnded()
            await afterSync?()
        }
    }

    /// Lets go of those who wait for a sync, unless one is still to begin.
    private func endWaiting() {
        guard !schedule.isAsked else { return }
        waiting.forEach { $0.finish() }
        waiting = []
    }

    // MARK: - Refused changes

    /// "OK, I've seen it".
    func acknowledgeRefused() async {
        do {
            try await database?.write { try RefusedChanges.acknowledge(in: $0) }
        } catch {
            Log.sync.error("Atrium couldn't save that the owner saw what it refused")
        }
    }

    // MARK: - Kept texts

    /// Reads the kept texts because their screen opened. What the items hold now shows at once, even without a connection.
    func openKept() async {
        await start()
        if let kept, let entries = try? await entries(for: kept.map(\.text)) { self.kept = entries }
        await readKept()
    }

    /// The owner has the list in front of them.
    func sawKept() async {
        guard !unseenKept.isEmpty, let kept else { return }
        seen = Set(kept.map(\.id))
        // It has a task of its own, because the screen cancels the caller's once nothing is unseen.
        await Task { [database, seen] in
            do {
                try await database?.write { try SyncState.remember(seenKept: KeptKey.text(for: seen), in: $0) }
            } catch {
                Log.sync.error("Atrium couldn't save which kept texts the owner has seen")
            }
        }.value
    }

    /// Removes a kept text for good, on every device.
    func remove(_ entry: KeptEntry) async throws(SyncProblem) {
        guard let synchronizer else { throw .failed }
        try await synchronizer.remove(entry.text)
        removed.insert(entry.id)
        kept?.removeAll { $0.id == entry.id }
    }

    /// Reads the kept texts if a sync brought or sent something since the last reading, because that's when the service may
    /// have kept another. The first sync after Atrium opens counts as one.
    private func readKeptIfNeeded() async {
        guard schedule.presence != .away, let database, let position = try? await database.read(Position.init),
            position != keptPosition
        else { return }
        await readKept()
    }

    /// Reads the kept texts, one reading at a time. Asking during one makes it read again.
    private func readKept() async {
        shouldReadKeptAgain = true
        if let readingKept { return await readingKept.value }
        let task = Task {
            while shouldReadKeptAgain {
                shouldReadKeptAgain = false
                await readKeptOnce()
            }
            readingKept = nil
        }
        readingKept = task
        await task.value
    }

    private func readKeptOnce() async {
        guard let synchronizer, let database else { return }
        do {
            let position = try await database.read(Position.init)
            let entries = try await entries(for: synchronizer.keptTexts())
            kept = entries.filter { !removed.contains($0.id) }
            keptPosition = position
            isKeptOutdated = false
        } catch {
            isKeptOutdated = true
        }
    }

    /// The texts that aren't where they were written any more, with what's there now, newest first.
    private func entries(for texts: [KeptText]) async throws -> [KeptEntry] {
        guard let database else { return [] }
        return try await database.read { [mirror] db in
            try texts.sorted { $0.writtenAt > $1.writtenAt }
                .map { KeptEntry(text: $0, item: try mirror.now($0.key.column, of: $0.item, in: db)) }
                .filter { !$0.isStillThere }
        }
    }
}

/// How far this device has read the service's changes, and the latest one it sent or read.
private struct Position: Equatable, Sendable {
    let mark: String
    let cursor: Int

    init(_ db: Database) throws {
        let state = try SyncState.read(from: db)
        (mark, cursor) = (state.mark, state.cursor)
    }
}

/// The time, as `SyncModel` needs it. Tests and demos make it up.
struct SyncClock: Sendable {
    /// The date and time that the owner sees.
    let now: @Sendable () -> Date
    /// A clock that only goes forward.
    let uptime: @Sendable () -> ContinuousClock.Instant
    /// Sleeps until `uptime` gets there, or its task is cancelled.
    let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void

    static let system = SyncClock(
        now: { Date() }, uptime: { ContinuousClock.now }, sleep: { try await ContinuousClock().sleep(until: $0) })
}
