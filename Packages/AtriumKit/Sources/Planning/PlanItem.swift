import Foundation

/// When something is for. It's one value, so two devices can't mix one's day with the other's time.
public enum When: Hashable, Sendable {
    /// No day yet.
    case later
    /// Any time on a day.
    case day(Day)
    case at(Moment)
    /// One day of something that repeats, which the owner chose to skip.
    case skipped

    /// As it's stored: nothing, `2027-03-04`, `2027-03-04T15:00` or `skipped`. A text that this Atrium can't read counts as
    /// later, where the owner still finds it.
    public init(stored text: String?) {
        guard let text else { self = .later; return }
        if text == Self.skippedText {
            self = .skipped
        } else if let day = Day(text) {
            self = .day(day)
        } else {
            self = Moment(text).map(When.at) ?? .later
        }
    }

    public var stored: String? {
        switch self {
        case .later: nil
        case .day(let day): day.text
        case .at(let moment): moment.text
        case .skipped: Self.skippedText
        }
    }

    public var moment: Moment? {
        if case .at(let moment) = self { moment } else { nil }
    }

    private static let skippedText = "skipped"
}

/// Something that's one of a day's goals. It names the day, so it ends with it by itself.
public struct Goal: Hashable, Sendable {
    public let day: Day
    /// Its place among the day's goals. The smallest comes first, and numbers can be missing.
    public let place: Int

    public init(_ day: Day, place: Int) {
        self.day = day
        self.place = place
    }

    /// Reads a goal as it's stored, such as `2027-03-04 1`.
    public init?(stored text: String) {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 2, let day = Day(parts[0]), let place = Int(parts[1]), (1...9999).contains(place)
        else { return nil }
        self.init(day, place: place)
    }

    public var stored: String { "\(day.text) \(place)" }
}

/// Something to do.
public struct PlanItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// The owner's words, or nothing for a day of something that repeats, which has the title of that.
    public let title: String
    public var when: When
    /// The first day it was planned for, since it last came out of Later. How often it moved is counted from here, because
    /// two devices that wrap up the same evening would add to a counter twice.
    public var firstDay: Day?
    /// How long it takes, if the owner said so.
    public var minutes: Int?
    public var goal: Goal?
    /// How many minutes before its time the owner is reminded, or `nil` for no reminder.
    public var remindBefore: Int?
    public var doneAt: Date?
    /// When the owner put it down, or `nil` for a day of something that repeats.
    public let addedAt: Date?
    /// What it's a day of, if it repeats.
    public var repeatID: UUID?
    /// Which of its days it is, wherever the owner moved it. It's `nil` once they brought it back after they settled a later
    /// one, because then it no longer makes way for that one.
    public var repeatDay: Day?
    /// The title of what it's a day of.
    public let repeatTitle: String?
    /// Whether the database holds it. A day of something that repeats is worked out from its rule until the owner does
    /// something with it.
    public let isStored: Bool

    public init(
        id: UUID, title: String, when: When = .later, firstDay: Day? = nil, minutes: Int? = nil, goal: Goal? = nil,
        remindBefore: Int? = PlanItem.usualReminder, doneAt: Date? = nil, addedAt: Date? = nil,
        repeatID: UUID? = nil, repeatDay: Day? = nil, repeatTitle: String? = nil, isStored: Bool = true
    ) {
        self.id = id
        self.title = title
        self.when = when
        self.firstDay = firstDay
        self.minutes = minutes
        self.goal = goal
        self.remindBefore = remindBefore
        self.doneAt = doneAt
        self.addedAt = addedAt
        self.repeatID = repeatID
        self.repeatDay = repeatDay
        self.repeatTitle = repeatTitle
        self.isStored = isStored
    }

    /// The title to show.
    public var name: String { title.isEmpty ? repeatTitle ?? "" : title }

    public var isDone: Bool { doneAt != nil }

    /// How long it takes on `day`: an hour for a goal and half an hour for anything else, until the owner says otherwise.
    public func length(on day: Day) -> Int {
        minutes ?? (goal?.day == day ? 60 : 30)
    }

    public static let usualReminder = 10
}

// MARK: - What the owner does with it

extension PlanItem {
    /// Plans it for another time.
    public mutating func plan(for new: When, now: Now) {
        when = new
        let day = now.day(of: new)
        // Slipping to the next day is what counts as moving. A day further ahead is a new plan.
        let slips = day.map { $0 <= now.today + 1 } ?? false
        if !slips || firstDay == nil { firstDay = day }
        // Bringing it back later doesn't make it a goal again, because another may have taken its place.
        if goal?.day != day { goal = nil }
    }

    /// Gives it a time on its own day, or today if that has passed. `nil` leaves it for any time. The early hours come at the
    /// day's end.
    public mutating func setTime(_ time: TimeOfDay?, now: Now) {
        let day = max(now.day(of: when) ?? now.today, now.today)
        plan(for: time.map { .at(now.moment(on: day, at: $0)) } ?? .day(day), now: now)
    }

    /// Makes it one of today's goals, after the ones there are.
    public mutating func makeGoal(place: Int, now: Now) {
        if now.day(of: when) != now.today { plan(for: .day(now.today), now: now) }
        goal = Goal(now.today, place: place)
    }

    public mutating func setDone(_ isDone: Bool, now: Now) {
        if isDone != self.isDone { doneAt = isDone ? now.date : nil }
    }

    /// Makes it the first day of something that repeats, and gives what repeats from the day after.
    public mutating func startRepeating(_ rule: RepeatRule, id: UUID, now: Now) -> Repeat {
        if now.day(of: when) == nil, let day = rule.next(from: now.today) { plan(for: .day(day), now: now) }
        var new = Repeat(
            id: id, title: name, rule: rule, startsOn: when.moment?.day ?? now.day(of: when), time: when.moment?.time,
            minutes: minutes, remindBefore: remindBefore)
        new.start(now)
        (repeatID, repeatDay) = (id, new.startsOn)
        new.startsOn = new.startsOn.map { $0 + 1 }
        return new
    }

    /// How many days it has slipped without being done.
    public func timesMoved(_ now: Now) -> Int {
        guard !isDone, let day = now.day(of: when) else { return 0 }
        return max(0, now.today - min(firstDay ?? day, day))
    }
}
