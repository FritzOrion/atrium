/// A date on the calendar, such as March 4, 2027, wherever the owner is. Its text is `2027-03-04`, which sorts by date.
public struct Day: Hashable, Comparable, Sendable {
    /// The days since January 1, 1970.
    let number: Int

    init(number: Int) {
        self.number = number
    }

    /// `nil` for a date that isn't on the calendar, such as February 30, or outside the years 1 to 9999.
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Counting years from March puts the leap day at the end of one. An era is 400 years, after which the calendar
        // repeats.
        let marchYear = month > 2 ? year : year - 1
        let (era, yearOfEra) = (marchYear / 400, marchYear % 400)
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        self.init(number: era * Self.daysInEra + dayOfEra - Self.daysBefore1970)
        let parts = self.parts
        guard parts.month == month, parts.day == day else { return nil }
    }

    /// Reads a day's text. Any other spelling gives `nil`.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.utf8.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
            let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
        guard self.text == text else { return nil }
    }

    public var text: String {
        let (year, month, day) = parts
        return "\(year.padded(to: 4))-\(month.padded(to: 2))-\(day.padded(to: 2))"
    }

    public var weekday: Weekday {
        // January 1, 1970 was a Thursday.
        Weekday.allCases[((number + 4) % 7 + 7) % 7]
    }

    /// The year, the month from 1 to 12, and the day of the month.
    public var parts: (year: Int, month: Int, day: Int) {
        let days = number + Self.daysBefore1970
        let (era, dayOfEra) = (days / Self.daysInEra, days % Self.daysInEra)
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let marchMonth = (5 * dayOfYear + 2) / 153
        let month = marchMonth < 10 ? marchMonth + 3 : marchMonth - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * marchMonth + 2) / 5 + 1)
    }

    /// The last day of its month.
    var endOfMonth: Day {
        let parts = parts
        return self + ((28...31).last { Day(year: parts.year, month: parts.month, day: $0) != nil } ?? 28) - parts.day
    }

    public static func < (lhs: Day, rhs: Day) -> Bool { lhs.number < rhs.number }
    public static func + (day: Day, days: Int) -> Day { Day(number: day.number + days) }
    public static func - (day: Day, days: Int) -> Day { Day(number: day.number - days) }
    /// The days from `rhs` to `lhs`.
    public static func - (lhs: Day, rhs: Day) -> Int { lhs.number - rhs.number }

    private static let daysInEra = 146_097
    private static let daysBefore1970 = 719_468
}

public enum Weekday: Int, CaseIterable, Hashable, Comparable, Sendable {
    // Numbered as `Calendar` numbers them.
    case sunday = 1
    case monday, tuesday, wednesday, thursday, friday, saturday

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A time on a 24-hour clock, to the minute. Its text is `15:00`.
public struct TimeOfDay: Hashable, Comparable, Sendable {
    /// The minutes since midnight.
    public let minutes: Int

    /// `nil` outside one day.
    public init?(minutes: Int) {
        guard (0..<Self.minutesInDay).contains(minutes) else { return nil }
        self.minutes = minutes
    }

    public init?(hour: Int, minute: Int = 0) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.init(minutes: hour * 60 + minute)
    }

    /// Reads a time's text. Any other spelling gives `nil`.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        self.init(hour: hour, minute: minute)
        guard self.text == text else { return nil }
    }

    public var text: String { "\((minutes / 60).padded(to: 2)):\((minutes % 60).padded(to: 2))" }

    public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool { lhs.minutes < rhs.minutes }

    static let minutesInDay = 24 * 60
    static let noon = TimeOfDay(unchecked: 12 * 60)
    static let midnight = TimeOfDay(unchecked: 0)

    fileprivate init(unchecked minutes: Int) {
        self.minutes = minutes
    }
}

/// A time on a date, on the clock wherever the owner is. Its text is `2027-03-04T15:00`, which sorts by time.
public struct Moment: Hashable, Comparable, Sendable {
    public let day: Day
    public let time: TimeOfDay

    public init(_ day: Day, _ time: TimeOfDay) {
        self.day = day
        self.time = time
    }

    /// The moment so many minutes after a day's midnight. They can go past its end, or before its start.
    public init(_ day: Day, minutes: Int) {
        let time = (minutes % TimeOfDay.minutesInDay + TimeOfDay.minutesInDay) % TimeOfDay.minutesInDay
        self.init(day + (minutes - time) / TimeOfDay.minutesInDay, TimeOfDay(unchecked: time))
    }

    /// Reads a moment's text. Any other spelling gives `nil`.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count == 2, let day = Day(parts[0]), let time = TimeOfDay(parts[1]) else { return nil }
        self.init(day, time)
    }

    public var text: String { "\(day.text)T\(time.text)" }

    /// The minutes from a day's midnight to this moment.
    public func minutes(from day: Day) -> Int {
        (self.day - day) * TimeOfDay.minutesInDay + time.minutes
    }

    public static func < (lhs: Moment, rhs: Moment) -> Bool { (lhs.day, lhs.time) < (rhs.day, rhs.time) }
}

extension Int {
    fileprivate func padded(to length: Int) -> String {
        let digits = String(self)
        return String(repeating: "0", count: Swift.max(0, length - digits.count)) + digits
    }
}
