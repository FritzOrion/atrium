import Foundation

/// Which days something repeats on.
public enum RepeatRule: Hashable, Sendable {
    case daily
    /// On these days of every week.
    case weekly(Set<Weekday>)
    /// On this day of every month, or on the month's last day if it's shorter.
    case monthly(Int)

    public static let weekdays = RepeatRule.weekly([.monday, .tuesday, .wednesday, .thursday, .friday])

    /// Reads a rule as it's stored: `daily`, `weekly 2` for every Monday, `weekly 2 4` or `monthly 31`. Anything else gives
    /// `nil`, such as a rule from a newer Atrium.
    public init?(stored text: String) {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        let numbers = parts.dropFirst().compactMap { Int($0) }
        switch (parts.first, numbers.count) {
        case ("daily", 0): self = .daily
        case ("weekly", 1...): self = .weekly(Set(numbers.compactMap(Weekday.init)))
        case ("monthly", 1) where (1...31).contains(numbers[0]): self = .monthly(numbers[0])
        default: return nil
        }
        guard stored == text else { return nil }
    }

    public var stored: String {
        switch self {
        case .daily: "daily"
        case .weekly(let weekdays): (["weekly"] + weekdays.sorted().map { String($0.rawValue) }).joined(separator: " ")
        case .monthly(let day): "monthly \(day)"
        }
    }

    public func includes(_ day: Day) -> Bool {
        switch self {
        case .daily: true
        case .weekly(let weekdays): weekdays.contains(day.weekday)
        case .monthly(let number): day.parts.day == number || (day.parts.day < number && day == day.endOfMonth)
        }
    }

    /// The first day from `day` on that it includes.
    public func next(from day: Day) -> Day? {
        // A rule that includes any day includes one in every 31 in a row.
        (0..<31).lazy.map { day + $0 }.first(where: includes)
    }

    /// The last day up to `day` that it includes.
    public func last(through day: Day) -> Day? {
        (0..<31).lazy.map { day - $0 }.first(where: includes)
    }
}

/// Something that repeats, such as taking out the trash every Tuesday.
///
/// Its days are dates on the calendar. At 4 AM every Monday is before Atrium's morning starts, so the owner sees that one at
/// the end of their Sunday.
public struct Repeat: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    /// Which days it's on, or `nil` if a newer Atrium wrote a rule that this one can't read. Then no day is due here.
    public var rule: RepeatRule?
    /// The first day that can be due, or `nil` if this Atrium can't read it. It moves when the owner changes the rule, so a new
    /// rule never makes a day in the past due.
    public var startsOn: Day?
    /// The time of each one, or `nil` for any time.
    public var time: TimeOfDay?
    public var minutes: Int?
    public var remindBefore: Int?

    public init(
        id: UUID, title: String, rule: RepeatRule?, startsOn: Day?, time: TimeOfDay? = nil, minutes: Int? = nil,
        remindBefore: Int? = PlanItem.usualReminder
    ) {
        self.id = id
        self.title = title
        self.rule = rule
        self.startsOn = startsOn
        self.time = time
        self.minutes = minutes
        self.remindBefore = remindBefore
    }

    /// The latest of its days that the owner has reached, or `nil` if there's none yet. Only this one shows, so the ones that
    /// were missed never pile up.
    public func lastDue(_ now: Now) -> Day? {
        guard let startsOn, let last = rule?.last(through: date(on: now.today, now)), last >= startsOn else {
            return nil
        }
        return last
    }

    /// Whether one of its days is on the owner's `day`.
    public func isDue(on day: Day, _ now: Now) -> Bool {
        let date = date(on: day, now)
        return startsOn.map { date >= $0 } ?? false && rule?.includes(date) == true
    }

    /// Changes which days it's on, from today.
    public mutating func change(rule new: RepeatRule, now: Now) {
        guard new != rule else { return }
        rule = new
        start(now)
    }

    /// Starts it today, unless it starts later.
    public mutating func start(_ now: Now) {
        let today = date(on: now.today, now)
        startsOn = max(startsOn ?? today, today)
    }

    /// What the owner sees on one of its days, before they do anything with it.
    ///
    /// - Parameter id: The ID that every device gives this day.
    public func item(on day: Day, id: UUID, now: Now) -> PlanItem {
        let when = when(on: day)
        return PlanItem(
            id: id, title: "", when: when, firstDay: now.day(of: when), minutes: minutes, remindBefore: remindBefore,
            repeatID: self.id, repeatDay: day, repeatTitle: title, isStored: false)
    }

    /// When it is, on one of its days.
    func when(on day: Day) -> When { time.map { .at(Moment(day, $0)) } ?? .day(day) }

    /// The date when its time comes on one of the owner's days. In the early hours, that's the next one.
    private func date(on day: Day, _ now: Now) -> Day {
        time.map { now.moment(on: day, at: $0).day } ?? day
    }
}
