import Foundation
import GRDB
import Persistence
import Planning
import SQLiteData

/// A row of `tasks`, as it's stored. `PlanItem` is what the rest of Atrium sees.
///
/// Its texts and numbers may come from a newer Atrium, so it's read without failing, and what can't be read stays as it is
/// until the owner changes it.
@Table("tasks")
struct TaskRow: Identifiable, Sendable {
    let id: UUID
    /// What it's a day of. It's no foreign key: a day keeps it when what it's a day of is erased, so it still counts as one of
    /// its days. The sync service can't read it either.
    var repeatID: UUID?
    /// Which of its days it is.
    var repeatDay: String?
    /// The title of what it's a day of, for when that was erased or hasn't arrived.
    var repeatTitle: String?
    var title = ""
    var plannedFor: String?
    var firstDay: String?
    var minutes: Int?
    var goalFor: String?
    var remindBefore: Int?
    var doneAt: String?
    var addedAt: String?
    var deletedAt: String?
}

/// A row of `repeats`, as it's stored. `Repeat` is what the rest of Atrium sees.
@Table("repeats")
struct RepeatRow: Identifiable, Sendable {
    let id: UUID
    var title = ""
    var rule = ""
    var startsOn = ""
    var time: String?
    var minutes: Int?
    var remindBefore: Int?
    /// What every device makes the IDs of its days from (`WorkedOutID`). It never changes.
    var seed = ""
    var deletedAt: String?
}

/// Planner's tables, and what syncs of them.
public enum PlannerTables {
    /// What the owner plans.
    public static let synced = [
        SyncedTable(
            RepeatRow.tableName, item: "repeating task",
            sealing: [
                .name("title", label: "Task title"), .other("rule"), .other("startsOn"), .other("time"),
                .other("minutes"), .other("remindBefore"), .other("seed"),
            ]),
        SyncedTable(
            TaskRow.tableName, item: "task",
            sealing: [
                .name("title", label: "Task title"), .other("repeatID"), .other("repeatDay"), .other("repeatTitle"),
                .other("plannedFor"), .other("firstDay"), .other("minutes"), .other("goalFor"), .other("remindBefore"),
                .other("doneAt"), .other("addedAt"),
            ]),
    ]

    public static func registerMigrations(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("Planner: create repeats and tasks") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "repeats" (
                        "id" TEXT PRIMARY KEY NOT NULL,
                        "title" TEXT NOT NULL DEFAULT '',
                        "rule" TEXT NOT NULL DEFAULT '',
                        "startsOn" TEXT NOT NULL DEFAULT '',
                        "time" TEXT,
                        "minutes" INTEGER,
                        "remindBefore" INTEGER,
                        "seed" TEXT NOT NULL DEFAULT '',
                        "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "sealedRepeats" (
                        "id" TEXT PRIMARY KEY NOT NULL, "title" TEXT, "rule" TEXT, "startsOn" TEXT, "time" TEXT,
                        "minutes" TEXT, "remindBefore" TEXT, "seed" TEXT, "deletedAt" TEXT
                    ) STRICT;

                    CREATE TABLE "tasks" (
                        "id" TEXT PRIMARY KEY NOT NULL,
                        "repeatID" TEXT,
                        "repeatDay" TEXT,
                        "repeatTitle" TEXT,
                        "title" TEXT NOT NULL DEFAULT '',
                        "plannedFor" TEXT,
                        "firstDay" TEXT,
                        "minutes" INTEGER,
                        "goalFor" TEXT,
                        "remindBefore" INTEGER,
                        "doneAt" TEXT,
                        "addedAt" TEXT,
                        "deletedAt" TEXT
                    ) STRICT;
                    CREATE INDEX "tasks_repeatID_repeatDay" ON "tasks"("repeatID", "repeatDay");
                    -- Finds what isn't done, and what was done lately, among years of done tasks.
                    CREATE INDEX "tasks_doneAt" ON "tasks"("doneAt");
                    CREATE TABLE "sealedTasks" (
                        "id" TEXT PRIMARY KEY NOT NULL, "repeatID" TEXT, "repeatDay" TEXT, "repeatTitle" TEXT, "title" TEXT,
                        "plannedFor" TEXT, "firstDay" TEXT, "minutes" TEXT, "goalFor" TEXT, "remindBefore" TEXT,
                        "doneAt" TEXT, "addedAt" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    """)
        }
    }
}

// MARK: - From a row to what it means

extension PlanItem {
    init(_ row: TaskRow, repeatTitle: String?) {
        self.init(
            id: row.id, title: row.title, when: When(stored: row.plannedFor),
            firstDay: row.firstDay.flatMap { Day($0) },
            minutes: row.minutes.flatMap(Stored.length), goal: row.goalFor.flatMap(Goal.init),
            remindBefore: row.remindBefore.flatMap(Stored.reminder),
            doneAt: row.doneAt.map(Stored.date), addedAt: row.addedAt.map(Stored.date), repeatID: row.repeatID,
            repeatDay: row.repeatDay.flatMap { Day($0) }, repeatTitle: repeatTitle ?? row.repeatTitle)
    }
}

extension TaskRow {
    init(_ item: PlanItem) {
        self.init(
            id: item.id, repeatID: item.repeatID, repeatDay: item.repeatDay?.text, repeatTitle: item.repeatTitle,
            title: item.title, plannedFor: item.when.stored, firstDay: item.firstDay?.text, minutes: item.minutes,
            goalFor: item.goal?.stored, remindBefore: item.remindBefore, doneAt: item.doneAt.map(Stored.text),
            addedAt: item.addedAt.map(Stored.text))
    }

    /// Takes over what's different in `new`, and leaves the rest as it's stored.
    mutating func take(_ new: PlanItem, over old: PlanItem) {
        if new.repeatID != old.repeatID { repeatID = new.repeatID }
        if new.repeatDay != old.repeatDay { repeatDay = new.repeatDay?.text }
        if new.when != old.when { plannedFor = new.when.stored }
        if new.firstDay != old.firstDay { firstDay = new.firstDay?.text }
        if new.minutes != old.minutes { minutes = new.minutes }
        if new.goal != old.goal { goalFor = new.goal?.stored }
        if new.remindBefore != old.remindBefore { remindBefore = new.remindBefore }
        if new.doneAt != old.doneAt { doneAt = new.doneAt.map(Stored.text) }
    }
}

extension Repeat {
    init(_ row: RepeatRow) {
        self.init(
            id: row.id, title: row.title, rule: RepeatRule(stored: row.rule), startsOn: Day(row.startsOn),
            time: row.time.flatMap { TimeOfDay($0) },
            minutes: row.minutes.flatMap(Stored.length), remindBefore: row.remindBefore.flatMap(Stored.reminder))
    }
}

extension RepeatRow {
    init(_ new: Repeat, seed: String) {
        self.init(
            id: new.id, title: new.title, rule: new.rule?.stored ?? "", startsOn: new.startsOn?.text ?? "",
            time: new.time?.text, minutes: new.minutes, remindBefore: new.remindBefore, seed: seed)
    }

    /// Takes over what's different in `new`, and leaves the rest as it's stored.
    mutating func take(_ new: Repeat, over old: Repeat) {
        if new.rule != old.rule { rule = new.rule?.stored ?? "" }
        if new.startsOn != old.startsOn { startsOn = new.startsOn?.text ?? "" }
        if new.time != old.time { time = new.time?.text }
        if new.minutes != old.minutes { minutes = new.minutes }
        if new.remindBefore != old.remindBefore { remindBefore = new.remindBefore }
    }
}

/// How the tables hold what isn't text or a number, and which numbers make sense.
enum Stored {
    /// A date's text sorts by date.
    static func text(_ date: Date) -> String { String.fromDatabaseValue(date.databaseValue) ?? "" }

    /// Any text means that it happened. If it can't be read, it was long ago.
    static func date(_ text: String) -> Date { Date.fromDatabaseValue(text.databaseValue) ?? .distantPast }

    /// Up to a day.
    static func length(_ minutes: Int) -> Int? { (1...24 * 60).contains(minutes) ? minutes : nil }

    /// Up to a week before.
    static func reminder(_ minutes: Int) -> Int? { (0...7 * 24 * 60).contains(minutes) ? minutes : nil }
}
