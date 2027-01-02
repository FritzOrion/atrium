import Foundation
import Planning
import Testing

@Suite("What the owner does with a task")
struct PlanItemTests {
    @Test("Slipping from day to day is counted, once for each day")
    func slipping() {
        var item = item(1, .day(thursday))
        for evening in 0..<3 {
            #expect(item.timesMoved(now("\((thursday + evening).text)T10:00")) == evening)
            item.plan(for: .day(thursday + evening + 1), now: now("\((thursday + evening).text)T21:00"))
        }
        #expect(item.timesMoved(now("2027-03-07T10:00")) == 3)

        // Two devices that wrapped up the same evening did the same, so it counts once.
        item.plan(for: .day(thursday + 3), now: now("2027-03-06T22:00"))
        #expect(item.timesMoved(now("2027-03-07T10:00")) == 3)
    }

    @Test("A day without a wrap-up counts too")
    func noWrapUp() {
        #expect(item(1, .day(thursday)).timesMoved(now("2027-03-06T10:00")) == 2)
        #expect(item(1, .day(thursday), done: "2027-03-05T09:00").timesMoved(now("2027-03-06T10:00")) == 0)
    }

    @Test("A new plan starts the count again")
    func newPlan() {
        var item = item(1, .day(thursday - 3))
        #expect(item.timesMoved(now()) == 3)
        item.plan(for: .day(thursday + 4), now: now())
        #expect(item.timesMoved(now("2027-03-09T10:00")) == 1)

        item.plan(for: .later, now: now("2027-03-09T10:00"))
        item.plan(for: .day(day("2027-03-20")), now: now("2027-03-20T10:00"))
        #expect(item.timesMoved(now("2027-03-20T10:00")) == 0)
    }

    @Test("A time is on the task's own day, or today if that has passed")
    func times() {
        let three = moment("2027-03-04T15:00").time
        var soon = item(1, .day(thursday + 2))
        soon.setTime(three, now: now())
        #expect(soon.when == at("2027-03-06T15:00"))
        soon.setTime(nil, now: now())
        #expect(soon.when == .day(thursday + 2))

        var late = item(2, .day(thursday - 2))
        late.setTime(three, now: now())
        #expect(late.when == at("2027-03-04T15:00"))
        #expect(late.timesMoved(now()) == 2)

        var someday = item(3, .later)
        someday.setTime(moment("2027-03-04T00:15").time, now: now())
        #expect(someday.when == at("2027-03-05T00:15"))
        #expect(now().day(of: someday.when) == thursday)
    }

    @Test("A goal is for today, and moving it away ends it")
    func goals() {
        var item = item(1, .day(thursday - 1))
        item.makeGoal(place: 2, now: now())
        #expect(item.when == .day(thursday))
        #expect(item.goal == Goal(thursday, place: 2))
        #expect(item.length(on: thursday) == 60)

        item.plan(for: at("2027-03-04T15:00"), now: now())
        #expect(item.goal == Goal(thursday, place: 2))

        // Another task may take its place, so coming back doesn't make it a goal.
        item.plan(for: .day(thursday + 1), now: now())
        item.plan(for: .day(thursday), now: now())
        #expect(item.goal == nil)
        #expect(item.length(on: thursday) == 30)
    }

    @Test("Ticking twice keeps the first time")
    func tickingTwice() {
        var item = item(1, .day(thursday))
        item.setDone(true, now: now("2027-03-04T09:00"))
        item.setDone(true, now: now("2027-03-04T10:00"))
        #expect(item.doneAt == date("2027-03-04T09:00"))
        item.setDone(false, now: now("2027-03-04T11:00"))
        #expect(!item.isDone)
    }

    @Test("A task can start to repeat, and is the first one itself")
    func startsToRepeat() {
        var item = item(1, at("2027-03-04T18:00"), minutes: 45)
        let repeated = item.startRepeating(.weekly([.thursday]), id: id(100), now: now())
        #expect(item.repeatID == id(100) && item.repeatDay == thursday)
        #expect(item.when == at("2027-03-04T18:00"))
        #expect(repeated.title == "Task 1" && repeated.minutes == 45)
        #expect(repeated.time == moment("2027-03-04T18:00").time)
        // It's today's itself, so the next one is a week away.
        #expect(repeated.lastDue(now()) == nil)
        #expect(repeated.startsOn == thursday + 1 && repeated.isDue(on: thursday + 7, now()))
    }

    @Test("Something for later that starts to repeat gets a day")
    func laterRepeats() {
        var item = item(1, .later)
        let repeated = item.startRepeating(.weekly([.tuesday]), id: id(100), now: now())
        #expect(item.when == .day(thursday + 5) && item.repeatDay == thursday + 5)
        #expect(!repeated.isDue(on: thursday + 5, now()) && repeated.isDue(on: thursday + 12, now()))
    }

    @Test("Something from last week that starts to repeat is today's")
    func overdueRepeats() {
        var item = item(1, .day(thursday - 7))
        let repeated = item.startRepeating(.daily, id: id(100), now: now())
        #expect(item.repeatDay == thursday && item.when == .day(thursday - 7))
        #expect(repeated.startsOn == thursday + 1)
    }
}
