import Foundation
import Testing

@testable import Core

/// A fixed calendar in a zone with daylight saving, so the tests don't depend on the machine's settings.
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite("Day phases")
struct DayPhaseTests {
    @Test(
        "The phase follows the standard schedule",
        arguments: [
            (0, 0, DayPhase.night), (4, 59, .night), (5, 0, .morning), (10, 59, .morning), (11, 0, .day),
            (16, 59, .day), (17, 0, .evening), (20, 59, .evening), (21, 0, .night), (23, 59, .night),
        ]
    )
    func phaseAtTime(hour: Int, minute: Int, expected: DayPhase) {
        #expect(DayPhase.at(date(2026, 6, 10, hour, minute), calendar: calendar) == expected)
    }

    @Test("A schedule must increase within one day")
    func scheduleValidation() {
        #expect(DayPhase.Schedule(morning: 300, day: 660, evening: 1020, night: 1260) == .standard)
        #expect(DayPhase.Schedule(morning: 300, day: 300, evening: 1020, night: 1260) == nil)
        #expect(DayPhase.Schedule(morning: -1, day: 660, evening: 1020, night: 1260) == nil)
        #expect(DayPhase.Schedule(morning: 300, day: 660, evening: 1020, night: 1440) == nil)
        #expect(DayPhase.Schedule(morning: 700, day: 660, evening: 1020, night: 1260) == nil)
    }

    @Test("A custom schedule moves the boundaries")
    func customSchedule() throws {
        let schedule = try #require(
            DayPhase.Schedule(morning: 6 * 60 + 30, day: 12 * 60, evening: 18 * 60, night: 22 * 60))
        #expect(DayPhase.at(date(2026, 6, 10, 6, 29), calendar: calendar, schedule: schedule) == .night)
        #expect(DayPhase.at(date(2026, 6, 10, 6, 30), calendar: calendar, schedule: schedule) == .morning)
        #expect(DayPhase.at(date(2026, 6, 10, 21, 59), calendar: calendar, schedule: schedule) == .evening)
    }

    @Test("The next change is the next boundary")
    func nextChange() {
        #expect(DayPhase.nextChange(after: date(2026, 6, 10, 9, 15), calendar: calendar) == date(2026, 6, 10, 11))
        #expect(DayPhase.nextChange(after: date(2026, 6, 10, 11), calendar: calendar) == date(2026, 6, 10, 17))
        #expect(DayPhase.nextChange(after: date(2026, 6, 10, 22, 30), calendar: calendar) == date(2026, 6, 11, 5))
    }

    @Test("The next change skips the hour lost when clocks go forward")
    func nextChangeAcrossSpringForward() {
        // Clocks in this zone go from 02:00 to 03:00 on 29 March 2026.
        let start = date(2026, 3, 28, 21, 30)
        let next = DayPhase.nextChange(after: start, calendar: calendar)
        #expect(next == date(2026, 3, 29, 5))
        #expect(next.timeIntervalSince(start) == 6.5 * 3600)
    }

    @Test("The next change counts the hour gained when clocks go back")
    func nextChangeAcrossFallBack() {
        // Clocks in this zone go from 03:00 back to 02:00 on 25 October 2026.
        let start = date(2026, 10, 24, 21, 30)
        let next = DayPhase.nextChange(after: start, calendar: calendar)
        #expect(next == date(2026, 10, 25, 5))
        #expect(next.timeIntervalSince(start) == 8.5 * 3600)
    }

    @Test("A boundary inside the skipped hour moves to the first time that exists")
    func boundaryInsideSkippedHour() throws {
        let schedule = try #require(
            DayPhase.Schedule(morning: 2 * 60 + 30, day: 11 * 60, evening: 17 * 60, night: 21 * 60))
        let next = DayPhase.nextChange(after: date(2026, 3, 29, 0, 30), calendar: calendar, schedule: schedule)
        #expect(next == date(2026, 3, 29, 3))
    }
}
