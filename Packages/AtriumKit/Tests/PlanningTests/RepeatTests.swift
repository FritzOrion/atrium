import Foundation
import Planning
import Testing

@Suite("What repeats")
struct RepeatTests {
    @Test(
        "Rules are stored as text",
        arguments: ["daily", "weekly 2", "weekly 1 7", "weekly 2 3 4 5 6", "monthly 1", "monthly 31"])
    func storedRules(_ text: String) {
        #expect(RepeatRule(stored: text)?.stored == text)
    }

    @Test(
        "What isn't a rule isn't read as one",
        arguments: [
            "", "Daily", "daily 1", "weekly", "weekly 0", "weekly 8", "weekly 3 2", "weekly 2 2", "monthly",
            "monthly 0",
            "monthly 32", "monthly 1 2", "yearly 3 4", "weekly 2 every 2",
        ])
    func badRules(_ text: String) {
        #expect(RepeatRule(stored: text) == nil)
    }

    @Test("A month without that day uses its last")
    func shortMonths() {
        let rule = RepeatRule.monthly(31)
        var days = [day("2027-01-31")]
        while days.count < 14, let next = rule.next(from: (days.last ?? thursday) + 1) { days.append(next) }
        #expect(
            days.map(\.text) == [
                "2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30", "2027-05-31", "2027-06-30", "2027-07-31",
                "2027-08-31", "2027-09-30", "2027-10-31", "2027-11-30", "2027-12-31", "2028-01-31", "2028-02-29",
            ])
    }

    @Test(
        "The last day due and the next one fit together, for four years",
        arguments: [
            RepeatRule.daily, .weekdays, .weekly([.sunday]), .monthly(1), .monthly(29), .monthly(30), .monthly(31),
        ])
    func lastAndNext(_ rule: RepeatRule) throws {
        for offset in 0..<1500 {
            let day = thursday + offset
            let (last, next) = (try #require(rule.last(through: day)), try #require(rule.next(from: day)))
            #expect(last <= day && rule.includes(last) && next >= day && rule.includes(next))
            #expect(!rule.includes(day) || (last == day && next == day))
            #expect(rule.next(from: last + 1) == rule.next(from: day + 1))
        }
    }

    private func trash(_ rule: RepeatRule? = .weekly([.tuesday]), from start: Day = thursday - 30) -> Repeat {
        Repeat(
            id: id(100), title: "Take out the trash", rule: rule, startsOn: start, time: moment("2027-03-02T19:00").time
        )
    }

    @Test("Only the latest one is due")
    func latestDue() {
        #expect(trash().lastDue(now()) == thursday - 2)
        #expect(trash(from: thursday - 1).lastDue(now()) == nil)
        #expect(trash().isDue(on: thursday + 5, now()) && !trash().isDue(on: thursday + 4, now()))
        #expect(!trash(from: thursday).isDue(on: thursday - 2, now()))
    }

    @Test("What's in the early hours shows at the end of the day before")
    func earlyHours() {
        var flight = trash(.weekly([.friday]))
        flight.time = moment("2027-03-05T04:00").time
        // Friday at 4 AM is before Friday's morning starts.
        #expect(flight.lastDue(now()) == thursday + 1)
        #expect(flight.isDue(on: thursday, now()) && !flight.isDue(on: thursday + 1, now()))
        let item = flight.item(on: thursday + 1, id: id(1), now: now())
        #expect(item.when == at("2027-03-05T04:00"))
        #expect(item.firstDay == thursday && item.repeatDay == thursday + 1)
        // So is one at 4 AM for which tonight is the first.
        flight.startsOn = nil
        flight.start(now())
        #expect(flight.lastDue(now()) == thursday + 1)
    }

    @Test("What a newer Atrium wrote is never due")
    func unreadable() {
        #expect(trash(nil).lastDue(now()) == nil)
        #expect(!trash(nil).isDue(on: thursday - 2, now()))
        var trash = trash()
        trash.startsOn = nil
        #expect(trash.lastDue(now()) == nil && !trash.isDue(on: thursday - 2, now()))
        // A new rule makes it one that this Atrium can read.
        trash.change(rule: .daily, now: now())
        #expect(trash.lastDue(now()) == thursday)
    }

    @Test("A new rule starts today")
    func newRule() {
        var trash = trash()
        trash.change(rule: .weekly([.wednesday]), now: now())
        #expect(trash.lastDue(now()) == nil)
        #expect(trash.isDue(on: thursday + 6, now()))

        // The same rule again changes nothing, so the one from Tuesday still waits.
        trash = self.trash()
        trash.change(rule: .weekly([.tuesday]), now: now())
        #expect(trash == self.trash())
    }

    @Test("A day has the time of what repeats")
    func timeOfDay() {
        let item = trash().item(on: thursday - 2, id: id(1), now: now())
        #expect(item.when == at("2027-03-02T19:00"))
        #expect(item.name == "Take out the trash")
        #expect(item.title.isEmpty && !item.isStored)
        #expect(item.repeatID == id(100) && item.repeatDay == thursday - 2)
    }
}
