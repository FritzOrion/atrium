import Foundation
import Planning
import Testing

@Suite("Days and times")
struct DayTests {
    @Test("Every day is the one that the calendar says, for 400 years")
    func everyDay() throws {
        let calendar = calendar()
        // Over 400 years, after which the calendar repeats.
        for offset in stride(from: 0, to: 146_097, by: 1) {
            let day = day("1900-01-01") + offset
            let date = date("1900-01-01T12:00").addingTimeInterval(Double(offset) * 86_400)
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            guard day.parts == (parts.year, parts.month, parts.day), day.weekday.rawValue == parts.weekday,
                Day(day.text) == day
            else {
                Issue.record("\(day.text) isn't \(parts)")
                return
            }
        }
    }

    @Test(
        "What isn't a day isn't read as one",
        arguments: [
            "2027-02-29", "2027-02-30", "2027-13-01", "2027-00-10", "2027-3-4", "27-03-04", "2027-03-04 ", "+027-03-04",
            "2027/03/04", "", "-", "today", "2027-03-04T", "0000-01-01", "٢٠٢٧-٠٣-٠٤",
        ])
    func badDays(_ text: String) {
        #expect(Day(text) == nil)
    }

    @Test(
        "What isn't a time isn't read as one",
        arguments: ["24:00", "12:60", "9:00", "09:0", "-1:00", "0900", "09:00:00", ""])
    func badTimes(_ text: String) {
        #expect(TimeOfDay(text) == nil)
    }

    @Test("Minutes go on past midnight")
    func pastMidnight() {
        #expect(Moment(thursday, minutes: 25 * 60 + 5).text == "2027-03-05T01:05")
        #expect(Moment(thursday, minutes: -10).text == "2027-03-03T23:50")
        #expect(moment("2027-03-05T01:05").minutes(from: thursday) == 25 * 60 + 5)
    }

    @Test("The owner's day goes on until 5 in the morning")
    func untilMorning() {
        #expect(now("2027-03-05T04:59").today == thursday)
        #expect(now("2027-03-05T05:00").today == thursday + 1)
        #expect(now().moment(on: thursday, at: moment("2027-03-04T00:30").time).text == "2027-03-05T00:30")
        #expect(now().day(of: at("2027-03-05T00:30")) == thursday)
    }

    @Test("Today depends on where the owner is, and not on their calendar")
    func timeZones() throws {
        let date = date("2027-03-04T20:00")
        let fiveAM = try #require(TimeOfDay(hour: 5))
        #expect(Now(date, calendar: calendar("Asia/Tokyo"), dayStart: fiveAM).today == thursday + 1)
        #expect(Now(date, calendar: calendar("America/Los_Angeles"), dayStart: fiveAM).today == thursday)

        // Another calendar counts years from somewhere else, and the days are the same.
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = .gmt
        #expect(Now(date, calendar: buddhist, dayStart: fiveAM).today == thursday)
    }

    @Test(
        "When something is for is stored as text",
        arguments: [
            (When.later, nil), (.day(thursday), "2027-03-04"), (at("2027-03-04T15:00"), "2027-03-04T15:00"),
            (.skipped, "skipped"),
        ])
    func storedWhen(when: When, text: String?) {
        #expect(when.stored == text)
        #expect(When(stored: text) == when)
    }

    @Test("What a newer Atrium wrote counts as later")
    func unreadableWhen() {
        #expect(When(stored: "2027-W09") == .later)
    }

    @Test(
        "What isn't a goal isn't read as one",
        arguments: ["2027-03-04", "2027-03-04 0", "2027-03-04 x", "2027-03-04 9223372036854775807", " 1"])
    func badGoals(_ text: String) {
        #expect(Goal(stored: text) == nil)
        #expect(Goal(stored: "2027-03-04 2") == Goal(thursday, place: 2))
    }
}
