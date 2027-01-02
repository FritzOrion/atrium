import Foundation

/// The time by the owner's clock, and which day it is for them.
///
/// Their day goes on after midnight until Atrium's morning starts. At 12:30 AM, today is still the day that they're
/// finishing.
public struct Now: Hashable, Sendable {
    public let date: Date
    public let moment: Moment
    /// When a new day starts, such as 5 AM.
    public let dayStart: TimeOfDay
    /// The owner's calendar, for the days of dates.
    private let calendar: Calendar

    public init(_ date: Date, calendar: Calendar, dayStart: TimeOfDay) {
        self.date = date
        self.calendar = calendar
        self.dayStart = dayStart
        moment = Self.moment(of: date, in: calendar)
    }

    public var today: Day { day(of: moment) }

    /// The owner's day that a moment is in. The early hours belong to the day before.
    public func day(of moment: Moment) -> Day {
        moment.time < dayStart ? moment.day - 1 : moment.day
    }

    /// The owner's day that a date is in.
    public func day(of date: Date) -> Day {
        day(of: Self.moment(of: date, in: calendar))
    }

    /// The day that something is planned for, or `nil` if it's for none.
    public func day(of when: When) -> Day? {
        switch when {
        case .later, .skipped: nil
        case .day(let day): day
        case .at(let moment): day(of: moment)
        }
    }

    /// When it's `time` on one of the owner's days. The early hours come at the day's end, on the next date.
    public func moment(on day: Day, at time: TimeOfDay) -> Moment {
        Moment(time < dayStart ? day + 1 : day, time)
    }

    /// The same clock on every calendar, because `Day` counts in the Gregorian one.
    private static func moment(of date: Date, in calendar: Calendar) -> Moment {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = Day(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
        return Moment(day ?? Day(number: 0), minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
}
