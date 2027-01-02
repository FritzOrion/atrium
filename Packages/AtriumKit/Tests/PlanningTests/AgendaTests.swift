import Foundation
import Planning
import Testing

@Suite("What's on today")
struct AgendaTests {
    private func agenda(
        _ items: [PlanItem], repeats: [Repeat] = [], due: [UUID: DueDay] = [:],
        latest: [UUID: LatestDay] = [:],
        at time: String = "2027-03-04T10:20"
    ) -> Agenda {
        Agenda(items: items, repeats: repeats, due: due, latest: latest, now: now(time))
    }

    /// A day of what repeats that the owner did something with, and maybe moved.
    private func stored(_ number: Int, _ day: Day, of repeated: UUID, for when: When? = nil) -> PlanItem {
        PlanItem(id: id(number), title: "", when: when ?? .day(day), repeatID: repeated, repeatDay: day)
    }

    private let tidy = Repeat(id: id(200), title: "Tidy the kitchen", rule: .daily, startsOn: thursday - 60)
    private let trash = Repeat(
        id: id(100), title: "Take out the trash", rule: .weekly([.tuesday]), startsOn: thursday - 60)

    @Test("Everything that isn't done is in one place")
    func places() {
        let agenda = agenda([
            item(1, .day(thursday - 5)), item(2, .day(thursday)), item(3, at("2027-03-04T15:00")), item(4, .later),
            item(5, at("2027-03-05T09:00")), item(6, .day(thursday + 1)), item(7, .day(thursday + 9)),
            item(8, .skipped),
            item(9, .day(thursday - 1), done: "2027-03-03T20:00"),
            item(10, .day(thursday - 1), done: "2027-03-04T08:00"),
            item(11, .later, done: "2027-03-04T09:00"), item(12, .day(thursday + 4), done: "2027-03-04T07:00"),
        ])
        #expect(agenda.today.map(\.id) == [1, 2, 3, 10, 11, 12].map(id))
        #expect(agenda.timeline.map(\.id) == [id(3)])
        #expect(agenda.anyTime.map(\.id) == [1, 2, 12, 10, 11].map(id))
        #expect(agenda.comingUp.map(\.id) == [6, 5, 7].map(id))
        #expect(agenda.later.map(\.id) == [id(4)])
    }

    @Test("A time that passed days ago doesn't count")
    func oldTimes() {
        let agenda = agenda([item(1, at("2027-03-03T15:00"))])
        #expect(agenda.timeline.isEmpty)
        #expect(agenda.anyTime.map(\.id) == [id(1)])
    }

    @Test("The first three goals count, and the others stay in the day")
    func threeGoals() {
        let goals = [(1, 3), (2, 1), (3, 1), (4, 2)].map { item($0, .day(thursday), goal: Goal(thursday, place: $1)) }
        let agenda = agenda(goals + [item(5, .day(thursday), goal: Goal(thursday - 1, place: 1))])
        #expect(agenda.goals.map(\.id) == [2, 3, 4].map(id))
        #expect(agenda.anyTime.map(\.id) == [1, 5].map(id))
        #expect(agenda.nextGoalPlace == nil)
        #expect(self.agenda([goals[0]]).nextGoalPlace == 4)
        #expect(self.agenda([]).nextGoalPlace == 1)
    }

    @Test("A day of what repeats shows until the database holds it")
    func workedOut() {
        let due = DueDay(thursday - 2, id: id(1), state: .untouched)
        let shown = agenda([], repeats: [trash], due: [trash.id: due]).today
        #expect(shown.map(\.id) == [id(1)])
        #expect(shown.first?.timesMoved(now()) == 2)
        #expect(
            agenda([], repeats: [trash], due: [trash.id: DueDay(thursday - 2, id: id(1), state: .settled)]).today
                .isEmpty
        )
    }

    @Test("What repeats never shows twice")
    func onceOnly() {
        func moved(to when: When) -> PlanItem { stored(1, thursday - 1, of: tidy.id, for: when) }
        let due = [tidy.id: DueDay(thursday, id: id(2), state: .untouched)]
        // Yesterday's, untouched since or moved to today, makes way for today's.
        for when in [When.day(thursday - 1), at("2027-03-03T19:00"), .day(thursday), at("2027-03-04T19:00")] {
            #expect(self.agenda([moved(to: when)], repeats: [tidy], due: due).today.map(\.id) == [id(2)])
        }
        // With none due since, such as after a new rule, the latest shows.
        let agenda = agenda([stored(3, thursday, of: tidy.id), moved(to: .day(thursday - 1))], repeats: [tidy])
        #expect(agenda.today.map(\.id) == [id(3)])
        #expect(agenda.missed.map(\.id) == [id(1)])
        // One that was moved to a day after the one that's due shows once that's done.
        let done = [tidy.id: DueDay(thursday - 1, id: id(2), state: .settled)]
        let further = stored(1, thursday - 2, of: tidy.id, for: .day(thursday))
        #expect(self.agenda([further], repeats: [tidy], due: done).today.map(\.id) == [id(1)])
        // One that the owner moved further is still theirs to do.
        #expect(self.agenda([moved(to: .day(thursday + 1))], repeats: [tidy], due: due).comingUp.map(\.id) == [id(1)])
    }

    @Test("A day that the owner moved past the next one shows on its new day, and that one after it")
    func movedPast() {
        let moved = stored(1, thursday - 3, of: tidy.id, for: at("2027-03-04T18:00"))
        for state in [DayState.untouched, .open] {
            let next = stored(2, thursday - 1, of: tidy.id)
            let items = state == .open ? [moved, next] : [moved]
            let due = [tidy.id: DueDay(thursday - 1, id: id(2), state: state)]
            let agenda = agenda(
                items, repeats: [tidy], due: due, latest: [tidy.id: LatestDay(thursday - 1, isSettled: false)])
            #expect(agenda.today.map(\.id) == [id(1)])
            #expect(agenda.missed.map(\.id) == [id(2)])
        }
    }

    @Test("What was stopped shows one open day at most")
    func afterStopping() {
        let days = (1...3).map { stored($0, thursday - 4 + $0, of: tidy.id) }
        let agenda = agenda(days + [stored(4, thursday - 9, of: trash.id)])
        #expect(agenda.today.map(\.id) == [3, 4].map(id))
        #expect(agenda.missed.map(\.id) == [1, 2].map(id))
    }

    @Test("A day makes way for a later one, whatever the owner did with that")
    func latestDay() {
        let days = [stored(1, thursday - 3, of: tidy.id), stored(2, thursday - 1, of: tidy.id)]
        func today(_ latest: LatestDay) -> [UUID] { agenda(days, latest: [tidy.id: latest]).today.map(\.id) }
        #expect(today(LatestDay(thursday - 1, isSettled: false)) == [id(2)])
        // The one from today is done, let go of or for next week.
        for isSettled in [true, false] { #expect(today(LatestDay(thursday, isSettled: isSettled)).isEmpty) }
        // One that the owner moved past it is still theirs to do.
        let moved = stored(3, thursday - 3, of: tidy.id, for: .day(thursday))
        let latest = LatestDay(thursday - 1, isSettled: true)
        #expect(agenda([moved], latest: [tidy.id: latest]).today.map(\.id) == [id(3)])
    }

    @Test("What the owner did with a day counts for both of its rows")
    func sameDayTwice() {
        let (one, other) = (stored(1, thursday, of: tidy.id), stored(2, thursday, of: tidy.id, for: .day(thursday)))
        for state in [DayState.open, .settled] {
            let due = [tidy.id: DueDay(thursday, id: id(1), state: state)]
            let latest = [tidy.id: LatestDay(thursday, isSettled: state == .settled)]
            let shown = state == .open ? [id(2)] : []
            // It's due, or what it's a day of was stopped.
            #expect(agenda([one, other], repeats: [tidy], due: due, latest: latest).today.map(\.id) == shown)
            #expect(agenda([one, other], latest: latest).today.map(\.id) == shown)
        }
    }

    @Test("A day that the owner brought back shows until the next one is due")
    func broughtBack() {
        let back = PlanItem(id: id(1), title: "", when: .day(thursday), repeatID: tidy.id)
        func today(_ day: Day, _ state: DayState, of repeated: Repeat, at time: String) -> [UUID] {
            agenda(
                [back], repeats: [repeated], due: [tidy.id: DueDay(day, id: id(2), state: state)],
                latest: [tidy.id: LatestDay(thursday, isSettled: true)], at: time
            ).today.map(\.id)
        }
        #expect(today(thursday, .settled, of: tidy, at: "2027-03-04T10:20") == [id(1)])
        #expect(today(thursday + 1, .untouched, of: tidy, at: "2027-03-05T10:20") == [id(2)])
        #expect(today(thursday + 1, .settled, of: tidy, at: "2027-03-05T10:20").isEmpty)
        // At 1 AM, Friday's comes at the end of the owner's Thursday.
        var night = tidy
        night.time = TimeOfDay(hour: 1)
        #expect(today(thursday + 1, .settled, of: night, at: "2027-03-04T10:20") == [id(1)])
        // It waits if nothing is due, or ever will be.
        #expect(today(thursday - 2, .settled, of: tidy, at: "2027-03-08T10:20") == [id(1)])
        #expect(agenda([back], latest: [:], at: "2027-03-08T10:20").today.map(\.id) == [id(1)])
    }

    @Test("The evening asks only about what's left")
    func evening() {
        var evening = agenda(
            [
                item(1, .day(thursday)), item(2, at("2027-03-04T09:00")), item(3, at("2027-03-04T21:00")),
                item(4, .day(thursday), done: "2027-03-04T10:00"), item(5, .day(thursday + 1)),
            ], repeats: [tidy, trash],
            due: [
                tidy.id: DueDay(thursday, id: id(6), state: .untouched),
                trash.id: DueDay(thursday - 2, id: id(7), state: .untouched),
            ], at: "2027-03-04T18:40"
        ).evening
        #expect(evening.done.map(\.id) == [id(4)])
        #expect(evening.stillTonight.map(\.id) == [id(3)])
        #expect(evening.comesBack.map(\.id) == [id(6)])
        #expect(evening.leftOver.map(\.id) == [1, 2, 7].map(id))

        // A task that started to repeat today comes back tomorrow too, though no day of it was due yet.
        var first = item(8, .day(thursday))
        let repeated = first.startRepeating(.daily, id: id(300), now: now())
        evening = agenda([first], repeats: [repeated]).evening
        #expect(evening.comesBack.map(\.id) == [id(8)])
    }

    @Test("The evening goes on after midnight")
    func lateEvening() {
        let evening = agenda(
            [item(1, .day(thursday)), item(2, at("2027-03-05T01:00")), item(3, .day(thursday + 1))],
            at: "2027-03-05T00:20"
        ).evening
        #expect(evening.leftOver.map(\.id) == [id(1)])
        #expect(evening.stillTonight.map(\.id) == [id(2)])
    }
}

@Suite("Free time")
struct FreeTimeTests {
    private func goal(_ number: Int, _ when: When = .day(thursday), minutes: Int? = nil) -> PlanItem {
        item(number, when, goal: Goal(thursday, place: number), minutes: minutes)
    }

    private func placed(_ items: [PlanItem], at time: String) -> [String?] {
        Agenda(items: items, repeats: [], due: [:], latest: [:], now: now(time)).placedGoals().map(\.when.stored)
    }

    @Test("Goals go one after another, around what has a time")
    func placing() {
        let items = [goal(1), goal(2, minutes: 90), goal(3), item(4, at("2027-03-04T10:15"))]
        #expect(placed(items, at: "2027-03-04T07:40") == ["2027-03-04T09:00", "2027-03-04T10:45", "2027-03-04T12:15"])
        #expect(placed(items, at: "2027-03-04T10:20") == ["2027-03-04T10:45", "2027-03-04T11:45", "2027-03-04T13:15"])
    }

    @Test("A goal that no longer fits stays for any time")
    func noRoom() {
        #expect(placed([goal(1), goal(2)], at: "2027-03-04T19:20") == ["2027-03-04T19:30"])
        #expect(placed([goal(1)], at: "2027-03-04T20:01").isEmpty)
        #expect(placed([goal(1)], at: "2027-03-05T00:30").isEmpty)
    }

    @Test("What's dropped on something goes next to it")
    func dropping() {
        let items = [item(1, at("2027-03-04T15:00"), minutes: 60), item(2, at("2027-03-04T16:00"))]
        let agenda = Agenda(items: items, repeats: [], due: [:], latest: [:], now: now())
        let free = agenda.freeTime()
        #expect(free.nearest(to: moment("2027-03-04T14:07"), minutes: 30).text == "2027-03-04T14:00")
        #expect(free.nearest(to: moment("2027-03-04T14:08"), minutes: 30).text == "2027-03-04T14:15")
        #expect(free.nearest(to: moment("2027-03-04T15:10"), minutes: 30).text == "2027-03-04T14:30")
        #expect(free.nearest(to: moment("2027-03-04T16:15"), minutes: 30).text == "2027-03-04T16:30")
        #expect(free.nearest(to: moment("2027-03-04T23:50"), minutes: 30).text == "2027-03-04T23:45")

        // What's being moved doesn't stand in its own way.
        let moving = agenda.freeTime(moving: id(1))
        #expect(moving.nearest(to: moment("2027-03-04T15:10"), minutes: 30).text == "2027-03-04T15:15")
    }

    @Test("On a full day, the owner's own time stands")
    func fullDay() {
        let full = FreeTime(now(), busy: [(moment("2027-03-04T05:00"), 24 * 60)])
        #expect(full.nearest(to: moment("2027-03-04T15:00"), minutes: 30).text == "2027-03-04T15:00")
        #expect(full.next(minutes: 30) == nil)
    }
}
