import Foundation
import GRDB
import Planning
import SQLiteData
import Sealing
import Testing

@testable import Persistence
@testable import Planner

/// A device's planner in a throwaway database, on Thursday, March 4, 2027, at 10:20.
@MainActor
final class PlannerFixture {
    let opened: SharedDatabase.Opened
    let store: PlannerStore
    var time = "2027-03-04T10:20" { didSet { seconds = 0 } }
    /// Each thing that the owner types comes a second after the last.
    private var seconds = 0.0

    init(key: ContentKey = .generate()) throws {
        let keys = SealingKeys(Keyring(current: key))
        let mirror = SealedMirror(PlannerTables.synced)
        var migrator = DatabaseMigrator()
        PlannerTables.registerMigrations(in: &migrator)
        let database = try AtriumDatabase.open(
            at: URL(filePath: "/unused/in/tests.sqlite"), keys: keys, migrator: migrator, mirror: mirror)
        opened = SharedDatabase.Opened(database: database, keys: keys, mirror: mirror)
        store = PlannerStore(opened)
    }

    var now: Now { Now(date(time) + seconds, calendar: .utc, dayStart: fiveAM) }

    func write<Value: Sendable>(_ work: @Sendable (Plans) throws -> Value) async throws -> Value {
        let now = now
        return try await ChangeLog.$clock.withValue({ now.date }) { try await store.write(now, work) }
    }

    func agenda() async throws -> Agenda { try await store.agenda(now) }

    /// Adds what the owner types, for today.
    @discardableResult
    func type(_ text: String) async throws -> SyncedItem {
        let reading = Reading(text, now: now, for: now.today)
        defer { seconds += 1 }
        return try await write { try $0.add(reading) }
    }

    /// The one with this title, wherever it is.
    func item(_ name: String) async throws -> PlanItem {
        let agenda = try await agenda()
        return try #require(
            (agenda.today + agenda.comingUp + agenda.later).first { $0.name == name }, "\(name) isn't there")
    }

    func change(_ name: String, _ change: @Sendable (inout PlanItem) -> Void) async throws {
        let item = try await item(name)
        try await write { try $0.change(item, change) }
    }

    func tick(_ name: String) async throws {
        let now = now
        try await change(name) { $0.setDone(true, now: now) }
    }

    func today() async throws -> [String] { try await agenda().today.map(\.name) }

    func texts(_ sql: String) async throws -> [String?] {
        try await opened.database.read { try Optional<String>.fetchAll($0, sql: sql) }
    }

    func count(_ table: String) async throws -> Int {
        try await texts("SELECT CAST(id AS TEXT) FROM \"\(table)\"").count
    }
}

let thursday = day("2027-03-04")

func day(_ text: String) -> Day {
    guard let day = Day(text) else { fatalError("Not a day: \(text)") }
    return day
}

func at(_ text: String) -> When {
    guard let moment = Moment(text) else { fatalError("Not a moment: \(text)") }
    return .at(moment)
}

func date(_ text: String) -> Date {
    guard let date = ISO8601DateFormatter().date(from: text + ":00Z") else { fatalError("Not a date: \(text)") }
    return date
}

var fiveAM: TimeOfDay {
    guard let time = TimeOfDay(hour: 5) else { fatalError("5 AM is a time") }
    return time
}

extension Calendar {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
}
