import Foundation
import Persistence
import Sealing
import Synchronization
import Testing

@testable import Sync

/// Time that goes on only when a test says so. Nothing sleeps for real.
final class MadeUpTime: Sendable {
    private struct Sleeper {
        let until: Double
        let wake: CheckedContinuation<Void, any Error>
    }

    private struct State {
        /// Seconds since the test began.
        var now = 0.0
        var sleepers: [UUID: Sleeper] = [:]
    }

    private let state = Mutex(State())
    private let start = ContinuousClock.now

    var now: Double { state.withLock { $0.now } }

    /// In how many seconds the next sleeper wakes, or `nil` if nobody sleeps.
    var nextWake: Double? {
        state.withLock { state in
            // Rounded, because a tenth of a second isn't exact.
            state.sleepers.values.map { (($0.until - state.now) * 1000).rounded() / 1000 }.min()
        }
    }

    func clock(date: @escaping @Sendable () -> Date) -> SyncClock {
        SyncClock(
            now: date, uptime: { [self] in start + .seconds(now) },
            sleep: { [self] in try await sleep(until: ($0 - start) / .seconds(1)) })
    }

    /// Lets time go on, and wakes whoever slept until then.
    func wait(_ seconds: Double) {
        let woken = state.withLock { state in
            state.now += seconds
            let due = state.sleepers.filter { $0.value.until <= state.now + 0.000_1 }
            due.keys.forEach { state.sleepers[$0] = nil }
            return due.values
        }
        woken.forEach { $0.wake.resume() }
    }

    private func sleep(until: Double) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let isDue = state.withLock { state in
                    if until > state.now + 0.000_1 { state.sleepers[id] = Sleeper(until: until, wake: wake) }
                    return state.sleepers[id] == nil
                }
                if isDue { wake.resume() }
                // It may have been cancelled just before it was listed.
                if Task.isCancelled { cancel(id) }
            }
        } onCancel: {
            cancel(id)
        }
    }

    private func cancel(_ id: UUID) {
        state.withLock { $0.sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
    }
}

/// Waits until something is true, which it becomes as soon as other tasks have run. After ten seconds the test fails.
@MainActor
func until(
    _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: () async throws -> Bool
) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while try await !isTrue() {
        guard ContinuousClock.now < deadline else {
            Issue.record("It never happened: \(what)", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        await Task.yield()
    }
}

/// A device with the model its screens show, a stand-in for the service, and made-up time.
@MainActor
final class ModelFixture {
    let world = World()
    let device: Device
    let time = MadeUpTime()
    let service: MadeUpService
    private(set) var model: SyncModel
    /// What Atrium remembers about signing in, also after it starts again.
    let memory: SignInMemory
    private let log = RequestLog()

    private final class RequestLog: Sendable {
        let requests = Mutex<[(path: String, kind: Device.Request.Kind?, at: Double)]>([])
    }

    /// - Parameter kind: What the device signs in as. If it's `nil`, the service takes anyone.
    init(hasKey: Bool = true, signingInAs kind: DeviceKind? = nil, memory: SignInMemory.State = .init()) throws {
        self.memory = .inMemory(memory)
        device = try world.device(hasKey: hasKey, signingInAs: kind)
        service = MadeUpService(now: world.time)
        model = SyncModel { throw CancellationError() }
        let note = { @Sendable [log, time] (request: Device.Request) in
            log.requests.withLock { $0.append((request.path, request.kind, time.now)) }
        }
        if kind == nil {
            device.onRequest { [service] request, _ in
                note(request)
                return try await service.service.post(request.path, request.body)
            }
        } else {
            device.onLine { [service] path, body, _ in
                note(Device.Request(path: path, body: body))
                return try await service.reply(to: path, body)
            }
        }
        model = makeModel()
    }

    /// Another model for the same database, as if Atrium had started again.
    private func makeModel() -> SyncModel {
        let opened = SharedDatabase.Opened(database: device.database, keys: device.keys, mirror: device.mirror)
        let access = device.kind.map { _ in device.access }
        return SyncModel(clock: time.clock { [device] in device.time }, access: access, memory: memory) { [device] in
            (opened, device.makeSynchronizer())
        }
    }

    /// When each sync asked for its page, in seconds since the test began.
    var syncs: [Double] {
        log.requests.withLock { $0.filter { $0.kind == .page }.map(\.at) }
    }

    /// How many requests went out, of any kind.
    var requestCount: Int { log.requests.withLock { $0.count } }

    func count(of kind: Device.Request.Kind) -> Int {
        log.requests.withLock { $0.count { $0.kind == kind } }
    }

    func count(at path: String) -> Int {
        log.requests.withLock { $0.count { $0.path == path } }
    }

    /// Counts a request that a test answers itself.
    nonisolated func note(_ path: String) {
        log.requests.withLock { $0.append((path, nil, time.now)) }
    }

    /// Starts Atrium in front of the owner, and waits until the first sync has ended.
    func start(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await model.start()
        model.enter(.front)
        try await quiet(sourceLocation: sourceLocation)
    }

    /// Closes Atrium and opens it again.
    func startAgain() async throws {
        try await restart()
        try await quiet()
    }

    /// The same, without waiting for a sync, which may never come.
    func restart() async throws {
        device.forgetLogin()
        model = makeModel()
        await model.start()
        model.enter(.front)
    }

    /// Waits until the model sleeps, so no sync is running or due.
    func quiet(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await until("the model sleeps", sourceLocation: sourceLocation) { time.nextWake.map { $0 > 0 } ?? false }
    }

    /// Waits until the model sleeps for this many seconds. Nothing can go out before that.
    func sleeps(_ seconds: Double, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await until("the model sleeps for \(seconds) seconds", sourceLocation: sourceLocation) {
            time.nextWake == seconds
        }
    }

    /// Lets time go on. If that wakes the model, it waits until the model sleeps again.
    func wait(_ seconds: Double, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await quiet(sourceLocation: sourceLocation)
        world.wait(seconds)
        service.set { [now = world.time] in $0.now = now }
        time.wait(seconds)
        try await quiet(sourceLocation: sourceLocation)
    }

    /// Saves a new note, and waits until the model knows.
    @discardableResult
    func addNote(_ title: String, _ body: String = "b") async throws -> SyncedItem {
        let before = model.unsentCount
        let note = try await device.add("notes", ["title": title, "body": body])
        try await until("the model hears of the note") { model.unsentCount == before + 1 }
        return note
    }

    /// A text as the service sends it, written by the owner on another device unless `key` is someone else's.
    func field(
        _ column: String, _ text: String, of item: SyncedItem, at date: Date? = nil, by key: ContentKey? = nil
    ) throws -> MadeUpService.Field {
        try MadeUpService.Field(column, text, of: item, at: date ?? world.time, key: key ?? world.key)
    }
}
