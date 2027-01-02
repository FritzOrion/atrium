import Foundation
import GRDB
import SQLiteData
import Sealing
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// The owner's devices, the service between them, and the time.
final class World: Sendable {
    private let localService = LocalService.current
    let key: ContentKey
    /// The owner's iCloud Keychain, which brings their passkey to each device.
    let passkeys = MadeUpPasskeys()
    private let clock = Mutex(Date(timeIntervalSince1970: 1_798_000_000))
    private let serviceSkewLock = Mutex<TimeInterval>(0)

    init(key: ContentKey = .generate()) {
        self.key = key
    }

    /// The service. A test that needs it has the trait `.usesService`.
    var service: LocalService {
        guard let localService else { preconditionFailure("This test doesn't say `.usesService`") }
        return localService
    }

    /// The right time. It only moves when a test moves it.
    var time: Date {
        clock.withLock { $0 }
    }

    /// How far ahead of the right time the service's clock is.
    var serviceSkew: TimeInterval {
        get { serviceSkewLock.withLock { $0 } }
        set { serviceSkewLock.withLock { $0 = newValue } }
    }

    func wait(_ seconds: TimeInterval) {
        clock.withLock { $0 += seconds }
    }

    func device(
        hasKey: Bool = true, skew: TimeInterval = 0, mirror: SealedMirror = TestSchema.newer,
        migrator: DatabaseMigrator? = nil, file: URL? = nil, signingInAs kind: DeviceKind? = nil
    ) throws -> Device {
        let keys = SealingKeys(hasKey ? Keyring(current: key) : nil)
        return try Device(
            in: self, keys: keys, skew: skew, mirror: mirror, migrator: migrator, file: file, kind: kind)
    }

    /// The text of every value the service kept, sorted.
    func kept() async throws -> [String] {
        try await service.stored().kept.compactMap { text(in: $0) }.sorted()
    }

    /// The text in a value that the service stores, or `nil` if it doesn't open as text.
    func text(in field: StoredField) -> String? {
        guard let id = UUID(uuidString: field.id), let value = field.value,
            let address = try? FieldAddress(table: field.table, column: field.column, row: id),
            case .text(let text)? = try? Keyring(current: key).open(value, at: address)
        else { return nil }
        return text
    }
}

/// A device with Atrium's real database, its real triggers and its real sync. A test types on it through the plaintext
/// tables and the trash, as the app does.
final class Device: Sendable {
    let world: World
    let keys: SealingKeys
    let mirror: SealedMirror
    let database: any DatabaseWriter
    /// What it signs in as, with a key of its own. If it's `nil`, the stand-in beside the service signs for it.
    let kind: DeviceKind?
    let loginStore = InMemoryLoginStore()
    private let loginLock: Mutex<DeviceLogin>
    private let skewLock: Mutex<TimeInterval>
    private let wire = Mutex(Held(wire: nil))
    private let line = Mutex(HeldLine(line: nil))
    private let synchronizerLock = Mutex<Synchronizer?>(nil)

    /// What happens to a request on its way: before the service hears it, to its answer, or instead of it.
    typealias Wire = @Sendable (_ request: Request, _ send: @Sendable () async throws -> Data) async throws -> Data

    /// Swift wraps a closure again each time it goes through a `Mutex`, but not one in a struct. After a few thousand
    /// requests, freeing the closure would overflow the stack.
    private struct Held {
        let wire: Wire?
    }

    /// The same for a device that signs in, nearer to the service: whatever goes through here is signed already, and signing
    /// in goes through here too.
    typealias Line =
        @Sendable (
            _ path: String, _ body: Data, _ send: @Sendable () async throws(Unreachable) -> Reply
        ) async throws -> Reply
    typealias Reply = ServiceConnection.Reply
    typealias Unreachable = ServiceConnection.Unreachable

    private struct HeldLine {
        let line: Line?
    }

    struct Request {
        let path: String
        let body: Data

        enum Kind: String {
            case edits, page = "since", erases, kept
        }

        var kind: Kind? {
            if path == "v1/kept" { return .kept }
            let keys = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?.keys
            return keys?.lazy.compactMap(Kind.init(rawValue:)).first
        }
    }

    init(
        in world: World, keys: SealingKeys, skew: TimeInterval, mirror: SealedMirror,
        migrator: DatabaseMigrator? = nil, file: URL?, kind: DeviceKind? = nil
    ) throws {
        self.world = world
        self.kind = kind
        loginLock = Mutex(DeviceLogin(store: loginStore))
        self.keys = keys
        self.mirror = mirror
        skewLock = Mutex(skew)
        database = try withDependencies {
            $0.context = file == nil ? .test : .live
        } operation: {
            try AtriumDatabase.open(
                at: file ?? URL(filePath: "/unused/in/tests.sqlite"), keys: keys,
                migrator: migrator ?? TestSchema.migrator(for: mirror), mirror: mirror)
        }
        let synchronizer = makeSynchronizer()
        synchronizerLock.withLock { $0 = synchronizer }
    }

    var backup: Backup {
        Backup(database: database, keys: keys, mirror: mirror)
    }

    /// How far ahead of the right time this device's clock is.
    var skew: TimeInterval {
        get { skewLock.withLock { $0 } }
        set { skewLock.withLock { $0 = newValue } }
    }

    var time: Date {
        world.time + skew
    }

    // MARK: - Syncing

    var synchronizer: Synchronizer {
        synchronizerLock.withLock { $0! }
    }

    /// Another one for the same database, as if Atrium had started again.
    func makeSynchronizer(pageLimit: Int = 200) -> Synchronizer {
        // A test may end, and its device with it, while a model is still syncing.
        let service = SyncService { [weak self] path, body async throws(SyncProblem) in
            guard let self else { throw .cantConnect }
            return try await send(Request(path: path, body: body))
        }
        return Synchronizer(
            database: database, keys: keys, mirror: mirror, service: service, pageLimit: pageLimit,
            now: { [weak self] in self?.time ?? .distantPast })
    }

    /// The real client sends each request to the real service. The time goes in the address.
    private func send(_ request: Request) async throws(SyncProblem) -> Data {
        let world = world
        let signing = kind.map { _ in SyncService(access.connection, login: login) }
        let send = { @Sendable () async throws in
            if let signing { return try await signing.post(request.path, request.body) }
            let time = world.time + world.serviceSkew
            return try await SyncService(onThisMac: world.service.url(at: time)).post(request.path, request.body)
        }
        do {
            guard let wire = wire.withLock({ $0 }).wire else { return try await send() }
            return try await wire(request, send)
        } catch let problem as SyncProblem {
            throw problem
        } catch {
            Issue.record(error, "A test's own step failed during a sync")
            throw .failed
        }
    }

    @discardableResult
    func sync() async -> SyncOutcome {
        await synchronizer.sync()
    }

    func keptTexts() async throws -> [KeptText] {
        try await synchronizer.keptTexts()
    }

    func remove(_ text: KeptText) async throws {
        try await synchronizer.remove(text)
    }

    /// Puts something in the way of every request from here on, or takes it away.
    func onRequest(_ newWire: Wire?) {
        wire.withLock { $0 = Held(wire: newWire) }
    }

    /// Does something just before the service hears the next request of this kind.
    func beforeNext(_ kind: Request.Kind, _ work: @escaping @Sendable () async throws -> Void) {
        onRequest { [unowned self] request, send in
            guard request.kind == kind else { return try await send() }
            onRequest(nil)
            try await work()
            return try await send()
        }
    }

    /// Does something after the service answered the next request of this kind, and before this device hears the answer.
    func afterNext(_ kind: Request.Kind, _ work: @escaping @Sendable () async throws -> Void) {
        onRequest { [unowned self] request, send in
            guard request.kind == kind else { return try await send() }
            onRequest(nil)
            let answer = try await send()
            try await work()
            return answer
        }
    }

    // MARK: - Signing in

    var login: DeviceLogin {
        loginLock.withLock { $0 }
    }

    /// How it signs in at the real service, as that is online, and out again.
    var access: DeviceAccess { access(with: world.passkeys) }

    func access(with passkeys: any Passkeys) -> DeviceAccess {
        let now = { @Sendable [weak self] in self?.time ?? .distantPast }
        let connection = ServiceConnection(host: MadeUpPasskey.host, now: now) {
            [weak self] path, body, authorization async throws(Unreachable) in
            guard let self else { throw Unreachable() }
            let world = world
            let send = { @Sendable () async throws(Unreachable) in
                let url = world.service.onlineURL(at: world.time + world.serviceSkew)
                return try await ServiceConnection(url: url, host: MadeUpPasskey.host).send(path, body, authorization)
            }
            do {
                guard let line = line.withLock({ $0 }).line else { return try await send() }
                return try await line(path, body, send)
            } catch {
                if !(error is Unreachable) { Issue.record(error, "A test's own step failed during a request") }
                throw Unreachable()
            }
        }
        return DeviceAccess(connection: connection, login: login, passkeys: passkeys, kind: kind ?? .mac)
    }

    /// The passkey that the service takes, as it tells a new device.
    func passkeyThatCounts() async throws -> MadeUpPasskey {
        struct Answer: Decodable { let passkey: String }
        let url = world.service.onlineURL(at: world.time)
        let body = try JSONEncoder().encode(["device": DeviceKey.newInMemory().id])
        let reply = try await ServiceConnection(url: url, host: MadeUpPasskey.host).post("v1/challenge", body)
        let id = try #require(Data(base64URL: JSONDecoder().decode(Answer.self, from: reply).passkey))
        return try #require(world.passkeys[id], "iCloud Keychain doesn't hold the passkey that counts")
    }

    /// Puts something in the way of every signed request and every step of signing in, or takes it away.
    func onLine(_ newLine: Line?) {
        line.withLock { $0 = HeldLine(line: newLine) }
    }

    /// Reads the login from its store again, as if Atrium had started again.
    func forgetLogin() {
        loginLock.withLock { $0 = DeviceLogin(store: loginStore) }
    }

    // MARK: - Typing

    /// Writes as the owner does, through the app.
    func write<Value: Sendable>(_ work: @Sendable (Database) throws -> Value) async throws -> Value {
        let time = time
        return try await ChangeLog.$clock.withValue({ time }) {
            try await database.write { try work($0) }
        }
    }

    @discardableResult
    func add(_ table: String, _ values: [String: String?], id: UUID = UUID()) async throws -> SyncedItem {
        let columns = values.keys.sorted()
        let names = columns.map { ", \($0.quotedDatabaseIdentifier)" }.joined()
        let marks = columns.map { _ in ", ?" }.joined()
        try await write { db in
            try db.execute(
                sql: "INSERT INTO \(table.quotedDatabaseIdentifier) (\"id\"\(names)) VALUES (?\(marks))",
                arguments: StatementArguments([id.lowercased] + columns.map { values[$0] ?? nil }))
        }
        return SyncedItem(table, id)
    }

    func type(_ value: (any DatabaseValueConvertible & Sendable)?, in column: String, of item: SyncedItem) async throws
    {
        try await write { db in
            try db.execute(
                sql: """
                    UPDATE \(item.table.quotedDatabaseIdentifier) SET \(column.quotedDatabaseIdentifier) = ?
                    WHERE "id" = ?
                    """,
                arguments: [value, item.id.lowercased])
            try #require(db.changesCount == 1, "There's no such item to type in")
        }
    }

    func moveToTrash(_ items: SyncedItem...) async throws {
        let time = time
        try await write { [mirror] in try mirror.moveToTrash(items, at: time, in: $0) }
    }

    func putBack(_ items: SyncedItem...) async throws {
        try await write { [mirror] in try mirror.putBack(items, in: $0) }
    }

    /// Moves an item to the trash and erases it there, with what's inside it.
    func erase(_ item: SyncedItem) async throws {
        try await moveToTrash(item)
        let erased = try await write { [mirror] in
            try mirror.erase([item] + mirror.hidden(with: [item], in: $0), in: $0)
        }
        try #require(erased.contains(item), "It stayed in the trash")
    }

    // MARK: - Looking

    /// The first column of a query's rows, as text.
    func texts(_ sql: String) async throws -> [String] {
        try await database.read { db in try String.fetchAll(db, sql: sql) }
    }

    func count(_ table: String) async throws -> Int {
        try await database.read {
            try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table.quotedDatabaseIdentifier)") ?? 0
        }
    }

    /// Everything the owner has on this device, a line for each item.
    func contents() async throws -> [String] {
        try await database.read { [mirror] db in
            try mirror.tables.flatMap { table in
                try Row.fetchAll(db, sql: "SELECT * FROM \(table.name.quotedDatabaseIdentifier) ORDER BY \"id\"")
                    .map { "\(table.name) \($0.databaseValues)" }
            }
        }
    }

    /// How many items wait to be sent or to be opened.
    func waiting() async throws -> Int {
        try await database.read { [mirror] db in
            try mirror.unsentCount(in: db) + (Int.fetchOne(db, sql: #"SELECT count(*) FROM "unopenedRows""#) ?? 0)
        }
    }

    func refused() async throws -> Int {
        try await database.read(RefusedChanges.read)?.count ?? 0
    }
}

/// Syncs each device three times in turn, which is enough for all of them to have everything. Every sync must finish.
func settle(_ devices: Device..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<3 {
        for device in devices {
            #expect(await device.sync() == .done, sourceLocation: sourceLocation)
        }
    }
}

/// Counts across the requests of a sync.
final class Counter: Sendable {
    private let count = Mutex(0)

    var value: Int {
        count.withLock { $0 }
    }

    /// 1 the first time, then 2, and so on.
    func next() -> Int {
        count.withLock {
            $0 += 1
            return $0
        }
    }
}

extension UUID {
    /// The ID as Atrium stores it.
    var lowercased: String {
        uuidString.lowercased()
    }
}

let minute: TimeInterval = 60
let hour: TimeInterval = 3_600
let day: TimeInterval = 86_400
