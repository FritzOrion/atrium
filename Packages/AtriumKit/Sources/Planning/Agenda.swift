import Foundation

/// What became of one day of something that repeats.
public enum DayState: Hashable, Sendable {
    /// Nobody did anything with it yet, so no row holds it.
    case untouched
    case open
    /// The owner did it, skipped it or let go of it, or Atrium can't tell yet.
    case settled
}

/// The latest day of something that repeats.
public struct DueDay: Hashable, Sendable {
    /// Its date (`Repeat.lastDue(_:)`).
    public let day: Day
    /// The ID that every device gives this day.
    public let id: UUID
    public let state: DayState

    public init(_ day: Day, id: UUID, state: DayState) {
        self.day = day
        self.id = id
        self.state = state
    }
}

/// The latest day of something that repeats that any row holds.
public struct LatestDay: Hashable, Sendable {
    public let day: Day
    public let isSettled: Bool

    public init(_ day: Day, isSettled: Bool) {
        self.day = day
        self.isSettled = isSettled
    }
}

/// What the owner has on, today and after.
public struct Agenda: Hashable, Sendable {
    /// What isn't done from today or an earlier day, and what was done today. Something whose day passed is simply still
    /// here, so nothing has to move it at midnight.
    public let today: [PlanItem]
    /// What has a day after today, in order.
    public let comingUp: [PlanItem]
    /// What has no day yet, in the order the owner put it down.
    public let later: [PlanItem]
    /// Days of what repeats that the owner did something with, though never finished. They made way for a later one, or the owner
    /// did the same day in another row. There can be two, when two devices made the same task repeat.
    public let missed: [PlanItem]
    /// What repeats, in the order of its titles.
    public let repeats: [Repeat]
    private let now: Now

    public static let mostGoals = 3

    /// - Parameters:
    ///   - items: What the owner planned, without what's in the trash. What was done before today may be left out.
    ///   - repeats: What repeats and wasn't stopped.
    ///   - due: The latest day due of each of them that has one, by its ID.
    ///   - latest: The latest day that any row holds, of what the open items are days of.
    ///   - doneElsewhere: The open items whose day the owner did in another row.
    public init(
        items: [PlanItem], repeats: [Repeat], due: [Repeat.ID: DueDay], latest: [Repeat.ID: LatestDay],
        doneElsewhere: Set<PlanItem.ID> = [], now: Now
    ) {
        self.now = now
        self.repeats = repeats.sorted {
            ($0.title.lowercased(), $0.id.uuidString) < ($1.title.lowercased(), $1.id.uuidString)
        }
        let workedOut = repeats.compactMap { repeated in
            due[repeated.id].flatMap { due in
                due.state == .untouched ? repeated.item(on: due.day, id: due.id, now: now) : nil
            }
        }
        var (today, comingUp, later): ([PlanItem], [PlanItem], [PlanItem]) = ([], [], [])
        for item in items.sorted(by: Self.inOrderAdded) + workedOut.sorted(by: Self.inOrderAdded)
        where !doneElsewhere.contains(item.id) {
            if let doneAt = item.doneAt {
                if now.day(of: doneAt) == now.today { today.append(item) }
            } else if let day = now.day(of: item.when) {
                if day <= now.today { today.append(item) } else { comingUp.append(item) }
            } else if item.when == .later {
                later.append(item)
            }
        }
        let madeWay = Self.madeWay(in: today, repeats: repeats, due: due, latest: latest, now: now)
        missed = items.filter { doneElsewhere.contains($0.id) } + madeWay
        let isMissed = Set(missed.map(\.id))
        self.today = today.filter { !isMissed.contains($0.id) }
        self.later = later
        self.comingUp = comingUp.sorted { now.order(of: $0) < now.order(of: $1) }
    }

    /// The days that don't show, because each thing that repeats shows one open day at most, also once it was stopped. That's the
    /// one that's planned last: the one that's due, or a day that the owner moved past it or brought back since.
    private static func madeWay(
        in today: [PlanItem], repeats: [Repeat], due: [Repeat.ID: DueDay], latest: [Repeat.ID: LatestDay], now: Now
    ) -> [PlanItem] {
        let open = today.filter { !$0.isDone && $0.repeatID != nil }
        /// When the owner reached the day that's due. In the early hours, that's the evening before its date.
        let reached = repeats.reduce(into: [Repeat.ID: Day]()) { reached, repeated in
            reached[repeated.id] = due[repeated.id].flatMap { now.day(of: repeated.when(on: $0.day)) }
        }
        func planned(_ item: PlanItem) -> Day { now.day(of: item.when) ?? now.today }
        /// Its own day, or the one that the owner moved it to.
        func last(_ item: PlanItem) -> Day { max(planned(item), item.repeatDay ?? planned(item)) }

        let shown = Dictionary(grouping: open, by: \.repeatID).compactMap { id, days -> UUID? in
            guard let id else { return nil }
            let (next, latest) = (due[id], latest[id])
            let lastDay = [next?.day, latest?.day].compactMap { $0 }.max()
            let isSettled = lastDay == latest?.day ? latest?.isSettled == true : next?.state == .settled
            func isDue(_ item: PlanItem) -> Bool {
                item.repeatDay != nil && item.repeatDay == next?.day && next?.state != .settled
            }
            let candidates = days.filter { item in
                if isDue(item) { return true }
                guard let day = item.repeatDay else { return reached[id].map { planned(item) >= $0 } ?? true }
                return day == lastDay ? !isSettled : lastDay.map { last(item) > $0 } ?? true
            }
            // Of two for the same day, the one that's due shows, because doing that one counts for both.
            func order(_ item: PlanItem) -> (Day, Int, Day, String) {
                (planned(item), isDue(item) ? 1 : 0, last(item), item.id.uuidString)
            }
            return candidates.max { order($0) < order($1) }?.id
        }
        return open.filter { !shown.contains($0.id) }
    }

    private static func inOrderAdded(_ a: PlanItem, _ b: PlanItem) -> Bool {
        (a.addedAt ?? .distantPast, a.id.uuidString) < (b.addedAt ?? .distantPast, b.id.uuidString)
    }
}

// MARK: - The parts of today

extension Agenda {
    /// Today's goals in order. Two devices can each pick goals before they hear of each other. Then the first three count, and
    /// the others stay in the day.
    public var goals: [PlanItem] {
        let goals = today.filter { $0.goal?.day == now.today }
        return Array(goals.sorted { Self.goalOrder($0) < Self.goalOrder($1) }.prefix(Self.mostGoals))
    }

    /// The place for one more goal, or `nil` if there are three.
    public var nextGoalPlace: Int? {
        let goals = goals
        return goals.count < Self.mostGoals ? (goals.last?.goal?.place ?? 0) + 1 : nil
    }

    /// What has a time today, in order.
    public var timeline: [PlanItem] {
        today.filter { start(of: $0) != nil }.sorted { now.order(of: $0) < now.order(of: $1) }
    }

    /// What can happen any time today and isn't a goal. What's done comes last.
    public var anyTime: [PlanItem] {
        let goals = Set(goals.map(\.id))
        let items = today.filter { start(of: $0) == nil && !goals.contains($0.id) }
        return items.filter { !$0.isDone }
            + items.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) < ($1.doneAt ?? .distantPast) }
    }

    /// When something starts today. A time on a day that passed doesn't count any more.
    public func start(of item: PlanItem) -> Moment? {
        item.when.moment.flatMap { now.day(of: $0) == now.today ? $0 : nil }
    }

    /// What it's a day of, unless that was stopped.
    public func source(of item: PlanItem) -> Repeat? {
        repeats.first { $0.id == item.repeatID }
    }

    private static func goalOrder(_ item: PlanItem) -> (Int, String) { (item.goal?.place ?? 0, item.id.uuidString) }
}

// MARK: - The evening

/// Today as the owner looks back on it.
public struct Evening: Hashable, Sendable {
    public var done: [PlanItem] = []
    /// What has a time that's still to come.
    public var stillTonight: [PlanItem] = []
    /// What's due again tomorrow anyway, so it asks nothing.
    public var comesBack: [PlanItem] = []
    /// What the owner decides about.
    public var leftOver: [PlanItem] = []
}

extension Agenda {
    public var evening: Evening {
        today.reduce(into: Evening()) { evening, item in
            if item.isDone {
                evening.done.append(item)
            } else if let start = start(of: item), start > now.moment {
                evening.stillTonight.append(item)
            } else if source(of: item)?.isDue(on: now.today + 1, now) == true {
                evening.comesBack.append(item)
            } else {
                evening.leftOver.append(item)
            }
        }
    }
}

extension Now {
    /// By day, then what can happen any time, then by time.
    fileprivate func order(of item: PlanItem) -> (Day, Int, String) {
        let day = day(of: item.when) ?? today
        return (day, item.when.moment?.minutes(from: day) ?? -1, item.id.uuidString)
    }
}

// MARK: - Free time

/// The time that nothing in a day takes yet.
public struct FreeTime: Hashable, Sendable {
    private let now: Now
    /// Minutes from today's midnight.
    private var busy: [Range<Int>]

    /// Atrium looks for a time in steps of a quarter of an hour.
    private static let step = 15
    /// The hours that Atrium puts something in by itself: 9 AM to 9 PM.
    private static let hours = 9 * 60..<21 * 60

    public init(_ now: Now, busy: [(start: Moment, minutes: Int)] = []) {
        self.now = now
        self.busy = busy.map { start, minutes in
            let start = start.minutes(from: now.today)
            return start..<start + max(0, minutes)
        }
    }

    /// The first free time from now on that's long enough, or `nil` if there's none left today.
    public func next(minutes: Int) -> Moment? {
        let from = max(Self.hours.lowerBound, Self.roundedUp(now.moment.minutes(from: now.today)))
        return stride(from: from, through: Self.hours.upperBound - minutes, by: Self.step)
            .first { isFree($0, minutes) }.map(moment)
    }

    /// The free time that's closest to where the owner put something, or that time if the day has none.
    public func nearest(to moment: Moment, minutes: Int) -> Moment {
        let day = now.dayStart.minutes..<now.dayStart.minutes + TimeOfDay.minutesInDay
        let wanted = moment.minutes(from: now.today)
        let start = min(max(Self.rounded(wanted), day.lowerBound), day.upperBound - Self.step)
        let away = stride(from: 0, to: day.count, by: Self.step).lazy.flatMap { [start + $0, start - $0] }
        return self.moment(away.first { day.contains($0) && isFree($0, minutes) } ?? start)
    }

    public mutating func take(_ start: Moment, minutes: Int) {
        let start = start.minutes(from: now.today)
        busy.append(start..<start + max(0, minutes))
    }

    private func isFree(_ start: Int, _ minutes: Int) -> Bool {
        !busy.contains { start < $0.upperBound && start + minutes > $0.lowerBound }
    }

    private func moment(_ minutes: Int) -> Moment { Moment(now.today, minutes: minutes) }

    private static func rounded(_ minutes: Int) -> Int { (minutes + step / 2) / step * step }
    private static func roundedUp(_ minutes: Int) -> Int { (minutes + step - 1) / step * step }
}

extension Agenda {
    /// The time that nothing on today takes. What the owner is moving doesn't stand in its own way.
    public func freeTime(moving id: UUID? = nil) -> FreeTime {
        FreeTime(
            now,
            busy: timeline.filter { $0.id != id }.compactMap { item in
                start(of: item).map { ($0, item.length(on: now.today)) }
            })
    }

    /// Finds a time for each goal that has none, one after another. A goal that no longer fits stays for any time.
    public func placedGoals() -> [PlanItem] {
        var free = freeTime()
        return goals.compactMap { goal in
            guard !goal.isDone, start(of: goal) == nil else { return nil }
            let minutes = goal.length(on: now.today)
            guard let start = free.next(minutes: minutes) else { return nil }
            free.take(start, minutes: minutes)
            var placed = goal
            placed.setTime(start.time, now: now)
            return placed
        }
    }
}
