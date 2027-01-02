import Foundation
import GRDB
import Persistence
import Planning
import SQLiteData
import Sealing

/// What the owner plans, in Atrium's database.
public struct PlannerStore: Sendable {
    private let opened: SharedDatabase.Opened

    public init(_ opened: SharedDatabase.Opened) {
        self.opened = opened
    }

    public func agenda(_ now: Now) async throws -> Agenda {
        try await opened.database.read { try Plans(db: $0, opened: opened, now: now).agenda() }
    }

    /// Does what the owner asked for, all of it or none.
    public func write<Value: Sendable>(
        _ now: Now, _ work: @Sendable (Plans) throws -> Value
    ) async throws -> Value {
        try await opened.database.write { try work(Plans(db: $0, opened: opened, now: now)) }
    }
}

/// What the owner plans, during one transaction.
///
/// A screen may show something that another device has changed since. So each change is made to what the database holds now,
/// and writes only what the owner changed.
public struct Plans {
    let db: Database
    let opened: SharedDatabase.Opened
    let now: Now

    private var mirror: SealedMirror { opened.mirror }

    /// What the owner has on, today and after.
    public func agenda() throws -> Agenda {
        let rows = try repeatRows()
        let repeats = rows.map(Repeat.init)
        let items = try items()
        return Agenda(
            items: items, repeats: repeats,
            due: try zip(rows, repeats).reduce(into: [:]) { due, repeated in
                due[repeated.0.id] = try repeated.1.lastDue(now).map { try dueDay($0, of: repeated.0) }
            },
            latest: try Set(items.filter { !$0.isDone }.compactMap(\.repeatID)).reduce(into: [:]) { latest, id in
                latest[id] = try latestDay(of: id)
            }, doneElsewhere: try doneElsewhere(), now: now)
    }

    /// What repeats and wasn't stopped.
    private func repeatRows() throws -> [RepeatRow] {
        try #sql("SELECT \(RepeatRow.columns) FROM \"visibleRepeats\" AS \"repeats\"", as: RepeatRow.self).fetchAll(db)
    }

    /// The day that's due, and what became of it. Its row can have another ID than the one that every device works out, when
    /// it's the task that started to repeat that day.
    private func dueDay(_ day: Day, of repeated: RepeatRow) throws -> DueDay {
        let id = WorkedOutID.day(day, of: repeated.id, seed: repeated.seed)
        let state: DayState
        if let isSettled = try isSettled(day, of: repeated.id) {
            state = isSettled ? .settled : .open
        } else {
            // One that's known without a row was erased for good, or waits to be opened.
            state = try mirror.known([.task(id)], in: db).isEmpty ? .untouched : .settled
        }
        return DueDay(day, id: id, state: state)
    }

    /// The latest day that any row holds, also of what was stopped. The next date counts, because its early hours belong to
    /// today. One after that is a plan, and doesn't hide the days until then.
    private func latestDay(of repeatID: UUID) throws -> LatestDay? {
        let found =
            try TaskRow
            .where { $0.repeatID.eq(repeatID) && $0.repeatDay.lte(Optional((now.today + 1).text)) }
            .select { $0.repeatDay.max() }.fetchOne(db)
        guard let text = found ?? nil, let day = Day(text) else { return nil }
        return LatestDay(day, isSettled: try isSettled(day, of: repeatID) == true)
    }

    /// The open tasks whose day the owner did in another row.
    private func doneElsewhere() throws -> Set<UUID> {
        try Set(
            #sql(
                """
                SELECT "open"."id" FROM "visibleTasks" AS "open" JOIN "tasks" AS "done"
                ON "done"."repeatID" = "open"."repeatID" AND "done"."repeatDay" = "open"."repeatDay"
                WHERE "open"."doneAt" IS NULL AND "done"."doneAt" IS NOT NULL
                """, as: UUID.self
            ).fetchAll(db))
    }

    /// Whether the owner did, skipped or let go of a day, or `nil` if no row holds it.
    private func isSettled(_ day: Day, of repeatID: UUID) throws -> Bool? {
        let rows = try TaskRow.where { $0.repeatID.eq(repeatID) && $0.repeatDay.eq(day.text) }.fetchAll(db)
        guard !rows.isEmpty else { return nil }
        return rows.contains { $0.doneAt != nil || $0.deletedAt != nil || When(stored: $0.plannedFor) == .skipped }
    }

    /// What isn't done, and what was done lately.
    private func items() throws -> [PlanItem] {
        // Today began less than two days ago, wherever the owner was.
        let since = Stored.text(now.date.addingTimeInterval(-48 * 60 * 60))
        let rows = try #sql(
            """
            SELECT \(TaskRow.columns) FROM "visibleTasks" AS "tasks"
            WHERE \(TaskRow.doneAt) IS NULL OR \(TaskRow.doneAt) >= \(bind: since)
            """, as: TaskRow.self
        ).fetchAll(db)
        let titles = try repeatTitles()
        return rows.map { row in PlanItem(row, repeatTitle: row.repeatID.flatMap { titles[$0] }) }
    }

    /// The titles of everything that repeats, also of what was stopped, because its days still have them.
    private func repeatTitles() throws -> [UUID: String] {
        try Dictionary(uniqueKeysWithValues: RepeatRow.select { ($0.id, $0.title) }.fetchAll(db))
    }
}

// MARK: - Tasks

extension Plans {
    /// Adds what the owner typed or said.
    @discardableResult
    public func add(_ reading: Reading) throws -> SyncedItem {
        switch reading.plan {
        case .once(let when):
            var item = PlanItem(id: NewID.make(), title: reading.title, addedAt: now.date)
            item.plan(for: when, now: now)
            try TaskRow.insert { TaskRow(item) }.execute(db)
            return .task(item.id)
        case .repeating(let rule, let time, let start):
            let new = Repeat(id: NewID.make(), title: reading.title, rule: rule, startsOn: start, time: time)
            try add(new)
            return .repeated(new.id)
        }
    }

    /// Changes a task, or one day of something that repeats. It passes over one that another device erased.
    ///
    /// - Parameters:
    ///   - item: The task as a screen showed it.
    ///   - change: Changes it as the database holds it now.
    public func change(_ item: PlanItem, _ change: (inout PlanItem) throws -> Void) throws {
        try store(item)
        guard var row = try TaskRow.find(item.id).fetchOne(db) else { return }
        let title = try row.repeatID.flatMap { try RepeatRow.find($0).select(\.title).fetchOne(db) }
        let old = PlanItem(row, repeatTitle: title)
        var new = old
        try change(&new)
        row.take(new, over: old)
        try TaskRow.update(row).execute(db)
        if new.when != old.when { try keepInSight(new) }
    }

    /// Shows an earlier day of something that repeats once the owner brought it to today, though they settled a later one.
    private func keepInSight(_ item: PlanItem) throws {
        guard item.repeatDay != nil, !item.isDone, now.day(of: item.when) == now.today else { return }
        guard try agenda().missed.contains(where: { $0.id == item.id }) else { return }
        try change(item) { $0.repeatDay = nil }
    }

    /// Writes a day of something that repeats, unless the owner did something with it before.
    private func store(_ item: PlanItem) throws {
        guard !item.isStored, try mirror.known([.task(item.id)], in: db).isEmpty else { return }
        try mirror.addWorkedOut(.task(item.id), keys: opened.keys, in: db) {
            try TaskRow.insert { TaskRow(item) }.execute(db)
        }
    }

    /// Makes something one of today's goals.
    ///
    /// - Returns: Whether there was room for it.
    @discardableResult
    public func makeGoal(_ item: PlanItem) throws -> Bool {
        let agenda = try agenda()
        guard !agenda.goals.contains(where: { $0.id == item.id }) else { return true }
        guard let place = agenda.nextGoalPlace else { return false }
        try change(item) { $0.makeGoal(place: place, now: now) }
        return true
    }

    /// Finds a time today for each goal that has none.
    public func placeGoals() throws {
        for placed in try agenda().placedGoals() {
            try change(placed) { $0.plan(for: placed.when, now: now) }
        }
    }

    /// Lets go of tasks. They wait in the trash until the owner erases them.
    public func letGo(_ items: [PlanItem]) throws {
        for item in items { try store(item) }
        try mirror.moveToTrash(items.map { .task($0.id) }, at: now.date, in: db)
    }

    /// Does what the owner chose for each thing that was left over. It passes over one that another device did or moved since the
    /// screen showed it.
    ///
    /// What they chose nothing for stays as it is. It isn't done, so it's on the next day's list without a change.
    public func wrapUp(_ choices: [(item: PlanItem, choice: LeftOver)]) throws {
        for (item, choice) in choices {
            try store(item)
            guard let row = try TaskRow.find(item.id).fetchOne(db), row.deletedAt == nil, row.doneAt == nil,
                When(stored: row.plannedFor) == item.when
            else { continue }
            switch choice {
            case .later: try change(item) { $0.plan(for: .later, now: now) }
            case .letGo: try letGo([item])
            case .skip where item.repeatID != nil: try change(item) { $0.plan(for: .skipped, now: now) }
            case .tomorrow, .skip: try change(item) { $0.plan(for: .day(now.today + 1), now: now) }
            }
        }
    }
}

/// What becomes of something that wasn't done today.
public enum LeftOver: Sendable {
    case tomorrow, later, letGo
    /// For one day of something that repeats.
    case skip
}

// MARK: - What repeats

extension Plans {
    private func add(_ new: Repeat) throws {
        let row = RepeatRow(new, seed: WorkedOutID.seed(for: new.id, try keyring()))
        try RepeatRow.insert { row }.execute(db)
    }

    private func keyring() throws -> Keyring {
        guard let keyring = opened.keys.keyring else { throw KeyUnavailableError() }
        return keyring
    }

    /// Makes a task repeat, from the day after its own. If it repeats already, it takes the new rule.
    ///
    /// The owner can do this with the same task on two devices before they hear of each other, or stop it and start it again.
    /// It's always the same thing that repeats, so it never shows twice.
    public func startRepeating(_ item: PlanItem, _ rule: RepeatRule) throws {
        try store(item)
        guard let row = try TaskRow.find(item.id).fetchOne(db) else { return }
        var repeated = try repeated(for: row)
        if repeated.isLive {
            try change(Repeat(repeated.row)) { $0.change(rule: rule, now: now) }
            if row.repeatID != repeated.row.id { try change(item) { $0.repeatID = repeated.row.id } }
            return
        }
        try change(item) { item in
            let new = item.startRepeating(rule, id: repeated.row.id, now: now)
            repeated.row.take(new, over: Repeat(repeated.row))
        }
        try RepeatRow.update(repeated.row).execute(db)
    }

    /// What a task is a day of, or becomes one of, and whether it repeats already. One that was stopped is put back, and a new
    /// one has no rule yet.
    ///
    /// It keeps its ID whatever became of it. So a device that hasn't heard of that yet still means the same thing.
    private func repeated(for task: TaskRow) throws -> (row: RepeatRow, isLive: Bool) {
        let keyring = try keyring()
        let id = task.repeatID ?? WorkedOutID.repeating(from: task.id, keyring)
        if var found = try RepeatRow.find(id).fetchOne(db) {
            guard found.deletedAt != nil else { return (found, true) }
            try mirror.putBack([.repeated(id)], in: db)
            found.deletedAt = nil
            return (found, false)
        }
        guard try !mirror.isWaiting(.repeated(id), in: db) else { throw NotOpenedYetError() }
        let title = task.title.isEmpty ? task.repeatTitle ?? "" : task.title
        let new = RepeatRow(id: id, title: title, seed: WorkedOutID.seed(for: id, keyring))
        let add = { try RepeatRow.insert { new }.execute(db) }
        if try mirror.known([.repeated(id)], in: db).isEmpty {
            // It's new, or hasn't arrived here yet. Another device may have started it and stopped it since. So its rule, its time
            // and that it isn't stopped count from now.
            try mirror.addWorkedOut(.repeated(id), only: ["title", "seed"], keys: opened.keys, in: db, add)
        } else {
            // The owner erased it and wants it back. It counts from now, so what another device still has of it doesn't.
            try add()
        }
        return (new, false)
    }

    /// Changes every day of something that repeats, from now on. Days that the owner did something with stay as they are.
    public func change(_ repeated: Repeat, _ change: (inout Repeat) -> Void) throws {
        guard var row = try RepeatRow.find(repeated.id).fetchOne(db) else { return }
        let old = Repeat(row)
        var new = old
        change(&new)
        if new.rule != old.rule { try keepDays(of: old) }
        row.take(new, over: old)
        try RepeatRow.update(row).execute(db)
    }

    /// Stops something from repeating. The day that's due stays, as a task like any other.
    public func stop(_ repeated: Repeat) throws {
        try keepDays(of: repeated)
        try mirror.moveToTrash([.repeated(repeated.id)], at: now.date, in: db)
    }

    /// Keeps what's on today there, though its rule goes. Days that made way for it would come back if the owner erases it, so
    /// they're skipped.
    private func keepDays(of repeated: Repeat) throws {
        let agenda = try agenda()
        for item in agenda.today where item.repeatID == repeated.id { try store(item) }
        for item in agenda.missed where item.repeatID == repeated.id {
            try mirror.givingWay { try change(item) { $0.plan(for: .skipped, now: now) } }
        }
    }
}

/// What the owner wanted to change is here, but can't be opened yet: it's damaged, or a newer Atrium wrote it.
public struct NotOpenedYetError: Error {}

// MARK: - What the owner let go of

/// Something that the owner let go of, or stopped from repeating.
public struct LetGo: Identifiable, Hashable, Sendable {
    public let item: SyncedItem
    public let title: String

    public var id: UUID { item.id }
}

extension Plans {
    /// What the owner let go of, the latest first.
    public func letGo() throws -> [LetGo] {
        let titles = try repeatTitles()
        let tasks = try TaskRow.where { $0.deletedAt.isNot(nil) }.fetchAll(db).map { row in
            let item = PlanItem(row, repeatTitle: row.repeatID.flatMap { titles[$0] })
            return (row.deletedAt ?? "", LetGo(item: .task(row.id), title: item.name))
        }
        let repeats = try RepeatRow.where { $0.deletedAt.isNot(nil) }.fetchAll(db)
            .map { ($0.deletedAt ?? "", LetGo(item: .repeated($0.id), title: $0.title)) }
        return (tasks + repeats).sorted { ($0.0, $0.1.id.uuidString) > ($1.0, $1.1.id.uuidString) }.map(\.1)
    }

    /// Puts something back, unless another device did already. A task whose day has passed, or that had none, is on today.
    /// What was stopped repeats from today.
    public func putBack(_ gone: LetGo) throws {
        if var row = try TaskRow.find(gone.id).fetchOne(db), row.deletedAt != nil {
            try mirror.putBack([gone.item], in: db)
            row.deletedAt = nil
            let old = PlanItem(row, repeatTitle: nil)
            var new = old
            // Something done on an earlier day is on no list, so the owner wouldn't find it.
            if let doneAt = new.doneAt, now.day(of: doneAt) != now.today { new.setDone(false, now: now) }
            if now.day(of: new.when).map({ $0 < now.today }) ?? true {
                new.firstDay = nil
                new.plan(for: .day(now.today), now: now)
            }
            row.take(new, over: old)
            try TaskRow.update(row).execute(db)
            try keepInSight(new)
        } else if let row = try RepeatRow.find(gone.id).fetchOne(db), row.deletedAt != nil {
            try mirror.putBack([gone.item], in: db)
            try change(Repeat(row)) { $0.start(now) }
        }
    }

    /// Erases what the owner saw listed, for good.
    public func erase(_ gone: [LetGo]) throws {
        try mirror.erase(gone.map(\.item), in: db)
    }
}

extension SyncedItem {
    static func task(_ id: UUID) -> SyncedItem { SyncedItem(TaskRow.tableName, id) }
    static func repeated(_ id: UUID) -> SyncedItem { SyncedItem(RepeatRow.tableName, id) }
}
