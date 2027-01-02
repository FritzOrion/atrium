import Foundation
import GRDB
import Planning
import SQLiteData
import Sealing
import Testing

@testable import Persistence
@testable import Planner

@Suite("What the owner plans, in the database")
@MainActor
struct PlannerStoreTests {
    private let planner: PlannerFixture

    init() throws {
        planner = try PlannerFixture()
    }

    // MARK: Tasks

    @Test("What the owner types is where they said")
    func typing() async throws {
        for text in ["Call Alex at 3pm", "Buy milk", "Pack tomorrow", "Dentist on Monday at 9"] {
            try await planner.type(text)
        }
        let agenda = try await planner.agenda()
        #expect(agenda.timeline.map(\.name) == ["Call Alex"])
        #expect(agenda.anyTime.map(\.name) == ["Buy milk"])
        #expect(agenda.comingUp.map(\.name) == ["Pack", "Dentist"])
        #expect(agenda.comingUp.map(\.when) == [.day(thursday + 1), at("2027-03-08T09:00")])
        #expect(agenda.today.allSatisfy { $0.remindBefore == 10 && $0.firstDay == thursday })
    }

    @Test("Everything comes back from the database as it was")
    func roundTrip() async throws {
        try await planner.type("Finish the proposal")
        let before = try await planner.item("Finish the proposal")
        try await planner.change("Finish the proposal") { item in
            item.makeGoal(place: 2, now: Now(date("2027-03-04T10:20"), calendar: .utc, dayStart: fiveAM))
            item.minutes = 90
            item.remindBefore = nil
        }
        try await planner.tick("Finish the proposal")
        let after = try await planner.item("Finish the proposal")
        #expect(after.id == before.id && after.firstDay == thursday)
        #expect(after.goal == Goal(thursday, place: 2) && after.minutes == 90 && after.remindBefore == nil)
        #expect(after.addedAt == date("2027-03-04T10:20") && after.doneAt == date("2027-03-04T10:20") + 1)
    }

    @Test("What isn't done is still there the next day, and a year later")
    func nextDay() async throws {
        try await planner.type("Buy milk")
        try await planner.type("Call Alex at 3pm")
        try await planner.tick("Call Alex")
        planner.time = "2027-03-05T07:00"
        #expect(try await planner.today() == ["Buy milk"])
        #expect(try await planner.item("Buy milk").timesMoved(planner.now) == 1)
        planner.time = "2028-03-05T07:00"
        #expect(try await planner.today() == ["Buy milk"])
    }

    @Test("A change from an old screen leaves the rest alone")
    func staleScreen() async throws {
        try await planner.type("Buy milk")
        let stale = try await planner.item("Buy milk")
        try await planner.change("Buy milk") { $0.minutes = 15 }
        let now = planner.now
        try await planner.write { try $0.change(stale) { $0.setDone(true, now: now) } }
        let item = try await planner.item("Buy milk")
        #expect(item.isDone && item.minutes == 15)
    }

    @Test("A newer Atrium's values stay until the owner changes them")
    func newerValues() async throws {
        try await planner.type("Buy milk")
        try await planner.opened.database.write {
            try $0.execute(
                sql: "UPDATE tasks SET plannedFor = '2027-W09', goalFor = 'week 9', minutes = 100000, doneAt = 'soon'")
            try $0.execute(sql: "UPDATE tasks SET doneAt = NULL")
        }
        #expect(try await planner.agenda().later.map(\.name) == ["Buy milk"])
        try await planner.change("Buy milk") { $0.remindBefore = 60 }
        #expect(
            try await planner.texts("SELECT plannedFor || goalFor || minutes FROM tasks") == ["2027-W09week 9100000"])
        try await planner.change("Buy milk") { $0.minutes = 45 }
        #expect(try await planner.texts("SELECT CAST(minutes AS TEXT) FROM tasks") == ["45"])
    }

    @Test("Three goals at most")
    func threeGoals() async throws {
        for text in ["One", "Two", "Three", "Four"] { try await planner.type(text) }
        var hadRoom: [Bool] = []
        for text in ["Two", "One", "Four", "Three", "One"] {
            let item = try await planner.item(text)
            hadRoom.append(try await planner.write { try $0.makeGoal(item) })
        }
        #expect(hadRoom == [true, true, true, false, true])
        #expect(try await planner.agenda().goals.map(\.name) == ["Two", "One", "Four"])

        try await planner.change("Two") { $0.goal = nil }
        let three = try await planner.item("Three")
        #expect(try await planner.write { try $0.makeGoal(three) })
        #expect(try await planner.agenda().goals.map(\.name) == ["One", "Four", "Three"])
    }

    @Test("Goals are fit around the rest of the day")
    func placingGoals() async throws {
        for text in ["One", "Two", "Lunch at noon"] { try await planner.type(text) }
        for text in ["One", "Two"] {
            let item = try await planner.item(text)
            try await planner.write { _ = try $0.makeGoal(item) }
        }
        try await planner.write { try $0.placeGoals() }
        #expect(try await planner.agenda().timeline.map(\.name) == ["One", "Lunch", "Two"])
        #expect(try await planner.agenda().goals.map(\.when) == [at("2027-03-04T10:30"), at("2027-03-04T12:30")])
    }

    // MARK: The evening

    @Test("The wrap-up does what the owner chose")
    func wrapUp() async throws {
        for text in ["One", "Two", "Three", "Water the plants every Thursday", "Four", "Tidy every day"] {
            try await planner.type(text)
        }
        planner.time = "2027-03-04T20:00"
        let evening = try await planner.agenda().evening
        #expect(evening.comesBack.map(\.name) == ["Tidy"])
        #expect(evening.leftOver.map(\.name) == ["One", "Two", "Three", "Four", "Water the plants"])
        let choices = zip(evening.leftOver, [LeftOver.tomorrow, .later, .letGo, nil, .skip])
            .compactMap { item, choice in choice.map { (item: item, choice: $0) } }
        try await planner.write { try $0.wrapUp(choices) }

        #expect(try await planner.today() == ["Four", "Tidy"])
        #expect(try await planner.agenda().comingUp.map(\.name) == ["One"])
        #expect(try await planner.agenda().later.map(\.name) == ["Two"])
        #expect(try await planner.write { try $0.letGo() }.map(\.title) == ["Three"])
        planner.time = "2027-03-05T08:00"
        #expect(try await planner.today() == ["One", "Four", "Tidy"])
        planner.time = "2027-03-11T08:00"
        #expect(try await planner.today().contains("Water the plants"))
    }

    @Test("An old wrap-up leaves what was planned since alone")
    func oldWrapUp() async throws {
        for text in ["One", "Two", "Three", "Four"] { try await planner.type(text) }
        let left = try await planner.agenda().evening.leftOver
        // Another device did one, moved one and let go of one, and this one's screen doesn't show it yet.
        try await planner.tick("One")
        let now = planner.now
        try await planner.change("Two") { $0.plan(for: at("2027-03-20T09:00"), now: now) }
        let three = try await planner.item("Three")
        try await planner.write { try $0.letGo([three]) }
        try await planner.write { try $0.wrapUp(left.map { ($0, .tomorrow) }) }

        #expect(try await planner.item("One").isDone)
        #expect(try await planner.item("Two").when == at("2027-03-20T09:00"))
        #expect(try await planner.write { try $0.letGo() }.map(\.title) == ["Three"])
        #expect(try await planner.item("Four").when == .day(thursday + 1))
    }

    @Test("A task can't be skipped, so it's for tomorrow")
    func skippingATask() async throws {
        try await planner.type("Buy milk")
        let milk = try await planner.item("Buy milk")
        try await planner.write { try $0.wrapUp([(milk, .skip)]) }
        #expect(try await planner.agenda().comingUp.map(\.name) == ["Buy milk"])
    }

    // MARK: What repeats

    @Test("A day of what repeats is written only when the owner does something with it")
    func writtenOnTouch() async throws {
        try await planner.type("Take out the trash every Thursday at 7pm")
        #expect(try await planner.agenda().timeline.map(\.name) == ["Take out the trash"])
        #expect(try await planner.count("tasks") == 0)
        try await planner.tick("Take out the trash")
        #expect(try await planner.agenda().today.map(\.isDone) == [true])
        #expect(try await planner.texts("SELECT title || plannedFor FROM tasks") == ["2027-03-04T19:00"])

        planner.time = "2027-03-10T10:00"
        #expect(try await planner.today() == [])
        planner.time = "2027-03-13T10:00"
        #expect(try await planner.today() == ["Take out the trash"])
        #expect(try await planner.item("Take out the trash").timesMoved(planner.now) == 2)
        // It waits, and never piles up.
        planner.time = "2027-04-20T10:00"
        #expect(try await planner.today() == ["Take out the trash"])
        #expect(try await planner.count("tasks") == 1)
    }

    @Test("Moving one day leaves the others")
    func movingOne() async throws {
        try await planner.type("Tidy every day")
        try await planner.change("Tidy") {
            $0.plan(for: at("2027-03-04T21:00"), now: Now(date("2027-03-04T10:20"), calendar: .utc, dayStart: fiveAM))
        }
        #expect(try await planner.agenda().timeline.map(\.when) == [at("2027-03-04T21:00")])
        planner.time = "2027-03-05T08:00"
        #expect(try await planner.agenda().today.map(\.when) == [.day(thursday + 1)])
    }

    @Test("An old screen changes the day that's already there")
    func staleDay() async throws {
        try await planner.type("Tidy every day")
        let stale = try await planner.item("Tidy")
        try await planner.tick("Tidy")
        try await planner.write { try $0.change(stale) { $0.minutes = 45 } }
        #expect(try await planner.count("tasks") == 1)
        let item = try await planner.item("Tidy")
        #expect(item.isDone && item.minutes == 45)
    }

    @Test("An old screen can still tick a day of what was erased")
    func erasedRepeat() async throws {
        try await planner.type("Tidy every day")
        let stale = try await planner.item("Tidy")
        let erased = LetGo(item: .repeated(try #require(stale.repeatID)), title: "Tidy")
        try await planner.opened.database.write { [mirror = planner.opened.mirror] db in
            try mirror.moveToTrash([erased.item], in: db)
            try mirror.erase([erased.item], in: db)
        }
        let now = planner.now
        try await planner.write { try $0.change(stale) { $0.setDone(true, now: now) } }
        #expect(try await planner.agenda().today.map(\.name) == ["Tidy"])
        #expect(try await planner.agenda().today.map(\.isDone) == [true])
    }

    @Test("A task that starts to repeat stays today")
    func startsToRepeat() async throws {
        try await planner.type("Water the plants at 6pm")
        let item = try await planner.item("Water the plants")
        try await planner.write { try $0.startRepeating(item, .weekly([.thursday])) }
        #expect(try await planner.today() == ["Water the plants"])
        try await planner.tick("Water the plants")
        planner.time = "2027-03-11T09:00"
        #expect(try await planner.agenda().timeline.map(\.when) == [at("2027-03-11T18:00")])
    }

    @Test("A task that repeats already takes the new rule")
    func startsToRepeatTwice() async throws {
        try await planner.type("Water the plants")
        // The second tap comes from a screen that doesn't show yet that it repeats.
        let item = try await planner.item("Water the plants")
        try await planner.write { try $0.startRepeating(item, .daily) }
        try await planner.write { try $0.startRepeating(item, .weekly([.saturday])) }
        #expect(try await planner.agenda().repeats.map(\.rule) == [.weekly([.saturday])])
        try await planner.tick("Water the plants")
        planner.time = "2027-03-05T10:00"
        #expect(try await planner.today() == [])
        planner.time = "2027-03-06T10:00"
        #expect(try await planner.today() == ["Water the plants"])
    }

    @Test("What was stopped can start to repeat again")
    func startsAgain() async throws {
        let now = planner.now
        try await planner.type("Water the plants")
        for _ in 0..<3 {
            let item = try await planner.item("Water the plants")
            try await planner.write { try $0.startRepeating(item, .daily) }
            let plants = try #require(try await planner.agenda().repeats.first)
            #expect(plants.title == "Water the plants")
            try await planner.write { try $0.stop(plants) }
            #expect(try await planner.today() == ["Water the plants"])
        }
        // It's the same one each time, so the list of what was let go of has it once.
        #expect(try await planner.write { try $0.letGo() }.count == 1)
        try await planner.change("Water the plants") { $0.setTime(TimeOfDay(hour: 18), now: now) }
        let item = try await planner.item("Water the plants")
        try await planner.write { try $0.startRepeating(item, .weekly([.friday])) }
        let plants = try #require(try await planner.agenda().repeats.first)
        #expect(plants.rule == .weekly([.friday]) && plants.time == TimeOfDay(hour: 18))
        #expect(plants.startsOn == thursday + 1)
        #expect(try await planner.write { try $0.letGo() }.isEmpty)

        // Once it was erased, it comes back as itself. Another device that hasn't heard of that still means the same one.
        try await planner.write { try $0.stop(plants) }
        try await planner.write { try $0.erase(try $0.letGo()) }
        let again = try await planner.item("Water the plants")
        try await planner.write { try $0.startRepeating(again, .daily) }
        #expect(try await planner.agenda().repeats.map(\.id) == [plants.id])
        #expect(try await planner.agenda().repeats.map(\.title) == ["Water the plants"])
    }

    @Test("A task waits while the repeating thing it belongs to can't be opened")
    func waitsToBeOpened() async throws {
        try await planner.type("Tidy every day")
        try await planner.change("Tidy") { $0.minutes = 45 }
        let item = try await planner.item("Tidy")
        try await planner.opened.database.write { db in
            try WriteOrigin.$isSyncing.withValue(true) { try db.execute(sql: "DELETE FROM repeats") }
            try db.execute(
                sql: "INSERT INTO unopenedRows (tableName, id) VALUES ('sealedRepeats', ?)",
                arguments: [item.repeatID?.uuidString.lowercased()])
        }
        await #expect(throws: NotOpenedYetError.self) {
            try await planner.write { try $0.startRepeating(item, .daily) }
        }
        #expect(try await planner.texts("SELECT id FROM repeats") == [])
    }

    @Test("An earlier day that the owner brings to today shows, though they did a later one")
    func bringsBack() async throws {
        try await planner.type("Practice piano every day")
        let now = planner.now
        try await planner.change("Practice piano") { $0.plan(for: .day(now.today + 4), now: now) }
        planner.time = "2027-03-05T10:00"
        try await planner.tick("Practice piano")
        let friday = planner.now
        let moved = try #require(try await planner.agenda().comingUp.first)
        try await planner.write { try $0.change(moved) { $0.plan(for: .day(friday.today), now: friday) } }
        #expect(try await planner.agenda().today.filter { !$0.isDone }.map(\.id) == [moved.id])
        // It makes way for the next one all the same.
        planner.time = "2027-03-06T10:00"
        #expect(try await planner.today() == ["Practice piano"])
        #expect(try await planner.agenda().today.first?.id != moved.id)
        try await planner.tick("Practice piano")
        #expect(try await planner.agenda().today.map(\.isDone) == [true])
    }

    @Test(
        "A day that the owner brought to today shows after that day's own, which they tick before or after",
        arguments: [true, false])
    func bringsBackBefore(ticksFirst: Bool) async throws {
        try await planner.type("Practice piano every day")
        let now = planner.now
        try await planner.change("Practice piano") { $0.plan(for: .day(now.today + 4), now: now) }
        planner.time = "2027-03-05T10:00"
        let (friday, moved) = (planner.now, try #require(try await planner.agenda().comingUp.first))
        if ticksFirst { try await planner.tick("Practice piano") }
        try await planner.write { try $0.change(moved) { $0.plan(for: .day(friday.today), now: friday) } }
        if !ticksFirst { try await planner.tick("Practice piano") }
        #expect(try await planner.agenda().today.filter { !$0.isDone }.map(\.id) == [moved.id])
    }

    @Test("A day that the owner moved past the next one is there on its new day", arguments: [false, true])
    func movesPastTheNext(changesRule: Bool) async throws {
        try await planner.type("Gym every Thursday and Friday")
        let now = planner.now
        let saturday = try When.at(Moment(now.today + 2, #require(TimeOfDay(hour: 18))))
        try await planner.change("Gym") { $0.plan(for: saturday, now: now) }
        // Nobody touched Friday's.
        planner.time = "2027-03-06T10:00"
        #expect(try await planner.agenda().timeline.map(\.when) == [saturday])
        if changesRule {
            let (gym, later) = (try #require(try await planner.agenda().repeats.first), planner.now)
            try await planner.write { try $0.change(gym) { $0.change(rule: .weekly([.monday]), now: later) } }
        }
        try await planner.tick("Gym")
        // Friday's is still to do, unless it ended with the old rule.
        #expect(try await planner.agenda().today.filter { !$0.isDone }.count == (changesRule ? 0 : 1))
    }

    @Test("An earlier day that the owner puts back shows, though they did a later one")
    func putsBackEarlierDay() async throws {
        try await planner.type("Take out the trash every Thursday")
        let first = try await planner.item("Take out the trash")
        try await planner.write { try $0.letGo([first]) }
        planner.time = "2027-03-11T10:00"
        try await planner.tick("Take out the trash")
        try await planner.write { try $0.putBack(#require(try $0.letGo().first)) }
        #expect(try await planner.agenda().today.filter { !$0.isDone }.map(\.id) == [first.id])
    }

    @Test("A day that was put off to the next one doesn't come back once that's done")
    func putOffADay() async throws {
        try await planner.type("Tidy every day")
        let now = planner.now
        try await planner.change("Tidy") { $0.plan(for: .day(now.today + 1), now: now) }
        planner.time = "2027-03-05T10:00"
        #expect(try await planner.today() == ["Tidy"])
        try await planner.tick("Tidy")
        #expect(try await planner.agenda().today.allSatisfy(\.isDone))
    }

    @Test("A task whose repeating thing is still on its way starts the same one")
    func onItsWay() async throws {
        try await planner.type("Water the plants")
        let id = UUID()
        try await planner.opened.database.write {
            try $0.execute(sql: "UPDATE tasks SET repeatID = ?", arguments: [id.uuidString.lowercased()])
        }
        let item = try await planner.item("Water the plants")
        try await planner.write { try $0.startRepeating(item, .daily) }
        #expect(try await planner.agenda().repeats.map(\.id) == [id])
    }

    @Test("Once the owner saw to a day, the ones before it don't come back")
    func daysBefore() async throws {
        try await planner.type("Tidy every day")
        for time in ["2027-03-04T10:00", "2027-03-05T10:00", "2027-03-06T10:00"] {
            planner.time = time
            try await planner.change("Tidy") { $0.minutes = 45 }
        }
        // Another device changed the rule, without having seen these days.
        try await planner.opened.database.write {
            try $0.execute(sql: "UPDATE repeats SET rule = 'weekly 3', startsOn = '2027-03-06'")
        }
        #expect(try await planner.agenda().today.map(\.repeatDay) == [thursday + 2])
        try await planner.tick("Tidy")
        #expect(try await planner.agenda().today.map(\.isDone) == [true])
        planner.time = "2027-03-07T10:00"
        #expect(try await planner.today() == [])
    }

    @Test("A day that made way doesn't come back, whatever happens to the later one")
    func madeWay() async throws {
        for planned in [When.day(thursday + 9), .later, nil] {
            let planner = try PlannerFixture()
            try await planner.type("Tidy every day")
            try await planner.change("Tidy") { $0.minutes = 45 }
            planner.time = "2027-03-05T10:00"
            let (tidy, now) = (try #require(try await planner.agenda().repeats.first), planner.now)
            try await planner.write { try $0.stop(tidy) }
            let today = try await planner.item("Tidy")
            #expect(today.repeatDay == thursday + 1)
            if let planned {
                try await planner.write { try $0.change(today) { $0.plan(for: planned, now: now) } }
            } else {
                try await planner.write { try $0.letGo([today]) }
                try await planner.write { try $0.erase(try $0.letGo()) }
            }
            #expect(try await planner.today() == [])
        }
    }

    @Test("A rule or a start that this Atrium can't read can be replaced")
    func unreadableRepeat() async throws {
        try await planner.type("Tidy every day")
        try await planner.opened.database.write {
            try $0.execute(sql: "UPDATE repeats SET rule = 'every 3 days', startsOn = '2027-W09'")
        }
        #expect(try await planner.today() == [])
        let tidy = try #require(try await planner.agenda().repeats.first)
        let now = planner.now
        try await planner.write { try $0.change(tidy) { $0.change(rule: .daily, now: now) } }
        #expect(try await planner.today() == ["Tidy"])
    }

    @Test("A new rule leaves today alone")
    func newRule() async throws {
        try await planner.type("Tidy every day")
        planner.time = "2027-03-05T10:00"
        try await planner.change("Tidy") { $0.minutes = 45 }
        planner.time = "2027-03-06T10:00"
        let tidy = try #require(try await planner.agenda().repeats.first)
        let now = planner.now
        try await planner.write { try $0.change(tidy) { $0.change(rule: .weekly([.tuesday]), now: now) } }
        // Today's is still on the list, and yesterday's that made way for it doesn't come back.
        let days = try await planner.agenda().today
        #expect(days.map(\.when) == [.day(thursday + 2)])
        try await planner.tick("Tidy")
        planner.time = "2027-03-08T10:00"
        #expect(try await planner.today() == [])
        planner.time = "2027-03-09T10:00"
        #expect(try await planner.today() == ["Tidy"])
    }

    @Test("What stops repeating leaves today's, and can be put back")
    func stopping() async throws {
        try await planner.type("Tidy every day")
        try await planner.change("Tidy") { $0.minutes = 45 }
        planner.time = "2027-03-05T10:00"
        let tidy = try #require(try await planner.agenda().repeats.first)
        try await planner.write { try $0.stop(tidy) }
        var agenda = try await planner.agenda()
        #expect(agenda.repeats.isEmpty)
        #expect(agenda.today.map(\.name) == ["Tidy"] && agenda.today.map(\.when) == [.day(thursday + 1)])
        #expect(try agenda.source(of: #require(agenda.today.first)) == nil)

        // Putting it back is how the owner undoes it.
        let gone = try await planner.write { try $0.letGo() }
        #expect(gone.map(\.title) == ["Tidy"])
        try await planner.write { try $0.putBack(#require(gone.first)) }
        agenda = try await planner.agenda()
        #expect(agenda.today.map(\.name) == ["Tidy"] && agenda.repeats.map(\.title) == ["Tidy"])
        #expect(try agenda.source(of: #require(agenda.today.first)) == agenda.repeats.first)
    }

    @Test("What was stopped and is put back months later starts again that day")
    func backLater() async throws {
        try await planner.type("Water the plants every Monday")
        let plants = try #require(try await planner.agenda().repeats.first)
        try await planner.write { try $0.stop(plants) }
        planner.time = "2027-06-10T10:00"
        let gone = try await planner.write { try $0.letGo() }
        try await planner.write { try $0.putBack(#require(gone.first)) }
        #expect(try await planner.today() == [])
        planner.time = "2027-06-14T10:00"
        #expect(try await planner.today() == ["Water the plants"])
    }

    // MARK: The trash

    @Test("What the owner lets go of can come back")
    func lettingGo() async throws {
        try await planner.type("Buy milk")
        let milk = try await planner.item("Buy milk")
        try await planner.write { try $0.letGo([milk]) }
        #expect(try await planner.today() == [])
        planner.time = "2027-03-20T10:00"
        let gone = try await planner.write { try $0.letGo() }
        #expect(gone.map(\.title) == ["Buy milk"])
        try await planner.write { try $0.putBack(#require(gone.first)) }
        #expect(try await planner.agenda().today.map(\.when) == [.day(day("2027-03-20"))])
    }

    @Test("What's put back keeps a day that's still to come, and isn't done if that was on another day")
    func puttingBack() async throws {
        for text in ["Dentist on March 20 at 9", "Buy milk", "Call Alex"] { try await planner.type(text) }
        try await planner.tick("Buy milk")
        for name in ["Dentist", "Buy milk", "Call Alex"] {
            let item = try await planner.item(name)
            try await planner.write { try $0.letGo([item]) }
        }
        planner.time = "2027-03-08T10:00"
        for gone in try await planner.write({ try $0.letGo() }) { try await planner.write { try $0.putBack(gone) } }
        #expect(try await planner.item("Dentist").when == at("2027-03-20T09:00"))
        let today = try await planner.agenda().today
        #expect(today.map(\.name) == ["Buy milk", "Call Alex"])
        #expect(today.allSatisfy { $0.when == .day(thursday + 4) && !$0.isDone && $0.timesMoved(planner.now) == 0 })
    }

    @Test("Putting back what another device put back changes nothing")
    func puttingBackTwice() async throws {
        for text in ["Dentist", "Take out the trash every Thursday"] { try await planner.type(text) }
        let (dentist, trash) = (try await planner.item("Dentist"), try await planner.agenda().repeats)
        try await planner.write { try $0.letGo([dentist]) }
        let gone = try await planner.write { try $0.letGo() }
        try await planner.write { try $0.putBack(#require(gone.first)) }
        let now = planner.now
        try await planner.change("Dentist") { $0.plan(for: at("2027-03-20T09:00"), now: now) }
        planner.time = "2027-03-05T10:00"

        // The list on the screen is old by now.
        try await planner.write { try $0.putBack(#require(gone.first)) }
        #expect(try await planner.item("Dentist").when == at("2027-03-20T09:00"))
        let old = LetGo(item: .repeated(try #require(trash.first).id), title: "Take out the trash")
        try await planner.write { try $0.putBack(old) }
        #expect(try await planner.today() == ["Take out the trash"])
    }

    @Test("Erasing what repeated keeps the titles of its days")
    func erasingRepeat() async throws {
        try await planner.type("Tidy every day")
        try await planner.tick("Tidy")
        let tidy = try #require(try await planner.agenda().repeats.first)
        try await planner.write { try $0.stop(tidy) }
        let gone = try await planner.write { try $0.letGo() }
        try await planner.write { try $0.erase(gone) }
        #expect(try await planner.today() == ["Tidy"])
        #expect(try await planner.count("repeats") == 0)
        #expect(try await planner.write { try $0.letGo() }.isEmpty)
    }

    @Test("A day that was erased isn't due again")
    func erasedDay() async throws {
        try await planner.type("Tidy every day")
        let day = try await planner.item("Tidy")
        try await planner.write { try $0.letGo([day]) }
        try await planner.write { try $0.erase(try $0.letGo()) }
        #expect(try await planner.today() == [])
        try await planner.write { try $0.change(day) { $0.minutes = 45 } }
        #expect(try await planner.count("tasks") == 0)
        planner.time = "2027-03-05T10:00"
        #expect(try await planner.today() == ["Tidy"])
    }

    @Test("Erasing takes only what's still let go of")
    func erasingOld() async throws {
        try await planner.type("Tidy every day")
        try await planner.tick("Tidy")
        let tidy = try #require(try await planner.agenda().repeats.first)
        try await planner.write { try $0.stop(tidy) }
        let gone = try await planner.write { try $0.letGo() }
        try await planner.write { try $0.putBack(#require(gone.first)) }
        // The list on the screen is old by now.
        try await planner.write { try $0.erase(gone) }
        #expect(try await planner.agenda().repeats.map(\.title) == ["Tidy"])
        #expect(try await planner.texts("SELECT title FROM tasks") == [""])
    }

    // MARK: What every device works out alike

    /// The answers are from an independent implementation, `scripts/planning-reference.py`. A day that was done would be due
    /// again if they changed.
    @Test(
        "Every device gives a day the same ID",
        arguments: [
            ("2027-03-04", "seed", "5d107ac5-0207-811b-8b61-5eb48a369bdc"),
            ("2027-03-05", "seed", "ff4905aa-1f53-875a-9fb6-3ab5238dc4bd"),
            ("2027-03-04", "", "bd74ca14-26a6-825e-90b5-19bc28645b75"),
        ])
    func dayIDs(day text: String, seed: String, expected: String) throws {
        #expect(WorkedOutID.day(day(text), of: try Self.task(), seed: seed).uuidString.lowercased() == expected)
    }

    @Test("Every device gives what a task becomes the same ID")
    func repeatingIDs() throws {
        let keyring = Keyring(current: try Self.key())
        #expect(
            WorkedOutID.repeating(from: try Self.task(), keyring).uuidString.lowercased()
                == "bf3201b7-8405-8b38-8d47-dd0e9869d3a7")
    }

    @Test("Every device stores the same day with the same edit times")
    func workedOutTimes() async throws {
        let planner = try PlannerFixture(key: Self.key())
        let id = try Self.task()
        try await NewID.$make.withValue({ id }) { _ = try await planner.type("Tidy every day") }
        #expect(
            try await planner.texts("SELECT seed FROM repeats") == ["3OkdvLWigKgcUl2Y4JXsSwEqBqNKTddMeiC6KVmU3mc="])
        try await planner.change("Tidy") { $0.minutes = 45 }
        #expect(try await planner.item("Tidy").id.uuidString.lowercased() == "a171e382-a01a-830a-89d8-abc0c6814450")
        let times = try await planner.texts(
            """
            SELECT columnName || ' ' || time FROM versions
            WHERE tableName = 'sealedTasks' AND columnName IN ('repeatDay', 'plannedFor', 'remindBefore', 'doneAt')
            ORDER BY columnName
            """)
        #expect(
            times == [
                "doneAt 0000000000000-000000-5e0e564af0d6e086", "plannedFor 0000000000000-000000-2a9107a266a161eb",
                "remindBefore 0000000000000-000000-534842408eb2c1cf", "repeatDay 0000000000000-000000-6d8d769e82432fb9",
            ])
    }

    private static func key() throws -> ContentKey {
        try ContentKey(rawRepresentation: Data((0..<32).map { UInt8($0) }))
    }

    private static func task() throws -> UUID {
        try #require(UUID(uuidString: "6c62272e-07bb-4142-a2b8-21756295c58d"))
    }
}
