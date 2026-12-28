import Core
import Foundation
import GRDB
import Persistence
import Sealing

/// Keeps this device's database in step with the owner's other devices, through the sync service (ADR 0024).
///
/// It syncs only when it's asked to, one sync at a time. There must be one for each database.
public actor Synchronizer {
    private let database: any DatabaseWriter
    private let keys: SealingKeys
    private let mirror: SealedMirror
    private let service: SyncService
    private let pageLimit: Int
    private let now: @Sendable () -> Date

    /// The last sync that was asked for, which may have ended.
    private var latest: Task<SyncOutcome, Never>?
    /// The sync that hasn't begun yet, if there is one.
    private var waiting: Task<SyncOutcome, Never>?
    /// Whether rows that wait to be opened may open now, because of what a sync brought.
    private var mayOpenRows = false

    /// - Parameters:
    ///   - database: The database that `AtriumDatabase.open(at:keys:migrator:mirror:)` returned, opened with `keys` and
    ///     `mirror`.
    ///   - url: The address of the sync service, up to `v1`.
    public init(database: any DatabaseWriter, keys: SealingKeys, mirror: SealedMirror, url: URL) {
        self.init(database: database, keys: keys, mirror: mirror, service: SyncService(url: url))
    }

    init(
        database: any DatabaseWriter, keys: SealingKeys, mirror: SealedMirror, service: SyncService,
        pageLimit: Int = 200, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.database = database
        self.keys = keys
        self.mirror = mirror
        self.service = service
        self.pageLimit = pageLimit
        self.now = now
    }

    // MARK: - Syncing

    /// Syncs. If a sync is under way, this one starts once it ends, because that one may have missed the owner's last
    /// change. Everyone who asks meanwhile shares it.
    public func sync() async -> SyncOutcome {
        if let waiting { return await waiting.value }
        let previous = latest
        let next = Task {
            _ = await previous?.value
            waiting = nil
            return await syncOnce()
        }
        latest = next
        waiting = next
        return await next.value
    }

    private func syncOnce() async -> SyncOutcome {
        guard let keyring = keys.keyring else { return .stopped(.noKey) }
        var conversation = Conversation(
            database: database, mirror: mirror, keyring: keyring, service: service, pageLimit: pageLimit, now: now)
        var outcome = SyncOutcome.done
        do {
            try await conversation.run()
            let date = now()
            try await database.write { try SyncState.recordSync(at: date, in: $0) }
        } catch let problem as SyncProblem {
            outcome = .stopped(problem)
        } catch {
            logFailure(error)
            outcome = .stopped(.failed)
        }
        mayOpenRows = mayOpenRows || conversation.hasTakenItems
        await openWaitingRows()
        return outcome
    }

    /// Opens the rows that waited for something this or an earlier sync brought, such as a task whose list came after it.
    private func openWaitingRows() async {
        guard mayOpenRows else { return }
        do {
            try await mirror.openWaitingRows(in: database)
            mayOpenRows = false
        } catch {
            logFailure(error)
        }
    }

    // MARK: - Kept texts

    /// Every text the service kept for the owner, in no useful order.
    public func keptTexts() async throws(SyncProblem) -> [KeptText] {
        guard let keyring = keys.keyring else { throw .noKey }
        var texts: [KeptText] = []
        var pages = 0
        var since: KeptKey?
        repeat {
            let reply = try await ask(.page(since: since))
            pages += 1
            guard let page = try? JSONDecoder().decode(KeptPage.self, from: reply), pages < 2_000,
                !page.more || page.cursor != since
            else {
                Log.sync.error("The sync service broke the contract for kept texts")
                throw .failed
            }
            texts += page.kept.compactMap { KeptText($0, tables: mirror.tables, keyring: keyring) }
            since = page.more ? page.cursor : nil
        } while since != nil
        return texts
    }

    /// Removes a kept text from the service for good.
    public func remove(_ text: KeptText) async throws(SyncProblem) {
        _ = try await ask(.remove(text.key))
    }

    private func ask(_ request: KeptRequest) async throws(SyncProblem) -> Data {
        guard let body = try? JSONEncoder.forService.encode(request) else { throw .failed }
        return try await service.post("v1/kept", body)
    }

    /// Only SQLite's code is safe to log. Its message can quote a value.
    private func logFailure(_ error: any Error) {
        let code = (error as? DatabaseError)?.extendedResultCode.rawValue ?? 0
        Log.sync.error("Syncing failed: \(code, privacy: .public)")
    }
}
