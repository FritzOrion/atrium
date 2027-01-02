import Foundation
import GRDB
import Planning
import Testing

@testable import Persistence
@testable import Planner
@testable import Sync

/// A device where the owner plans.
struct PlanningDevice: Sendable {
    let device: Device
    let store: PlannerStore
    /// The digits of its edit times and of the IDs it makes.
    private let digits: Digits

    init(in world: World, skew: TimeInterval = 0, random: SeededNumbers = SeededNumbers(state: .random(in: 0 ... .max)))
        throws
    {
        digits = Digits(from: random)
        var migrator = DatabaseMigrator()
        PlannerTables.registerMigrations(in: &migrator)
        device = try world.device(skew: skew, mirror: SealedMirror(PlannerTables.synced), migrator: migrator)
        store = PlannerStore(.init(database: device.database, keys: device.keys, mirror: device.mirror))
        try device.database.write { [digits] in ChangeLog.install(in: $0, random: digits.next) }
    }

    var now: Now {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return Now(device.time, calendar: calendar, dayStart: TimeOfDay(hour: 5)!)
    }

    func agenda() async throws -> Agenda { try await store.agenda(now) }

    func write<Value: Sendable>(_ work: @Sendable (Plans) throws -> Value) async throws -> Value {
        let now = now
        let newID = { @Sendable [digits] in UUID(digits.next(), digits.next()) }
        return try await ChangeLog.$clock.withValue({ now.date }) {
            try await NewID.$make.withValue(newID) { try await store.write(now, work) }
        }
    }

    @discardableResult
    func type(_ text: String) async throws -> SyncedItem {
        let reading = Reading(text, now: now, for: now.today)
        return try await write { try $0.add(reading) }
    }

    func item(_ name: String) async throws -> PlanItem {
        let agenda = try await agenda()
        return try #require((agenda.today + agenda.comingUp + agenda.later).first { $0.name == name })
    }

    func change(_ name: String, _ change: @Sendable (inout PlanItem) -> Void) async throws {
        let item = try await item(name)
        try await write { try $0.change(item, change) }
    }

    /// The texts that Settings would offer the owner, because another one took their place.
    func lostTexts() async throws -> [KeptText] {
        let kept = try await device.keptTexts()
        return try await device.database.read { [mirror = device.mirror] db in
            try kept.map { KeptEntry(text: $0, item: try mirror.now($0.key.column, of: $0.item, in: db)) }
                .filter { !$0.isStillThere }.map(\.text)
        }
    }

    func tick(_ name: String) async throws {
        let now = now
        try await change(name) { $0.setDone(true, now: now) }
    }

    func repeated() async throws -> Repeat { try #require(try await agenda().repeats.first) }
}

@Suite("Planning on two devices", .needsService, .usesService)
struct PlannerCases {
    private let world = World()
    private let mac: PlanningDevice
    private let phone: PlanningDevice
    private let tablet: PlanningDevice

    init() throws {
        // 10:26 in the morning, so that a few hours later it's still the same day.
        world.wait(6 * hour)
        (mac, phone) = (try PlanningDevice(in: world), try PlanningDevice(in: world))
        tablet = try PlanningDevice(in: world)
    }

    private func settle() async throws { try await SyncTests.settle(mac.device, phone.device) }

    /// What both devices show, which must be the same.
    private func today() async throws -> [PlanItem] {
        let (onMac, onPhone) = (try await mac.agenda(), try await phone.agenda())
        #expect(onMac == onPhone)
        #expect(try await phone.lostTexts().isEmpty)
        return onMac.today
    }

    /// What's still to do today on both devices.
    private func open() async throws -> [String] { try await today().filter { !$0.isDone }.map(\.name) }

    @Test("Both do something with the same day before they hear of each other")
    func sameDay() async throws {
        try await mac.type("Take out the trash every day")
        try await settle()
        let now = mac.now
        try await mac.change("Take out the trash") { $0.setDone(true, now: now) }
        world.wait(hour)
        try await phone.change("Take out the trash") { $0.minutes = 45 }
        try await settle()
        let days = try await today()
        #expect(days.count == 1)
        #expect(days.first?.isDone == true && days.first?.minutes == 45)
    }

    @Test("Both wrap up the same evening")
    func sameEvening() async throws {
        try await mac.type("Buy milk")
        try await settle()
        world.wait(day)
        for device in [mac, phone] {
            let milk = try await device.item("Buy milk")
            try await device.write { try $0.wrapUp([(milk, .tomorrow)]) }
            world.wait(minute)
        }
        try await settle()
        world.wait(day)
        let milk = try #require(try await today().first)
        #expect(milk.timesMoved(mac.now) == 2)
    }

    @Test("One moves a task, and the other gives it a time before it hears")
    func whenIsOneThing() async throws {
        try await mac.type("Call Alex")
        try await settle()
        let now = mac.now
        try await mac.change("Call Alex") { $0.plan(for: .day(now.today + 1), now: now) }
        world.wait(minute)
        try await phone.change("Call Alex") { $0.setTime(TimeOfDay(hour: 23), now: now) }
        try await settle()
        // The latest one counts as a whole, so nobody planned "tomorrow at 11 PM".
        #expect(try await today().map(\.when) == [.at(Moment(now.today, TimeOfDay(hour: 23)!))])
    }

    @Test("Each picks three goals before they hear of each other")
    func sixGoals() async throws {
        for number in 1...6 {
            try await mac.type("Task \(number)")
            world.wait(1)
        }
        try await settle()
        for (device, numbers) in [(mac, 1...3), (phone, 4...6)] {
            for number in numbers {
                let item = try await device.item("Task \(number)")
                #expect(try await device.write { try $0.makeGoal(item) })
            }
        }
        try await settle()
        #expect(try await today().count == 6)
        let agenda = try await mac.agenda()
        #expect(agenda.goals.count == 3 && agenda.anyTime.count == 3)
    }

    @Test("One stops what the other just ticked")
    func stopWhatWasTicked() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        let now = phone.now
        try await phone.change("Tidy") { $0.setDone(true, now: now) }
        world.wait(minute)
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        try await settle()
        #expect(try await today().map(\.isDone) == [true])
        world.wait(day)
        #expect(try await today().isEmpty)
    }

    @Test("One erases what the other put back")
    func eraseWhatWasPutBack() async throws {
        try await mac.type("Tidy every day")
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        try await settle()
        let gone = try await mac.write { try $0.letGo() }
        try await phone.write { try $0.putBack(#require(gone.first)) }
        world.wait(minute)
        try await mac.write { try $0.erase(gone) }
        try await settle()
        #expect(try await today().map(\.name) == ["Tidy"])
        #expect(try await mac.agenda().repeats.map(\.title) == ["Tidy"])
    }

    @Test("Both erase the same thing for good")
    func bothErase() async throws {
        try await mac.type("Tidy every day")
        let now = mac.now
        try await mac.change("Tidy") { $0.setDone(true, now: now) }
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        try await settle()
        for device in [mac, phone] {
            try await device.write { try $0.erase(try $0.letGo()) }
            world.wait(minute)
        }
        try await settle()
        // What was done keeps its title.
        #expect(try await today().map(\.name) == ["Tidy"])
        #expect(try await mac.device.count("repeats") == 0)
    }

    @Test("A day that waits to be opened isn't shown as due, and nothing is written over it")
    func waitingDay() async throws {
        try await mac.type("Tidy every day")
        let now = mac.now
        try await mac.change("Tidy") { $0.setDone(true, now: now) }
        try await SyncTests.settle(mac.device, tablet.device)
        let day = try await mac.item("Tidy")
        // As if the tablet had opened what repeats, and not its days yet.
        try await tablet.device.database.write { db in
            try WriteOrigin.$isErasing.withValue(true) { try db.execute(sql: "DELETE FROM tasks") }
            try db.execute(sql: "DELETE FROM erasedRows")
            try db.execute(
                sql: "INSERT INTO unopenedRows (tableName, id) VALUES ('sealedTasks', ?)",
                arguments: [day.id.lowercased])
        }
        #expect(try await tablet.agenda().today.isEmpty)
        let stale = PlanItem(id: day.id, title: "", when: day.when, repeatID: day.repeatID, isStored: false)
        try await tablet.write { try $0.change(stale) { $0.minutes = 45 } }
        #expect(try await tablet.device.count("tasks") == 0)
    }

    // MARK: What repeats, and its days

    @Test("Both make the same task repeat before they hear of each other")
    func bothStartRepeating() async throws {
        try await mac.type("Water the plants")
        try await settle()
        for (device, rule) in [(mac, RepeatRule.daily), (phone, .weekly([(mac.now.today + 2).weekday]))] {
            let plants = try await device.item("Water the plants")
            try await device.write { try $0.startRepeating(plants, rule) }
            world.wait(minute)
        }
        try await settle()
        #expect(try await today().map(\.name) == ["Water the plants"])
        // One thing repeats, by the rule that was chosen last.
        #expect(try await mac.agenda().repeats.count == 1)
        let now = mac.now
        try await mac.change("Water the plants") { $0.setDone(true, now: now) }
        try await settle()
        world.wait(day)
        #expect(try await today().isEmpty)
        world.wait(day)
        #expect(try await today().map(\.name) == ["Water the plants"])

        // Both wrote its title, which is no lost text once the owner has erased it.
        let plants = try await mac.repeated()
        try await mac.write { try $0.stop(plants) }
        try await mac.write { try $0.erase(try $0.letGo()) }
        try await settle()
        #expect(try await today().map(\.name) == ["Water the plants"])
    }

    @Test("Both start what was erased again, from different days of it")
    func bothStartAgain() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        let early = try await mac.item("Tidy")
        try await mac.change("Tidy") { $0.minutes = 45 }
        world.wait(day)
        try await mac.change("Tidy") { $0.minutes = 45 }
        let late = try await mac.item("Tidy")
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        try await mac.write { try $0.erase(try $0.letGo()) }
        try await settle()
        try await mac.write { try $0.startRepeating(late, .daily) }
        world.wait(minute)
        try await phone.write { try $0.startRepeating(early, .daily) }
        try await settle()
        #expect(try await today().count == 1)
        #expect(try await mac.agenda().repeats.count == 1)
    }

    /// What a device that hasn't heard yet does with something that another one erased and started again.
    enum Meanwhile: String, CaseIterable { case startsAgain, putsBack, changesADay, ticksADay }

    @Test("One erases what repeats and starts it again, and the other hasn't heard", arguments: Meanwhile.allCases)
    func erasedAndStartedAgain(_ meanwhile: Meanwhile) async throws {
        try await mac.type("Tidy every day")
        try await mac.change("Tidy") { $0.minutes = 45 }
        try await settle()
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        if [.startsAgain, .putsBack].contains(meanwhile) { try await settle() }
        try await mac.write { try $0.erase(try $0.letGo()) }
        let item = try await mac.item("Tidy")
        try await mac.write { try $0.startRepeating(item, .daily) }
        world.wait(minute)
        switch meanwhile {
        case .startsAgain:
            let item = try await phone.item("Tidy")
            try await phone.write { try $0.startRepeating(item, .daily) }
        case .putsBack: try await phone.write { try $0.putBack(#require(try $0.letGo().first)) }
        case .changesADay:
            world.wait(day)
            try await phone.change("Tidy") { $0.minutes = 60 }
        case .ticksADay:
            world.wait(day)
            try await phone.tick("Tidy")
        }
        try await settle()
        #expect(try await mac.agenda().repeats.map(\.title) == ["Tidy"])
        #expect(try await open() == (meanwhile == .ticksADay ? [] : ["Tidy"]))
        world.wait(day)
        #expect(try await open() == ["Tidy"])
    }

    @Test(
        "What one erased and started again repeats as they chose, though the other still has the old one",
        arguments: [true, false])
    func startedAgainMeanwhile(hasHeardOfTheStop: Bool) async throws {
        try await mac.type("Tidy every day at 7pm")
        try await mac.change("Tidy") { $0.minutes = 45 }
        try await settle()
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        if hasHeardOfTheStop { try await settle() }
        world.wait(minute)
        try await mac.write { try $0.erase(try $0.letGo()) }
        let now = mac.now
        try await mac.change("Tidy") { $0.setTime(nil, now: now) }
        let item = try await mac.item("Tidy")
        try await mac.write { try $0.startRepeating(item, .weekly([now.today.weekday, (now.today + 1).weekday])) }
        // The other one does nothing but sync, and holds older values of all of it.
        try await settle()
        #expect(try await open() == ["Tidy"])
        let again = try await phone.repeated()
        #expect(again.title == "Tidy" && again.time == nil)
        #expect(again.rule == .weekly([now.today.weekday, (now.today + 1).weekday]))
        #expect(try await phone.write { try $0.letGo() }.isEmpty)
        world.wait(day)
        #expect(try await open() == ["Tidy"])
    }

    @Test("What one renamed, erased and started again has its new name, though the other still has the old one")
    func startedAgainWithANewName() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        world.wait(minute)
        let tidy = try await mac.repeated()
        try await mac.change("Tidy") { $0.minutes = 45 }
        // Atrium can't change a title yet.
        try await mac.device.database.write { try $0.execute(sql: "UPDATE tasks SET title = 'Tidy the desk'") }
        try await mac.write {
            try $0.stop(tidy)
            try $0.erase(try $0.letGo())
        }
        let item = try await mac.item("Tidy the desk")
        try await mac.write { try $0.startRepeating(item, .daily) }
        try await settle()
        for device in [mac, phone] {
            #expect(try await device.agenda().repeats.map(\.title) == ["Tidy the desk"])
        }
    }

    @Test("What one starts stays, though the other had started and stopped it before", arguments: [false, true])
    func startedAfterAStop(erases: Bool) async throws {
        try await mac.type("Tidy")
        try await settle()
        let now = mac.now
        try await mac.change("Tidy") {
            $0.setTime(TimeOfDay(hour: 19), now: now)
            $0.minutes = 45
        }
        let item = try await mac.item("Tidy")
        try await mac.write { try $0.startRepeating(item, .weekly([.tuesday])) }
        world.wait(hour)
        let tidy = try await mac.repeated()
        try await mac.write {
            try $0.stop(tidy)
            if erases { try $0.erase(try $0.letGo()) }
        }
        world.wait(hour)
        // The phone hasn't heard of any of it, and its task has no time.
        let same = try await phone.item("Tidy")
        try await phone.write { try $0.startRepeating(same, .daily) }
        try await settle()
        for device in [mac, phone] {
            let repeats = try await device.agenda().repeats
            #expect(repeats.map(\.title) == ["Tidy"])
            #expect(repeats.first?.rule == .daily && repeats.first?.time == nil && repeats.first?.minutes == nil)
            #expect(try await device.lostTexts().isEmpty)
        }
        world.wait(day)
        #expect(try await open() == ["Tidy"])
    }

    @Test("A day that one moved ahead survives what the other does without having heard", arguments: [true, false])
    func movedAheadMeanwhile(stops: Bool) async throws {
        // The clock of the one that moved them is behind, so its edits come right after what they replace.
        let slow = try PlanningDevice(in: world, skew: -10 * minute)
        let titles = (1...8).map { "Practice \($0)" }
        let now = mac.now
        for title in titles {
            try await mac.type(title + " every day")
            try await mac.change(title) { $0.setTime(TimeOfDay(hour: 20), now: now) }
        }
        try await SyncTests.settle(mac.device, slow.device)
        world.wait(minute)
        let saturday = try When.at(Moment(now.today + 2, #require(TimeOfDay(hour: 10))))
        for title in titles { try await slow.change(title) { $0.plan(for: saturday, now: now) } }
        world.wait(day)
        let later = mac.now
        for repeated in try await mac.agenda().repeats {
            try await mac.write {
                if stops {
                    try $0.stop(repeated)
                } else {
                    try $0.change(repeated) { $0.change(rule: .weekly([.monday]), now: later) }
                }
            }
        }
        try await SyncTests.settle(mac.device, slow.device)
        for device in [mac, slow] {
            let agenda = try await device.agenda()
            #expect(Set((agenda.today + agenda.comingUp).filter { $0.when == saturday }.map(\.name)) == Set(titles))
        }
    }

    @Test("An old screen that changes a day's length doesn't bring it back after a tick")
    func oldScreenOfATickedDay() async throws {
        try await mac.type("Water the plants")
        try await settle()
        let onMac = try await mac.item("Water the plants")
        try await mac.write { try $0.startRepeating(onMac, .daily) }
        world.wait(day)
        let onPhone = try await phone.item("Water the plants")
        try await phone.write { try $0.startRepeating(onPhone, .daily) }
        world.wait(hour)
        try await phone.tick("Water the plants")
        try await mac.change("Water the plants") { $0.remindBefore = 5 }
        let screen = try await mac.item("Water the plants")
        try await settle()
        #expect(try await open() == [])
        try await mac.write { try $0.change(screen) { $0.minutes = 45 } }
        #expect(try await mac.agenda().today.filter { !$0.isDone }.isEmpty)
    }

    @Test("What the owner chose in the evening counts, though the other moved it earlier")
    func choseInTheEvening() async throws {
        try await mac.type("Practice piano")
        try await settle()
        let (now, screen) = (phone.now, try await mac.agenda())
        try await phone.change("Practice piano") { $0.plan(for: .day(now.today + 3), now: now) }
        world.wait(hour)
        try await mac.write { try $0.wrapUp([(screen.today[0], .tomorrow)]) }
        try await settle()
        #expect(try await phone.agenda().comingUp.map(\.when) == [.day(now.today + 1)])
    }

    /// What the other device does with its own row of a day that was ticked.
    enum OtherRow: CaseIterable { case changesIt, movesItAhead }

    @Test("A tick counts for the day, whichever row holds it", arguments: [true, false], OtherRow.allCases)
    func tickedElsewhere(ticksTheTask: Bool, other: OtherRow) async throws {
        try await mac.type("Water the plants")
        try await settle()
        let onMac = try await mac.item("Water the plants")
        try await mac.write { try $0.startRepeating(onMac, .daily) }
        world.wait(day)
        // For the phone, the task itself is today's. For the Mac, it was yesterday's.
        let onPhone = try await phone.item("Water the plants")
        try await phone.write { try $0.startRepeating(onPhone, .daily) }
        world.wait(hour)
        try await (ticksTheTask ? phone : mac).tick("Water the plants")
        try await (ticksTheTask ? mac : phone).change("Water the plants") { [now = mac.now] in
            switch other {
            case .changesIt: $0.minutes = 45
            case .movesItAhead: $0.plan(for: .day(now.today + 3), now: now)
            }
        }
        try await settle()
        #expect(try await open() == [])
        #expect(try await mac.agenda().comingUp.isEmpty)
    }

    @Test("A tick counts after the other stopped it and started it again")
    func tickedAfterRestart() async throws {
        try await mac.type("Water the plants every day")
        try await settle()
        let plants = try await phone.repeated()
        try await phone.write { try $0.stop(plants) }
        world.wait(day)
        let item = try await phone.item("Water the plants")
        try await phone.write { try $0.startRepeating(item, .daily) }
        world.wait(hour)
        try await mac.tick("Water the plants")
        try await settle()
        #expect(try await open() == [])
    }

    @Test("Both stop the same thing, a day apart")
    func bothStop() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        for device in [mac, phone] {
            let tidy = try await device.repeated()
            try await device.write { try $0.stop(tidy) }
            world.wait(day)
        }
        try await settle()
        #expect(try await today().count == 1)
    }

    @Test("One stops what the other still uses for days")
    func stopsMeanwhile() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        for _ in 0..<4 {
            world.wait(day)
            try await phone.change("Tidy") { $0.minutes = 45 }
        }
        try await settle()
        #expect(try await today().count == 1)
        // Once it's done, the days before it don't come back one by one.
        let now = mac.now
        try await mac.change("Tidy") { $0.setDone(true, now: now) }
        try await settle()
        #expect(try await today().map(\.isDone) == [true])
    }

    @Test("A day that one erased stays erased, though the other stored it meanwhile")
    func erasedDay() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        let tidy = try await mac.item("Tidy")
        try await mac.write { try $0.letGo([tidy]) }
        try await mac.write { try $0.erase(try $0.letGo()) }
        world.wait(minute)
        // A new rule stores the day that's due, and the owner didn't change anything about it.
        let (repeated, now) = (try await phone.repeated(), phone.now)
        try await phone.write {
            try $0.change(repeated) { $0.change(rule: .weekly([(now.today + 3).weekday]), now: now) }
        }
        try await settle()
        #expect(try await today().isEmpty)
    }

    @Test("A day keeps its title when what it's a day of is erased on another device")
    func titleOfADay() async throws {
        try await mac.type("Tidy every day")
        try await SyncTests.settle(mac.device, phone.device, tablet.device)
        let stale = try await phone.item("Tidy")
        // The tablet stored the same day, and hasn't told anyone yet.
        try await tablet.change("Tidy") { $0.minutes = 45 }
        world.wait(minute)
        let tidy = try await mac.repeated()
        try await mac.write { try $0.stop(tidy) }
        try await mac.write { try $0.erase(try $0.letGo()) }
        try await settle()
        let now = phone.now
        try await phone.write { try $0.change(stale) { $0.setDone(true, now: now) } }
        try await SyncTests.settle(mac.device, phone.device, tablet.device)
        let days = try await today()
        #expect(days.map(\.name) == ["Tidy"])
        #expect(days.first?.isDone == true && days.first?.minutes == 45)
    }

    @Test("One puts back a task that the other put back and planned", arguments: [true, false])
    func bothPutBack(hasDay: Bool) async throws {
        try await mac.type("Dentist on Monday at 9")
        let dentist = try await mac.item("Dentist")
        try await mac.write { try $0.letGo([dentist]) }
        try await settle()
        let old = try await phone.write { try $0.letGo() }
        try await mac.write { try $0.putBack(#require(try $0.letGo().first)) }
        let planned = hasDay ? When.at(Moment(mac.now.today + 9, TimeOfDay(hour: 9)!)) : .later
        let now = mac.now
        try await mac.change("Dentist") { $0.plan(for: planned, now: now) }
        try await settle()
        world.wait(minute)
        try await phone.write { try $0.putBack(#require(old.first)) }
        try await settle()
        #expect(try await today().isEmpty)
        #expect(try await mac.item("Dentist").when == planned)
    }

    // MARK: When the service or a device goes back in time

    @Test("What was done to a day is still done after the service went back in time")
    func rewind() async throws {
        try await mac.type("Tidy every day")
        try await settle()
        try await world.service.copy()
        let now = mac.now
        try await mac.change("Tidy") { $0.setDone(true, now: now) }
        world.wait(minute)
        try await phone.change("Tidy") { $0.minutes = 45 }
        try await settle()
        try await world.service.rewind()
        try await SyncTests.settle(phone.device, mac.device)
        let days = try await today()
        #expect(days.map(\.isDone) == [true] && days.first?.minutes == 45)
    }

    @Test("A device that was restored from a backup doesn't undo what was done since")
    func backup() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "atrium-plans-\(UUID()).ab1")
        defer { try? FileManager.default.removeItem(at: file) }
        for text in ["Tidy every day", "Walk every day"] { try await mac.type(text) }
        try await settle()
        try await mac.device.backup.write(to: file)
        let now = mac.now
        try await mac.change("Tidy") { $0.setDone(true, now: now) }
        let walk = try await mac.item("Walk")
        try await mac.write { try $0.letGo([walk]) }
        try await mac.write { try $0.erase(try $0.letGo()) }
        try await settle()
        world.wait(minute)
        try await tablet.device.backup.restore(from: file)
        #expect(try await tablet.agenda().today.count == 2)
        try await tablet.change("Tidy") { $0.minutes = 45 }
        try await SyncTests.settle(tablet.device, mac.device, phone.device)
        let days = try await today()
        #expect(days.map(\.name) == ["Tidy"] && days.first?.isDone == true && days.first?.minutes == 45)
        #expect(try await tablet.agenda() == mac.agenda())
    }
}
