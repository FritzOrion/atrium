import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence
@testable import Sync

/// A random history of the owner's devices. They type, trash, put back and erase on the same few items while connections
/// drop and syncs overlap, and it checks what must be true at the end.
///
/// - **Three devices** have clocks up to 5 minutes apart. A fourth joins late, and its key arrives later still.
/// - **The service's database** can go back in time halfway.
///
/// The seed decides everything, so the same one gives the same history again.
actor History {
    struct Plan: CustomTestStringConvertible {
        let seed: Int
        let hasRewind: Bool

        var testDescription: String {
            "seed \(seed)\(hasRewind ? ", with a rewind" : "")"
        }
    }

    private struct Field: Hashable {
        let item: SyncedItem
        let column: String
    }
    /// An edit of a field, as every device knows it.
    private struct Edit: Hashable {
        let field: Field
        let time: String
    }
    /// What a device shows, and when each of its fields was edited.
    private typealias Snapshot = [Field: (value: DatabaseValue, time: String)]

    private let plan: Plan
    private let world = World()
    private var devices: [Device] = []
    private var random: SeededNumbers
    private var step = 0
    private var isFailing = true
    private var isOverlapping = false
    private(set) var totals = Totals()

    // MARK: What the owner did, to compare with at the end

    /// Each field's latest edit.
    private var latest: [Field: (value: DatabaseValue, time: String)] = [:]
    /// Every text the owner typed, and where.
    private var typed: [String: Field] = [:]
    /// Texts that were on a screen when the owner replaced or erased them there.
    private var seenGone: Set<String> = []
    private var everErased: Set<SyncedItem> = []
    /// Items that were erased when neither another device nor the service held anything about them that the eraser hadn't
    /// seen.
    private var mustStayErased: Set<SyncedItem> = []

    // MARK: What a rewind excuses (ADR 0024, "Limits that stay")

    private var hasRewound = false
    private var erasedBeforeRewind: Set<SyncedItem> = []
    /// Texts that the service had kept since the copy, which went with the rewind.
    private var lostWithTheRewind: Set<String> = []
    private var epochBeforeRewind: String?
    /// Every edit that each device has had.
    private var had: [Set<Edit>] = Array(repeating: [], count: 4)

    init(_ plan: Plan) {
        self.plan = plan
        random = SeededNumbers(state: UInt64(plan.seed))
    }

    // MARK: - Running

    /// Runs the history and says what's wrong at its end. Nothing means that every promise held.
    func run() async throws -> [String] {
        world.wait(TimeInterval(roll(5_000_000)))
        for skew in [0, -5 * minute, 5 * minute] { try await join(skew: skew) }
        var keptInCopy: Set<String> = []
        for turn in 0..<240 {
            switch turn {
            case 80:
                try await world.service.copy()
                keptInCopy = try await Set(world.kept())
            case 120 where plan.hasRewind: try await rewind(keptInCopy)
            case 150: try await join(skew: minute, hasKey: false)
            case 190: devices[3].keys.update(Keyring(current: world.key))
            default: break
            }
            if roll(20) < 14 {
                try await act(on: roll(turn < 190 ? 3 : 4))
            } else {
                try await sync(roll(devices.count))
            }
            try await watch("turn \(turn)")
        }
        isFailing = false
        for _ in 0..<3 {
            for number in devices.indices { try await sync(number) }
        }
        try await watch("the end")
        totals.kept = try await world.kept().count
        totals.typed = typed.count
        return try await problems()
    }

    private func join(skew: TimeInterval, hasKey: Bool = true) async throws {
        let number = devices.count
        let device = try world.device(hasKey: hasKey, skew: skew)
        // The device drew its own digits when it opened. These come from the seed.
        let digits = random.next()
        try await device.database.write { ChangeLog.install(in: $0, random: digits) }
        device.onRequest { [unowned self] _, send in try await carry(from: number, send) }
        devices.append(device)
    }

    /// A request or its answer can vanish. Meanwhile the owner goes on typing, and other devices sync.
    private func carry(from number: Int, _ send: @Sendable () async throws -> Data) async throws -> Data {
        guard isFailing else { return try await send() }
        let (fate, typing, overlap) = (roll(10), roll(4), isOverlapping ? 9 : roll(6))
        if fate == 0 { throw SyncProblem.cantConnect }
        if typing == 0 { try await actDuringSync(on: number) }
        if overlap == 0 { try await syncAnother(than: number) }
        let answer = try await send()
        if overlap == 1 { try await syncAnother(than: number) }
        if typing == 1 { try await actDuringSync(on: number) }
        if fate == 1 { throw SyncProblem.cantConnect }
        return answer
    }

    private func actDuringSync(on number: Int) async throws {
        totals.actsDuringSync += 1
        try await act(on: number)
    }

    private func syncAnother(than number: Int) async throws {
        isOverlapping = true
        defer { isOverlapping = false }
        totals.overlappingSyncs += 1
        try await sync((number + 1 + roll(devices.count - 1)) % devices.count)
    }

    private func sync(_ number: Int) async throws {
        let device = devices[number]
        let outcome = await device.makeSynchronizer(pageLimit: 1 + roll(40)).sync()
        had[number].formUnion(try await edits(on: device))
        switch outcome {
        case .done: break
        case .stopped(.cantConnect) where isFailing: totals.failedSyncs += 1
        case .stopped(.noKey) where device.keys.keyring == nil: break
        case .stopped(let problem): Issue.record("Device \(number) couldn't sync: \(problem)")
        }
    }

    /// The service's database goes back to the copy, and nobody is told.
    private func rewind(_ keptInCopy: Set<String>) async throws {
        totals.rewinds += 1
        hasRewound = true
        for device in devices {
            let epoch = try await device.database.read(SyncState.read).epoch
            if !epoch.isEmpty { epochBeforeRewind = epoch }
        }
        (erasedBeforeRewind, mustStayErased) = (mustStayErased, [])
        lostWithTheRewind = try await Set(world.kept()).subtracting(keptInCopy)
        try await world.service.rewind()
    }

    // MARK: - What the owner does

    private static let textColumns: Set = ["title", "body", "color", "detail"]

    /// Does one thing on a device, as the owner would, and notes what it changed.
    private func act(on number: Int) async throws {
        let device = devices[number]
        world.wait(TimeInterval(roll(20_000)) / 1000)
        step += 1
        let word = "v\(step)-\(number)"
        let ids = try await device.database.read { [tables = device.mirror.tables] db in
            try Dictionary(
                uniqueKeysWithValues: tables.map { table in
                    (table.name, try UUID.fetchAll(db, sql: #"SELECT "id" FROM "\#(table.name)" ORDER BY "id""#))
                })
        }
        /// Often the same few items, so devices really do edit the same fields.
        func some(_ table: String) -> SyncedItem? {
            let all = ids[table] ?? []
            guard !all.isEmpty else { return nil }
            return SyncedItem(table, roll(2) == 0 ? all[0] : all[roll(all.count)])
        }

        let before = try await snapshot(of: device)
        switch ids["lists"] == [] ? 0 : roll(24) {
        case 0..<2: try await device.add("lists", ["title": word], id: newID())
        case 2..<5:
            try await device.add("tasks", ["title": word, "listID": some("lists")?.id.lowercased], id: newID())
        case 5..<7: try await device.add("steps", ["title": word, "taskID": some("tasks")?.id.lowercased], id: newID())
        case 7..<9:
            let list = roll(2) == 0 ? nil : some("lists")?.id.lowercased
            try await device.add("notes", ["title": word, "body": "body \(word)", "listID": list], id: newID())
        case 9..<14:
            guard let task = some("tasks") else { return }
            switch roll(5) {
            case 0, 1: try await device.type(word, in: "title", of: task)
            case 2: try await device.type(step % 2, in: "isDone", of: task)
            case 3: try await device.type(word, in: "detail", of: task)
            default: try await device.type(some("lists")?.id.lowercased, in: "listID", of: task)
            }
        case 14..<17:
            guard let note = some("notes") else { return }
            try await device.type(word, in: ["title", "body", "color"][roll(3)], of: note)
        case 17:
            guard let item = some(["lists", "steps"][roll(2)]) else { return }
            try await device.type(word, in: "title", of: item)
        case 18..<21:
            guard let item = some(["lists", "tasks", "steps", "notes"][roll(4)]) else { return }
            totals.trashed += 1
            if before[Field(item: item, column: SyncedTable.deletedAt)]?.value == .null {
                try await device.moveToTrash(item)
            } else {
                try await device.putBack(item)
            }
        default: try await eraseSome(on: number, before)
        }
        try await note(before, try await snapshot(of: device), typing: [word, "body \(word)"])
    }

    /// Erases one item from the trash for good, or empties it.
    private func eraseSome(on number: Int, _ before: Snapshot) async throws {
        let trash = before.filter { $0.key.column == SyncedTable.deletedAt && $0.value.value != .null }.keys
            .map(\.item).sorted { ($0.table, $0.id.lowercased) < ($1.table, $1.id.lowercased) }
        guard !trash.isEmpty else { return }
        let chosen = roll(3) == 0 ? trash : [trash[roll(trash.count)]]
        let erased = try await devices[number].write { [mirror = devices[number].mirror] in
            try mirror.erase(chosen, in: $0)
        }
        totals.erased += erased.count
        for item in erased where try await !isUnseenElsewhere(item, by: number, before) { mustStayErased.insert(item) }
    }

    /// Whether another device or the service holds anything about an item that its eraser hadn't seen, so that it may come
    /// back.
    private func isUnseenElsewhere(_ item: SyncedItem, by eraser: Int, _ before: Snapshot) async throws -> Bool {
        for (number, device) in devices.enumerated() where number != eraser {
            let isLate = try await device.database.read(SyncState.read).epoch == epochBeforeRewind
            let edits = try await device.database.read { db in
                try Row.fetchAll(
                    db, sql: #"SELECT * FROM "versions" WHERE "tableName" = ? AND "id" = ?"#,
                    arguments: [SyncedTable.sealedName(of: item.table), item.id.lowercased]
                ).map { (Field(item: item, column: $0["columnName"]), $0["time"] as String, $0["state"] as Int) }
            }
            for (field, time, state) in edits {
                let seen = before[field]?.time ?? ""
                if time > seen { return true }
                if state == ChangeLog.State.unsent.rawValue, time != seen { return true }
                // After a rewind, a device can bring back whatever isn't exactly what the eraser saw, until it has offered
                // its copy again. And that the eraser saw a later edit no longer proves that this one is kept.
                guard hasRewound else { continue }
                if isLate || state == ChangeLog.State.offeredAgain.rawValue, time != seen { return true }
                if !had[eraser].contains(Edit(field: field, time: time)) { return true }
            }
        }
        // An edit can be on no device any more, because the one it was made on erased the item too. The service still
        // refuses an erase that hadn't seen it (ADR 0024).
        return try await world.service.stored().fields.contains { field in
            field.table == SyncedTable.sealedName(of: item.table) && field.id == item.id.lowercased
                && !field.column.isEmpty && field.time > before[Field(item: item, column: field.column)]?.time ?? ""
        }
    }

    /// Compares what a device showed before and after the owner did something.
    private func note(_ before: Snapshot, _ after: Snapshot, typing words: [String]) async throws {
        let left = Set(after.keys.map(\.item))
        for (field, old) in before {
            let isGone = !left.contains(field.item)
            if isGone { everErased.insert(field.item) }
            guard isGone || after[field]?.time != old.time, Self.textColumns.contains(field.column) else { continue }
            if let text = String.fromDatabaseValue(old.value) { seenGone.insert(text) }
        }
        for (field, new) in after where new.time != before[field]?.time {
            totals.edits += 1
            mustStayErased.remove(field.item)
            if let text = String.fromDatabaseValue(new.value), words.contains(text) { typed[text] = field }
            if new.time > latest[field]?.time ?? "" { latest[field] = new }
        }
    }

    private func snapshot(of device: Device) async throws -> Snapshot {
        try await device.database.read { [tables = device.mirror.tables] db in
            var snapshot: Snapshot = [:]
            var times: [Field: String] = [:]
            let names = Dictionary(uniqueKeysWithValues: tables.map { ($0.sealedName, $0.name) })
            for row in try Row.fetchAll(db, sql: #"SELECT "tableName", "id", "columnName", "time" FROM "versions""#) {
                let item = SyncedItem(try #require(names[row["tableName"]]), row["id"])
                times[Field(item: item, column: row["columnName"])] = row["time"]
            }
            for table in tables {
                for row in try Row.fetchAll(db, sql: #"SELECT * FROM "\#(table.name)""#) {
                    let item = SyncedItem(table.name, row["id"])
                    for column in table.syncedColumns {
                        let field = Field(item: item, column: column)
                        snapshot[field] = (row[column], times[field] ?? "")
                    }
                }
            }
            return snapshot
        }
    }

    private func edits(on device: Device) async throws -> Set<Edit> {
        Set(try await snapshot(of: device).map { Edit(field: $0.key, time: $0.value.time) })
    }

    // MARK: - The promises

    private func problems() async throws -> [String] {
        var problems: [String] = []
        let new = try world.device()
        if await new.sync() != .done { problems.append("a new device can't sync") }
        let stored = try await world.service.stored()

        // Every device has the same items, and knows what the service holds. So does a new one.
        let contents = try await devices[0].contents()
        let held = Set(
            stored.fields.filter { !$0.column.isEmpty }.map { "\($0.table) \($0.id) \($0.column) \($0.time)" })
        let live = Set(stored.fields.filter { !$0.column.isEmpty }.map { "\($0.table) \($0.id)" })
        let gone = Set(stored.fields.filter(\.column.isEmpty).map { "\($0.table) \($0.id)" }).subtracting(live)
        for (number, device) in (devices + [new]).enumerated() {
            if try await device.contents() != contents { problems.append("device \(number) shows something else") }
            let known = try await device.texts(
                #"SELECT "tableName" || ' ' || "id" || ' ' || "columnName" || ' ' || "time" FROM "versions""#)
            if Set(known) != held { problems.append("device \(number) and the service hold different edits") }
            let erased = try await device.texts(#"SELECT "tableName" || ' ' || "id" FROM "erasedRows""#)
            if Set(erased) != gone { problems.append("device \(number) and the service list different erases") }
            if try await device.waiting() != 0 { problems.append("something still waits on device \(number)") }
            if try await device.refused() != 0 { problems.append("device \(number) refused a change") }
        }

        // Every text the owner ever typed is on screen or kept, or was on a screen when they replaced or erased it.
        let shown = try await snapshot(of: devices[0])
        let onScreen = shown.values.compactMap { String.fromDatabaseValue($0.value) }
        let kept = stored.kept.compactMap { world.text(in: $0) }
        let safe = seenGone.union(onScreen).union(kept).union(lostWithTheRewind)
        for (text, field) in typed where !safe.contains(text) {
            problems.append("'\(text)' is lost (\(field.column) of \(field.item.table) \(field.item.id.lowercased))")
        }

        // The latest edit of each field shows, unless the item was ever erased. An item whose list is gone has none.
        let items = Set(shown.keys.map(\.item))
        for (field, edit) in latest where !everErased.contains(field.item) {
            let table = devices[0].mirror.tables.first { $0.name == field.item.table }
            var expected = edit.value
            if let parent = table?.references.first(where: { $0.column == field.column })?.parent,
                let id = UUID.fromDatabaseValue(edit.value), !items.contains(SyncedItem(parent, id))
            {
                expected = .null
            }
            if shown[field]?.value != expected {
                problems.append("\(field.column) of \(field.item.table) \(field.item.id.lowercased) isn't the latest")
            }
        }

        // What was erased, with nothing unseen anywhere, stays erased.
        for item in mustStayErased.intersection(items) {
            problems.append("\(item.table) \(item.id.lowercased) came back")
        }
        totals.backAfterRewind = erasedBeforeRewind.intersection(items).count

        // Everything the service holds is signed by the owner, and opens.
        for field in stored.fields + stored.kept where try !isGenuine(field) {
            problems.append("the service holds a value that isn't the owner's")
        }
        return problems.sorted()
    }

    private func isGenuine(_ field: StoredField) throws -> Bool {
        let keyring = Keyring(current: world.key)
        guard let id = UUID(uuidString: field.id), let time = EditTime(parsing: field.time) else { return false }
        guard !field.column.isEmpty else {
            guard let seen = field.value else { return false }
            let erase = try SignedChange(eraseOf: id, in: field.table, time: time, seen: seen)
            return keyring.check(field.signature, of: erase) == .signedByOwner
        }
        let address = try FieldAddress(table: field.table, column: field.column, row: id)
        let edit = SignedChange(editOf: address, time: time, value: field.value)
        guard keyring.check(field.signature, of: edit) == .signedByOwner else { return false }
        guard let value = field.value, UUID(uuidString: value) == nil else { return true }
        return (try? keyring.open(value, at: address)) != nil
    }

    // MARK: - Replaying

    /// The ID of an item to follow, to find out why a history failed.
    private static let watched = ProcessInfo.processInfo.environment["ATRIUM_SYNC_WATCH"]
    private var lastSeen = ""

    /// Prints what every device and the service know about the watched item, if that changed.
    private func watch(_ moment: String) async throws {
        guard let id = Self.watched else { return }
        var lines: [String] = []
        for (number, device) in devices.enumerated() {
            let edits = try await device.texts(
                """
                SELECT "columnName" || ' ' || substr("time", 6) || ' ' || "state" || ' ' || substr("base", 6)
                FROM "versions" WHERE "id" = '\(id)'
                UNION ALL SELECT 'ERASED ' || substr("time", 6) || ' ' || "state" || ' ' || "seen"
                FROM "erasedRows" WHERE "id" = '\(id)'
                UNION ALL SELECT 'WAITS' FROM "unopenedRows" WHERE "id" = '\(id)'
                """)
            lines.append("  device \(number): \(edits.joined(separator: ", "))")
        }
        let stored = try await world.service.stored()
        for (name, fields) in [("service", stored.fields), ("kept", stored.kept)] {
            let edits = fields.filter { $0.id == id }.map { "\($0.column) \($0.time.dropFirst(5))" }
            lines.append("  \(name): \(edits.joined(separator: ", "))")
        }
        let seen = lines.joined(separator: "\n")
        if seen != lastSeen { print("\(moment)\n\(seen)") }
        lastSeen = seen
    }

    // MARK: - Chance

    /// A number from 0 up to `count`, without it.
    private func roll(_ count: Int) -> Int {
        Int.random(in: 0..<count, using: &random)
    }

    private func newID() -> UUID {
        let (a, b) = (random.next(), random.next())
        return withUnsafeBytes(of: (a, b)) { UUID(uuid: $0.load(as: uuid_t.self)) }
    }
}

/// How much happened, which shows that the histories put the promises to the test.
struct Totals {
    var edits = 0, actsDuringSync = 0, typed = 0, kept = 0, trashed = 0, erased = 0
    var failedSyncs = 0, overlappingSyncs = 0, rewinds = 0, backAfterRewind = 0

    static func += (sum: inout Totals, more: Totals) {
        for number in [
            \Totals.edits, \.actsDuringSync, \.typed, \.kept, \.trashed, \.erased, \.failedSyncs, \.overlappingSyncs,
            \.rewinds, \.backAfterRewind,
        ] as [WritableKeyPath<Totals, Int>] {
            sum[keyPath: number] += more[keyPath: number]
        }
    }
}

/// Random numbers that a seed decides (SplitMix64).
struct SeededNumbers: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
