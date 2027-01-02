/// What the owner typed or said, with its day and time taken out: "Call Alex tomorrow at 3pm".
///
/// It only takes out what it's sure about, and in English. Everything else stays in the title, so no word is lost.
///
/// It takes all of it or nothing, because a part would say something else than the whole. So "Monday, Wednesday and Friday",
/// "every other Monday" and "at two or three" stay as they are. So does a time next to a day that it can't read, such as "this
/// weekend at 7pm".
public struct Reading: Hashable, Sendable {
    public enum Plan: Hashable, Sendable {
        case once(When)
        /// The first day that can be due is `from`.
        case repeating(RepeatRule, time: TimeOfDay?, from: Day)
    }

    public let title: String
    public let plan: Plan

    /// - Parameter day: The day it's for if the text names none, such as tomorrow in the evening.
    public init(_ text: String, now: Now, for day: Day) {
        var words = Words(text)
        if let plan = words.takePlan(for: day, now: now) {
            (self.plan, title) = (plan, words.title)
        } else {
            (plan, title) = (.once(.day(day)), Words(text).title)
        }
    }
}

extension Words {
    /// Takes out what the text says about when, or gives `nil` if it says nothing, or more than can be read.
    fileprivate mutating func takePlan(for day: Day, now: Now) -> Reading.Plan? {
        var rest = self
        if let (found, start) = rest.takeRule(for: day, now: now) {
            self = rest
            var rule = found
            var time = rest.takeTime(on: nil, now: now)
            // "Every Friday at midnight" is when Friday ends, and by the calendar that's Saturday.
            if let atNight = time, atNight.isAtNight, atNight.value < now.dayStart {
                if let later = rule.aDayLater { rule = later } else { time = nil }
            }
            if time != nil { self = rest }
            guard !saysMore, !limitsRule else { return nil }
            // "Every day at 7am" starts tomorrow if it's past 7.
            let hasPassed = time.map { Moment(start, $0.value) < now.moment } ?? false
            return .repeating(rule, time: time?.value, from: hasPassed ? start + 1 : start)
        }
        let named = takeDay(now: now)
        let day = named ?? day
        guard let time = takeTime(on: day, now: now) else { return named == nil || saysMore ? nil : .once(.day(day)) }
        guard named == nil ? !saysAnything : !saysMore else { return nil }
        // "On March 12 at 2am" is a date. "Tonight at 2" and "on Friday at midnight" come after that day's evening. In the
        // evening, "at 2" for tomorrow is the next one too.
        let isDate = day != now.today && (named == nil || !time.isAtNight)
        let moment = isDate ? Moment(day, time.value) : now.moment(on: day, at: time.value)
        // "At 9am" is tomorrow's if it's past 9.
        let hasPassed = named == nil && moment < now.moment
        return .once(.at(hasPassed ? Moment(moment.day + 1, moment.time) : moment))
    }
}

// MARK: - Words

/// The words of a text, and which of them say when.
private struct Words {
    struct Word {
        let text: Substring
        /// In lowercase, without the punctuation around it.
        let core: String
        /// Whether a sentence or a part of it ends here.
        let ends: Bool
        /// What the title says in its place, once it's taken out.
        var instead: String?
        var isTaken = false
    }

    private let text: String
    private var words: [Word]
    /// The part of the day that the text names, which tells whether 7 is in the morning.
    private var partOfDay: PartOfDay?

    init(_ text: String) {
        self.text = text
        words = text.split(whereSeparator: \.isWhitespace).map { word in
            let core = word.drop { "\"'“‘(".contains($0) }
            let end = core.lastIndex { !"\"'”’),.;:!?".contains($0) }
            let kept = end.map { core[...$0] } ?? ""
            // Speech is written "3 p.m.", whose last dot isn't the end of a sentence.
            let text = kept.lowercased().replacing("’", with: "'")
            return Word(
                text: word, core: Self.spellings[text] ?? text,
                ends: end.map { core.index(after: $0) < core.endIndex } ?? true)
        }
        partOfDay = namedPartOfDay()
    }

    /// Other ways to write the words below. The title keeps them as they were typed.
    private static let spellings = [
        "a.m": "am", "p.m": "pm", "@": "at", "+": "&", "/": "&", "plus": "&", "thru": "through", "—": "-",
        "tmr": "tomorrow", "tmrw": "tomorrow", "tomorow": "tomorrow", "tommorow": "tomorrow", "tommorrow": "tomorrow",
        "weds": "wed", "wensday": "wednesday", "wk": "week", "wks": "weeks", "yr": "year", "yrs": "years", "hr": "hour",
        "hrs": "hours",
        "min": "minute", "mins": "minutes",
    ]

    /// What's left, as a title. If nothing is, it's the whole text.
    var title: String {
        let left = words.compactMap { $0.isTaken ? $0.instead : String($0.text) }
        guard words.contains(where: { !$0.isTaken }), var first = left.first else {
            return words.map { String($0.text) }.joined(separator: " ")
        }
        // "iPhone" stays as it is.
        if first == first.lowercased() { first = first.prefix(1).uppercased() + first.dropFirst() }
        return ([first] + left.dropFirst()).joined(separator: " ")
    }

    private func isTaken(_ index: Int) -> Bool { words.indices.contains(index) && words[index].isTaken }

    private func core(_ index: Int) -> String {
        words.indices.contains(index) && !words[index].isTaken ? words[index].core : ""
    }

    /// Whether the words from `index` on are these, with nothing ending between them.
    private func has(_ phrase: [String], at index: Int) -> Bool {
        phrase.indices.allSatisfy { core(index + $0) == phrase[$0] }
            && phrase.indices.dropLast().allSatisfy { !words[index + $0].ends }
    }

    private mutating func take(_ range: Range<Int>, instead: String? = nil) {
        for index in range { words[index].isTaken = true }
        words[range.lowerBound].instead = instead
    }
}

// MARK: - The part of the day

private enum PartOfDay {
    case morning, afternoon, evening, night

    /// What the title says once "tomorrow morning" is taken out of it.
    var phrase: String {
        switch self {
        case .morning: "in the morning"
        case .afternoon: "in the afternoon"
        case .evening: "in the evening"
        case .night: "at night"
        }
    }

    init?(_ word: String) {
        switch word {
        case "morning": self = .morning
        case "afternoon": self = .afternoon
        case "evening": self = .evening
        case "night": self = .night
        default: return nil
        }
    }

    /// "Mornings" are more than one.
    init?(ofMany word: String) {
        guard word.hasSuffix("s") else { return nil }
        self.init(String(word.dropLast()))
    }
}

extension Words {
    /// "Morning coffee" doesn't say when. "Tomorrow morning" and "in the morning" do.
    private func namedPartOfDay() -> PartOfDay? {
        for index in words.indices {
            if core(index) == "tonight" { return .night }
            guard let part = PartOfDay(core(index)) ?? PartOfDay(ofMany: core(index)) else { continue }
            let before = core(index - 1)
            if ["tomorrow", "this", "every", "each"].contains(before) || weekday(at: index - 1) != nil
                || has(["in", "the"], at: index - 2) || (before == "at" && part == .night)
            {
                return part
            }
        }
        // "Dinner on Friday at 8" isn't in the morning, and neither is "date night at 8". "Wake up at 6" is.
        if has(["get", "up"], at: 0) { return .morning }
        if core(1) == "night" { return .evening }
        return [
            "alarm": .morning, "breakfast": .morning, "wake": .morning, "dinner": .evening, "drinks": .evening,
            "supper": .evening,
        ][core(0)]
    }
}

// MARK: - The time

extension Words {
    /// A time as it was said. It may not tell the morning from the evening.
    private struct Clock {
        let hour: Int
        let minute: Int
        /// `nil` if the text doesn't say.
        let isPM: Bool?
        /// The words it takes.
        let count: Int
    }

    /// - Parameter day: The day it's for, or `nil` for every day of something that repeats.
    /// - Returns: The time, and whether the text says that it's in the night or at midnight.
    fileprivate mutating func takeTime(on day: Day?, now: Now) -> (value: TimeOfDay, isAtNight: Bool)? {
        var rest = self
        guard let time = rest.takeFirstTime(on: day, now: now) else { return nil }
        // "Call Sam at 9am and Alex at 3pm" has two, and so does "pick up at 3 drop off at 5".
        let hasMore = rest.words.indices.contains {
            let hasAt = rest.core($0 - 1) == "at"
            let isNumber = hasAt && rest.core($0) != "one" && (1...12).contains(rest.number(rest.core($0)) ?? 0)
            return (isNumber || rest.clock(at: $0, afterAt: hasAt) != nil) && !rest.isAside(hasAt ? $0 - 1 : $0)
        }
        if hasMore { return nil }
        self = rest
        return time
    }

    private mutating func takeFirstTime(on day: Day?, now: Now) -> (value: TimeOfDay, isAtNight: Bool)? {
        for index in words.indices {
            let hasAt = core(index) == "at" && !words[index].ends
            // "Friday 15:30", "15:30 tomorrow" and "tonight 7:30" need no "at".
            let isBesideDay =
                isClock(at: index)
                && (isTaken(index - 1) || isTaken(index + 1) || core(index - 1) == "tonight"
                    || core(index + 1) == "tonight")
            guard let clock = clock(at: hasAt ? index + 1 : index, afterAt: hasAt || isBesideDay) else { continue }
            let before = core(index - 1)
            // "At half past 3pm" is another time.
            guard !["half", "past", "quarter"].contains(before) else { continue }
            // "By 3pm" and "the 3pm meeting" don't say when to do it, and neither does "3pm to 4pm".
            guard hasAt || !(Self.leadsElsewhere.contains(before) || Self.articles.contains(before)) else { continue }
            var end = index + (hasAt ? 1 : 0) + clock.count
            let isListed = words[end - 1].text.hasSuffix(",") && self.clock(at: end, afterAt: true) != nil
            // "At 8 and 20" has two as well.
            let isHour = isFinal(end + 1) && (0...23).contains(Int(core(end + 1)) ?? -1)
            guard core(end) != "or", !isListed,
                !(Self.links.contains(core(end)) && (isHour || self.clock(at: end + 1, afterAt: true) != nil))
            else { continue }
            var isPM = clock.isPM
            // "At 9 in the evening" and "at 9 tonight" say which 9 it is.
            if isPM == nil, clock.hour <= 12, let partOfDay {
                isPM =
                    switch partOfDay {
                    case .morning: clock.hour == 12
                    case .afternoon, .evening: true
                    // "At 3 at night" is before the morning.
                    case .night: (5..<12).contains(clock.hour)
                    }
            }
            for part in ["morning", "afternoon", "evening", "night"] where has(["in", "the", part], at: end) {
                end += 3
            }
            if has(["at", "night"], at: end) { end += 2 }
            guard let time = time(clock, isPM: isPM, on: day, now: now) else { continue }
            let isAtNight = partOfDay == .night || (index..<end).contains { words[$0].core == "midnight" }
            take(index..<end)
            return (time, isAtNight)
        }
        return nil
    }

    private func clock(at index: Int, afterAt: Bool) -> Clock? {
        let word = core(index)
        if afterAt, word == "noon" { return Clock(hour: 12, minute: 0, isPM: true, count: 1) }
        if afterAt, word == "midnight" { return Clock(hour: 12, minute: 0, isPM: false, count: 1) }

        // "3pm" and "3:30pm" are one word, and "3 pm" is two.
        var digits = word
        var isPM: Bool?
        var count = 1
        if word.hasSuffix("am") || word.hasSuffix("pm") {
            digits.removeLast(2)
            isPM = word.hasSuffix("pm")
        } else if ["am", "pm"].contains(core(index + 1)), index < words.count, !words[index].ends {
            isPM = core(index + 1) == "pm"
            count = 2
        }
        var (hour, minute): (Int?, Int) = (nil, 0)
        let parts = digits.split(separator: ":", omittingEmptySubsequences: false)
        let isWritten = parts.count == 2
        if parts.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isASCIIDigit) }) {
            hour = Int(parts[0])
            if isWritten { minute = parts[1].count == 2 ? Int(parts[1]) ?? 60 : 60 }
            if parts.count > 2 { return nil }
        } else if let spoken = Self.hours.firstIndex(of: word), !isCapitalized(index) || index == 0 {
            // "At Five Guys" is a place.
            hour = spoken + 1
            if !words[index].ends, let spokenMinute = Self.minutes[core(index + 1)] {
                (minute, count) = (spokenMinute, 2)
                if spokenMinute >= 20, core(index + 2) == "five", !words[index + 1].ends {
                    (minute, count) = (spokenMinute + 5, 3)
                }
            }
            if ["am", "pm"].contains(core(index + count)), !words[index + count - 1].ends {
                isPM = core(index + count) == "pm"
                count += 1
            }
        }
        if isPM == nil, core(index + count) == "o'clock" { count += 1 }
        guard let hour, minute < 60, (isPM == nil ? 0...23 : 1...12).contains(hour) else { return nil }
        if isPM == nil {
            // "At 3" says when, unless it goes on like "at 3 apartments". "At 15" could be anything.
            guard afterAt, isWritten || (1...12).contains(hour) else { return nil }
            // "Tomorrow at 9 call the bank" starts with when.
            let isAtStart = words.prefix(max(0, index - 1)).allSatisfy(\.isTaken)
            guard isWritten || isAtStart || words[index + count - 1].ends || goesOn(at: index + count) else {
                return nil
            }
            // "Look at one and decide" has no time in it.
            if word == "one", Self.afterOne.contains(core(index + count)) { return nil }
        }
        return Clock(hour: hour, minute: minute, isPM: isPM, count: count)
    }

    /// Whether a number that ends here can be a time or a date, by the word that follows it.
    private func goesOn(at index: Int) -> Bool {
        index >= words.count || words[index].isTaken || Self.goingOn.contains(core(index))
            || PartOfDay(core(index)) != nil || weekday(at: index) != nil || isClock(at: index)
    }

    /// Whether the word here can only be a time beside a day, as in "Friday 3pm", "Friday 15:30" and "Friday 3-4pm".
    private func isClock(at index: Int) -> Bool {
        let word = core(index)
        if clock(at: index, afterAt: false) != nil { return true }
        if word.contains(":") || ["midnight", "noon"].contains(word) { return clock(at: index, afterAt: true) != nil }
        let parts = word.split(whereSeparator: "-–".contains)
        return parts.count == 2 && Self.isClockText(parts[1]) && parts[0].first?.isASCIIDigit == true
    }

    /// Whether the word right before this one ends a time, as in "3pm Friday", "3 pm Friday" and "at 3 Friday".
    private func followsClock(_ index: Int) -> Bool {
        let (before, second) = (core(index - 1), core(index - 2))
        if ["am", "pm"].contains(before) { return second.first?.isASCIIDigit == true }
        return Self.isClockText(before) || (second == "at" && before.allSatisfy(\.isASCIIDigit) && !before.isEmpty)
    }

    /// "3pm", "15:30" or "noon".
    private static func isClockText(_ word: some StringProtocol) -> Bool {
        if word == "noon" || word == "midnight" { return true }
        guard word.first?.isASCIIDigit == true else { return false }
        return word.hasSuffix("am") || word.hasSuffix("pm") || word.contains(":")
    }

    private func time(_ clock: Clock, isPM: Bool?, on day: Day?, now: Now) -> TimeOfDay? {
        if clock.hour > 12 || clock.hour == 0 { return TimeOfDay(hour: clock.hour, minute: clock.minute) }
        let early = TimeOfDay(hour: clock.hour % 12, minute: clock.minute)
        let late = TimeOfDay(hour: clock.hour % 12 + 12, minute: clock.minute)
        if let isPM { return isPM ? late : early }
        guard let early, let late else { return nil }
        // Tomorrow at 7 is in the evening and tomorrow at 8 in the morning, unless the text says otherwise.
        guard let day, day == now.today else { return (8..<12).contains(clock.hour) ? early : late }
        // Today, it's the next one that's still to come.
        let next = [early, late].filter { now.moment(on: day, at: $0) > now.moment }
            .min { now.moment(on: day, at: $0) < now.moment(on: day, at: $1) }
        guard let next else { return late }
        // Nobody plans 5 AM or 1 AM without saying so, except while it's night.
        let isNight = now.moment(on: day, at: next).minutes(from: day) - now.moment.minutes(from: day) < 3 * 60
        return next == early && early.minutes < 6 * 60 && !isNight ? late : next
    }

    private static let hours = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
    ]
    private static let minutes = [
        "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "twenty-five": 25,
        "thirty-five": 35, "forty-five": 45, "fifty-five": 55,
    ]
    /// What can follow a time or a date. Any other word may belong to the number, as in "at 3 apartments".
    private static let goingOn: Set = [
        "about", "and", "at", "before", "beginning", "for", "every", "from", "in", "next", "on", "or", "so", "starting",
        "then", "this", "to", "today", "tomorrow", "tonight", "until", "with",
    ]
    private static let afterOne: Set = ["about", "and", "for", "so", "then", "to", "with"]
    /// After these, a day or a time says something else than when to do it.
    private static let leadsElsewhere: Set = [
        "about", "after", "and", "around", "before", "between", "but", "by", "during", "except", "for", "from", "last",
        "not", "of", "or", "since", "than", "till", "through", "to", "until", "-", "–",
    ]
    /// "Every other Monday", "the first Monday" and "Good Friday" aren't the next one.
    private static let whichWeekday: Set = [
        "alternate", "ash", "black", "cyber", "each", "easter", "every", "fat", "fifth", "first", "fourth", "good",
        "other", "palm", "ruby", "second", "super", "third",
    ]
    private static let articles: Set = ["a", "an", "her", "his", "my", "our", "that", "the", "their", "your"]
}

// MARK: - The day

extension Words {
    fileprivate mutating func takeDay(now: Now) -> Day? {
        for index in words.indices {
            guard let (day, end) = day(at: index, now: now), !goesOnWithAnotherDay(at: end) else { continue }
            if ["beginning", "starting"].contains(core(index - 1)) { take(index - 1..<index) }
            // "Tomorrow morning" and "on Monday night" leave the part of the day in the title.
            if let part = PartOfDay(core(end)), !words[end - 1].ends {
                guard !isName(at: end - 1) else { continue }
                take(index..<end + 1, instead: part.phrase)
            } else {
                take(index..<end)
            }
            return day
        }
        // "Tonight" stays in the title too.
        return words.indices.contains { core($0) == "tonight" } ? now.today : nil
    }

    /// Whether a day that ends here is one of several, as in "Monday or Tuesday", "the 1st and the 15th" or "March 12 to 15".
    private func goesOnWithAnotherDay(at index: Int) -> Bool {
        if core(index) == "or" { return true }
        let isLinked = Self.links.contains(core(index))
        guard isLinked || words[index - 1].text.hasSuffix(",") else { return false }
        var next = index + (isLinked ? 1 : 0)
        if core(next) == "the" { next += 1 }
        return ordinal(at: next) != nil || (isLinked && (namesDay(at: next) || Int(core(next)) != nil))
    }

    /// The day that the words from `index` on name, and where they end.
    ///
    /// - Parameter isStart: Whether the word before it says that something starts that day.
    private func day(at index: Int, now: Now, isStart: Bool = false) -> (Day, end: Int)? {
        let before = core(index - 1)
        guard isStart || !(Self.leadsElsewhere.contains(before) || Self.articles.contains(before)) else { return nil }
        let next = core(index + 1)
        switch core(index) {
        case "today" where !isName(at: index): return (now.today, index + 1)
        case "tomorrow" where !isName(at: index): return (now.today + 1, index + 1)
        case "the" where has(["the", "day", "after", "tomorrow"], at: index) && !isCapitalized(index + 2):
            return (now.today + 2, index + 4)
        case "day" where has(["day", "after", "tomorrow"], at: index) && !isCapitalized(index + 1):
            return (now.today + 2, index + 3)
        case "in":
            // "In a week from Friday" is another day.
            guard ["day", "days", "week", "weeks"].contains(core(index + 2)), core(index + 3) != "from",
                let count = number(next)
            else { return nil }
            return (now.today + count * (core(index + 2).hasPrefix("week") ? 7 : 1), index + 3)
        case "next":
            // Weeks start on Monday, so on a Thursday, "next Friday" is eight days away and "on Friday" is one.
            let monday = now.today + 7 - now.today.weekday.daysAfterMonday
            if next == "week" {
                // "Next week on Friday" and "next week Friday".
                let end = core(index + 2) == "on" ? index + 3 : index + 2
                guard let weekday = oneWeekday(at: end), isWhole(at: end, startsAt: index) else {
                    return (monday, index + 2)
                }
                return (monday + weekday.daysAfterMonday, end + 1)
            }
            guard let weekday = oneWeekday(at: index + 1), isWhole(at: index + 1, startsAt: index) else { return nil }
            return (monday + weekday.daysAfterMonday, index + 2)
        case "on" where next == "the":
            if let date = date(at: index + 2, now: now) { return date }
            guard let number = ordinal(at: index + 2), isFinal(index + 2) else { return nil }
            return RepeatRule.monthly(number).next(from: now.today + 1).map { ($0, index + 3) }
        case "on", "this":
            if let weekday = oneWeekday(at: index + 1) { return day(weekday, at: index + 1, startsAt: index, now: now) }
            return core(index) == "on" ? date(at: index + 1, now: now, isSure: isAtStart(index)) : nil
        case "the": return date(at: index + 1, now: now)
        default:
            // "On Monday" was read from its "on". If it wasn't taken, as in "not on Monday", neither is this.
            guard !["next", "on", "this"].contains(before) else { return nil }
            if let weekday = oneWeekday(at: index) {
                guard !Self.whichWeekday.contains(before) else { return nil }
                return day(weekday, at: index, startsAt: index, now: now)
            }
            return date(at: index, now: now)
        }
    }

    /// The day that a weekday names, with what says which one: "Friday the 12th", "Friday, March 12" or "Friday next week".
    private func day(_ weekday: Weekday, at index: Int, startsAt start: Int, now: Now) -> (Day, end: Int)? {
        let next = core(index + 1) == "the" ? index + 2 : index + 1
        if let (day, end) = date(at: next, now: now, isSure: true), day.weekday == weekday { return (day, end) }
        if let number = ordinal(at: next), let day = RepeatRule.monthly(number).next(from: now.today),
            day.weekday == weekday
        {
            return (day, next + 1)
        }
        let week = core(index + 1) == "of" ? index + 2 : index + 1
        if has(["next", "week"], at: week) {
            return (now.today + 7 - now.today.weekday.daysAfterMonday + weekday.daysAfterMonday, week + 2)
        }
        return isWhole(at: index, startsAt: start) ? (now.today.next(weekday), index + 1) : nil
    }

    /// Whether a weekday says when. "Work on Monday slides" and "review Monday numbers" don't, and "on Monday call Sam" does.
    private func isWhole(at index: Int, startsAt start: Int) -> Bool {
        isFinal(index) || (start < index && isAtStart(start)) || followsClock(start)
    }

    /// Whether the text or a part of it starts here, maybe after a time.
    private func isAtStart(_ index: Int) -> Bool { index == 0 || words[index - 1].ends || followsClock(index) }

    /// "March 12", "Mar 12th", "March 12, 2028" or "12th of March".
    ///
    /// - Parameter isSure: Whether it's a date whatever follows. "March 12 miles" has none.
    private func date(at index: Int, now: Now, isSure: Bool = false) -> (Day, end: Int)? {
        guard let (month, day, end) = monthAndDay(at: index) else { return nil }
        if let year = Int(core(end)), (2000...2999).contains(year), let date = Day(year: year, month: month, day: day) {
            return (date, end + 1)
        }
        guard isSure || isFinal(end - 1) else { return nil }
        let year = now.today.parts.year
        // February 29 can be up to eight years away.
        return (year...year + 8).lazy.compactMap { Day(year: $0, month: month, day: day) }
            .first { $0 >= now.today }.map { ($0, end) }
    }

    private func monthAndDay(at index: Int) -> (month: Int, day: Int, end: Int)? {
        func month(_ index: Int) -> Int? { Self.month(core(index)) }
        func day(_ index: Int) -> Int? {
            ordinal(at: index) ?? Int(core(index)).flatMap { (1...31).contains($0) ? $0 : nil }
        }
        guard words.indices.contains(index), !words[index].ends else { return nil }
        if let month = month(index), let day = day(index + 1) { return (month, day, index + 2) }
        guard let day = day(index) else { return nil }
        let isSpelled = core(index + 1) == "of" && !words[index + 1].ends
        return month(index + (isSpelled ? 2 : 1)).map { ($0, day, index + (isSpelled ? 3 : 2)) }
    }

    private static func month(_ word: String) -> Int? {
        months.firstIndex { $0 == word || $0.prefix(3) == word || word == "sept" && $0 == "september" }.map { $0 + 1 }
    }

    private func number(_ word: String) -> Int? {
        if ["a", "one"].contains(word) { return 1 }
        let number = Int(word) ?? Self.hours.firstIndex(of: word).map { $0 + 1 }
        return number.flatMap { (1...999).contains($0) ? $0 : nil }
    }

    /// "4th" is 4, and so is the fourth.
    private func ordinal(at index: Int) -> Int? {
        let word = core(index)
        if core(index - 1) == "the" || (Self.month(core(index - 1)) != nil && core(index - 2) == "on"),
            let spoken = Self.ordinals.firstIndex(of: word)
        {
            return spoken + 1
        }
        guard ["st", "nd", "rd", "th"].contains(where: word.hasSuffix), let number = Int(word.dropLast(2)) else {
            return nil
        }
        return (1...31).contains(number) ? number : nil
    }

    private static let ordinals = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh",
        "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth",
        "twentieth", "twenty-first", "twenty-second", "twenty-third", "twenty-fourth", "twenty-fifth", "twenty-sixth",
        "twenty-seventh", "twenty-eighth", "twenty-ninth", "thirtieth", "thirty-first",
    ]
    private static let months = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november",
        "december",
    ]

    /// "Monday", "Mondays" or "Mon".
    private func weekday(at index: Int) -> Weekday? { core(index).isEmpty ? nil : wordedWeekday(at: index) }

    /// "Monday" or "Mon". "Mondays" is more than one.
    private func oneWeekday(at index: Int) -> Weekday? { core(index).hasSuffix("days") ? nil : weekday(at: index) }

    /// The same as `weekday(at:)`, also for a word that was taken out.
    private func wordedWeekday(at index: Int) -> Weekday? {
        guard words.indices.contains(index) else { return nil }
        let word = words[index].core
        if let weekday = Weekday(named: word.hasSuffix("days") ? String(word.dropLast()) : word) { return weekday }
        // "We sat in the sun" names no day, and "on Sat", "call Sam Sat" and "dinner sat 7pm" do.
        let isDay =
            Self.leadsToDay.contains(core(index - 1)) || (index > 0 && isCapitalized(index))
            || Self.isClockText(core(index + 1)) || Self.isClockText(core(index - 1))
        guard isDay || !["sat", "sun", "wed"].contains(word) else { return nil }
        return Weekday(shortened: word)
    }

    private func isCapitalized(_ index: Int) -> Bool {
        words.indices.contains(index) && words[index].text.first?.isUppercase == true
    }

    /// "Friday Night Lights" is a name, and so is "Watch Tomorrow Never Dies".
    private func isName(at index: Int) -> Bool {
        guard isCapitalized(index + 1), !words[index].ends else { return false }
        if PartOfDay(core(index + 1)) != nil { return isCapitalized(index + 2) }
        return weekday(at: index) == nil && isCapitalized(index) && index > 0 && !words[index - 1].ends
    }

    private static let leadsToDay: Set = ["after", "before", "by", "each", "every", "next", "on", "this", "until"]
}

// MARK: - What's left

extension Words {
    /// Whether the text says more about when than what was taken out of it. Then that's only a part, which would mean something
    /// else: "Friday 12th", "every March 5" or "Monday, Wednesday and Friday".
    fileprivate var saysMore: Bool {
        words.indices.contains { index in
            if namesDay(at: index), !isAside(index) { return true }
            guard let start = startOfWhen(at: index) else { return false }
            return isTaken(start - 1) || isTaken(index + 1)
        }
    }

    /// Whether what's left gives a rule an exception, or a start that wasn't read: "daily except weekends" or "every Monday from
    /// April".
    ///
    /// An end stays in the title, because Atrium has nowhere else to keep it. So "a pill every day until Friday" repeats, and
    /// the owner stops it.
    fileprivate var limitsRule: Bool {
        words.indices.contains { index in
            let next = core(index + 1) == "the" ? index + 2 : index + 1
            switch core(index) {
            case "beginning", "except", "excluding", "starting": return true
            case "from" where ["apart", "aside"].contains(core(index - 1)): return true
            case "after", "from", "since":
                return namesDay(at: next) || Self.month(core(next)) != nil || ["next", "now"].contains(core(next))
            default: return false
            }
        }
    }

    /// Whether what's left says anything about when, also if it's about something else. Then a time may belong to that.
    fileprivate var saysAnything: Bool {
        words.indices.contains { index in
            if namesDay(at: index) { return true }
            guard let start = startOfWhen(at: index) else { return false }
            // "The Monday meeting" and "the 4th floor" are things.
            return isFinal(index) || !Self.articles.contains(core(start - 1))
        }
    }

    /// Whether the part of a text that says when can end with this word.
    private func isFinal(_ index: Int) -> Bool {
        words.indices.contains(index) && (words[index].ends || goesOn(at: index + 1))
    }

    /// Whether the word here ends something that says when, and where that starts. It may be more than can be read, as with "in
    /// April", "next month" and "Mon-Fri".
    private func startOfWhen(at index: Int) -> Int? {
        let (word, before) = (core(index), core(index - 1))
        guard !word.isEmpty else { return nil }
        let isBeside = isTaken(index - 1) || isTaken(index + 1)
        if wordedWeekday(at: index) != nil {
            guard !isName(at: index), !isAside(index) || before == "last" else { return nil }
            return ["last", "next", "this"].contains(before) || Self.whichWeekday.contains(before) ? index - 1 : index
        }
        switch word {
        case "alternate", "each", "every", "last", "other": return isTaken(index + 1) ? index : nil
        case "next": return before == "after" ? index - 1 : nil
        // "Daily standup at 9" may repeat.
        case "daily", "weekdays", "weekends": return Self.articles.contains(before) ? nil : index
        case "annually", "fortnightly", "hourly", "monthly", "nightly", "quarterly", "weekly", "yearly":
            return isFinal(index) || isBeside || isCounted(index) ? index : nil
        // "Dentist sat at 3pm" and "sat dentist at 3pm". In "enjoy the sun at noon", it's no day.
        case "sat", "sun", "wed":
            return (isFinal(index) || isBeside || index == 0) && !Self.articles.contains(before) ? index : nil
        // "A week from now".
        case "now": return before == "from" ? index - 1 : nil
        case "christmas", "easter", "eve", "halloween", "thanksgiving", "weekend":
            return isFinal(index) || ["next", "on", "over", "the", "this"].contains(before) ? index : nil
        case "anniversary", "birthday": return [before, core(index - 2)].contains("on") ? index : nil
        // "New Year's Day" and "Labor Day".
        case "day" where isCapitalized(index) && isCapitalized(index - 1): return index - 1
        default: break
        }
        if PartOfDay(ofMany: word) != nil { return Self.articles.contains(before) ? nil : index }
        if Self.isMisspelled(word) { return index }
        // "April first" may be a name, and "the twenty first" are two words.
        if Self.ordinals.contains(word), Self.month(before) != nil || ["thirty", "twenty"].contains(before) {
            return core(index - 2) == "the" ? index - 2 : index - 1
        }
        if let length = [1, 2].first(where: { monthAndDay(at: index - $0)?.end == index + 1 }) {
            return index - length
        }
        if ordinal(at: index) != nil {
            let start = before == "the" ? index - 1 : index
            return isFinal(index) || isTaken(start - 1) || (start < index && core(start - 1) == "on") ? start : nil
        }
        if let number = Int(word) {
            // "In 2029" is a year, and "Friday 12" can be a date.
            if (2000...2999).contains(number) { return before == "in" ? index - 1 : isBeside ? index : nil }
            return isTaken(index - 1) && wordedWeekday(at: index - 1) != nil ? index : nil
        }
        if Self.month(word) != nil,
            ["each", "early", "every", "in", "last", "late", "mid", "next", "of", "this"].contains(before)
        {
            return index - 1
        }
        return startOfSpan(at: index) ?? (isListOfDays(word, after: before, isBeside: isBeside) ? index : nil)
    }

    /// "Mon-Fri", "Tue/Thu", "3/12", "12.03.", "2027-03-12" and the last part of "March 12-15".
    private func isListOfDays(_ word: String, after before: String, isBeside: Bool) -> Bool {
        let parts = word.split(whereSeparator: "-–/&+.".contains).map(String.init)
        guard parts.count > 1 else { return false }
        if parts.allSatisfy({ (Weekday(named: $0) ?? Weekday(shortened: $0)) != nil }) { return true }
        guard parts.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }) else { return false }
        if parts.count == 3 || Self.month(before) != nil { return true }
        return (isBeside || before == "on") && (word.contains(".") || word.contains("/"))
    }

    /// Where "in a few days", "next month", "every 8 hours" or "three times a week" starts, if the word here ends it.
    private func startOfSpan(at index: Int) -> Int? {
        let isLong = [
            "day", "days", "fortnight", "month", "months", "quarter", "week", "weeks", "year", "years",
        ].contains(core(index))
        guard isLong || ["hour", "hours", "minute", "minutes"].contains(core(index)) else { return nil }
        var start = index
        // "A", "few", "couple of" and "2" say how many.
        while true {
            let before = core(start - 1)
            if before == "of", core(start - 2) == "couple" {
                start -= 2
            } else if ["an", "couple", "few", "half", "several"].contains(before) || number(before) != nil {
                start -= 1
            } else {
                break
            }
        }
        switch core(start - 1) {
        case "alternate", "each", "every", "in", "other", "within": return start - 1
        case "for": return nil
        case "last", "next", "once", "per", "this", "times", "twice": return isLong ? start - 1 : nil
        // "The end of the month" and "the 1st of the month".
        case "of": return isLong && core(start - 2) == "end" ? start - 1 : nil
        case "the": return isLong && core(start - 2) == "of" ? start - 1 : nil
        default: break
        }
        // "Two weeks today", "a week on Monday" and "Friday week". A "sick day tomorrow" is a thing.
        let saysHowLong =
            start < index ? isTaken(index + 1) || isTaken(start - 1) : core(index) == "week" && isTaken(index - 1)
        return isLong && saysHowLong ? start : nil
    }

    /// Whether the word here is a day, or the last word of one, such as the 12 of "March 12".
    private func namesDay(at index: Int) -> Bool {
        let (word, before) = (core(index), core(index - 1))
        let isFinal = isFinal(index)
        if word == "tomorrow" || word == "today" { return !isName(at: index) }
        // In "prepare Monday slides tomorrow", it says which slides. "Lunch Monday dinner Friday" has two days.
        let mayBeThing = !words.indices.contains {
            words[$0].isTaken && (wordedWeekday(at: $0) != nil || Self.month(words[$0].core) != nil)
        }
        if weekday(at: index) != nil {
            let isOne =
                Self.leadsToDay.contains(before) || Self.whichWeekday.contains(before) || isLinked(at: index)
                || followsClock(index)
            return !isName(at: index) && (isFinal || isOne || !mayBeThing)
        }
        if ordinal(at: index) != nil, before == "the" || isLinked(at: index) {
            return isFinal || core(index + 1) == "of"
        }
        if [1, 2].contains(where: { monthAndDay(at: index - $0)?.end == index + 1 }) { return isFinal || !mayBeThing }
        let parts = word.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count > 1, parts.allSatisfy({ Int($0) != nil }) { return isFinal || before == "on" }
        // "Every 3 months" and "every year" aren't days, and a day or a time beside them would be a part of them.
        let units = ["day", "days", "month", "months", "week", "weeks", "weekday", "weekend", "year", "years"]
        guard units.contains(word) || PartOfDay(word) != nil else { return false }
        return ["each", "every"].contains(before) || ["each", "every"].contains(core(index - 2))
    }

    /// Whether a day comes right before this one, as in "Monday, Tuesday" and "Monday to Friday".
    private func isLinked(at index: Int) -> Bool { linkedDay(before: index) != nil }

    /// The day that this one follows in a list or a range, also if that was taken out.
    private func linkedDay(before index: Int) -> Int? {
        var last = index - 1
        while last >= 0, ["each", "every", "on", "the"].contains(words[last].core) { last -= 1 }
        guard last >= 0 else { return nil }
        if Self.links.contains(words[last].core) { last -= 1 } else if !words[last].text.hasSuffix(",") { return nil }
        guard last >= 0,
            wordedWeekday(at: last) != nil || words[last].core == "tomorrow" || words[last].core == "today"
                || ["st", "nd", "rd", "th"].contains(where: words[last].core.hasSuffix) || Int(words[last].core) != nil
        else { return nil }
        return last
    }

    /// Whether a day or a time doesn't say when to do it, as in "before Monday" and "the Monday meeting". Then another one may.
    private func isAside(_ index: Int) -> Bool {
        if let other = linkedDay(before: index) { return !words[other].isTaken && isAside(other) }
        var first = index
        while ["first", "next", "on", "this"].contains(core(first - 1)) || Self.whichWeekday.contains(core(first - 1))
            || (ordinal(at: index) != nil && core(first - 1) == "the")
        {
            first -= 1
        }
        if Self.articles.contains(core(first - 1)) { return true }
        return Self.leadsElsewhere.subtracting(["and", "but", "except", "not", "or"]).contains(core(first - 1))
    }

    private static let links: Set = ["&", "and", "or", "through", "till", "to", "until", "-", "–"]

    /// "Twice weekly", "three times daily" and "2x daily" are more than the word says by itself.
    private func isCounted(_ index: Int) -> Bool {
        let before = core(index - 1)
        return ["times", "twice"].contains(before) || (before.hasSuffix("x") && before.first?.isASCIIDigit == true)
    }

    /// "Tusday" or "febuary": a word that's one letter away from a day or a month, or has two letters swapped.
    private static func isMisspelled(_ word: String) -> Bool {
        word.count > 5 && !longNames.contains(word)
            && longNames.contains { name in
                let same = zip(word, name).prefix { $0 == $1 }.count
                let (rest, other) = (word.dropFirst(same), name.dropFirst(same))
                let isSwapped = rest.count > 1 && rest.prefix(2).elementsEqual(other.prefix(2).reversed())
                return rest.dropFirst() == other || rest == other.dropFirst() || rest.dropFirst() == other.dropFirst()
                    || (isSwapped && rest.dropFirst(2) == other.dropFirst(2))
            }
    }

    private static let longNames = (Weekday.names + months + ["tomorrow"]).filter { $0.count > 5 }
}

extension Day {
    /// The first one after this day.
    fileprivate func next(_ weekday: Weekday) -> Day {
        self + (weekday.daysAfterMonday - self.weekday.daysAfterMonday + 6) % 7 + 1
    }
}

extension Weekday {
    fileprivate var daysAfterMonday: Int { (rawValue + 5) % 7 }

    /// The days from this one to the next `other`, from 0 to 6.
    fileprivate func daysUntil(_ other: Weekday) -> Int { (other.rawValue - rawValue + 7) % 7 }

    fileprivate static let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    fileprivate init?(named name: String) {
        guard let index = Self.names.firstIndex(of: name) else { return nil }
        self = Self.allCases[index]
    }

    /// "Tue", "tues", "thu" or "thurs".
    fileprivate init?(shortened name: String) {
        let isShort = name.count == 3 || ["tues", "thur", "thurs"].contains(name)
        guard isShort, let index = Self.names.firstIndex(where: { $0.hasPrefix(name) }) else { return nil }
        self = Self.allCases[index]
    }
}

// MARK: - The rule

extension Words {
    /// - Returns: The rule, and the first day that can be due.
    fileprivate mutating func takeRule(for day: Day, now: Now) -> (RepeatRule, from: Day)? {
        let start = takeStart(now: now) ?? day
        for index in words.indices {
            guard let (found, end, instead) = rule(at: index, for: start) else { continue }
            // "Every day except Sunday" is another rule, and so is "the last Friday of every month".
            guard !["but", "except", "or"].contains(core(end)), core(index - 1) != "of" else { continue }
            var (rule, more): (RepeatRule, Range<Int>?) = (found, nil)
            // "Every week on Monday" and "every month on the 4th" say more about it.
            for index in words.indices where core(index) == "on" {
                if case .weekly = rule, instead == nil, isWeek(end - 1),
                    let (weekdays, end) = weekdays(at: index + 1)
                {
                    (rule, more) = (.weekly(weekdays), index..<end)
                } else if case .monthly = rule, core(index + 1) == "the" {
                    // A rule has one day of the month, so "on the 1st and the 15th" stays as it is, like "on the last one".
                    guard let number = ordinal(at: index + 2), !goesOnWithAnotherDay(at: index + 3) else { return nil }
                    (rule, more) = (.monthly(number), index..<index + 3)
                }
            }
            take(index..<end, instead: instead)
            if let more { take(more) }
            return (rule, start)
        }
        return nil
    }

    /// Takes out "starting Monday" and "from Monday".
    private mutating func takeStart(now: Now) -> Day? {
        for index in words.indices
        where ["beginning", "from", "starting"].contains(core(index)) && !words[index].ends
            && !["apart", "aside"].contains(core(index - 1))
        {
            guard let (day, end) = day(at: index + 1, now: now, isStart: true), !goesOnWithAnotherDay(at: end) else {
                continue
            }
            take(index..<end)
            return day
        }
        return nil
    }

    private func isWeek(_ index: Int) -> Bool { ["week", "weekly"].contains(words[index].core) }

    /// The rule that the words from `index` on name, where they end, and what the title says instead.
    private func rule(at index: Int, for day: Day) -> (RepeatRule, end: Int, instead: String?)? {
        let (before, next) = (core(index - 1), core(index + 1))
        // "Take pills daily", and not "write the daily report", "daily except weekends" or "twice weekly".
        let isAlone =
            isFinal(index) && !isCounted(index) && !Self.leadsElsewhere.contains(before)
            && !Self.articles.contains(before)
        switch core(index) {
        case "daily" where isAlone, "everyday" where isAlone: return (.daily, index + 1, nil)
        case "weekdays" where isAlone: return (.weekdays, index + 1, nil)
        case "weekends" where isAlone: return (.weekly([.saturday, .sunday]), index + 1, nil)
        case "weekly" where isAlone: return (.weekly([day.weekday]), index + 1, nil)
        case "monthly" where isAlone: return (.monthly(day.parts.day), index + 1, nil)
        case "every", "each":
            guard !words[index].ends else { return nil }
            switch next {
            case "day": return (.daily, index + 2, nil)
            case "weekday": return (.weekdays, index + 2, nil)
            // Something for every weekend waits from Saturday until it's done.
            case "weekend": return (.weekly([.saturday]), index + 2, nil)
            case "week": return (.weekly([day.weekday]), index + 2, nil)
            case "month": return (.monthly(day.parts.day), index + 2, nil)
            default: break
            }
            if let part = PartOfDay(next) { return (.daily, index + 2, part.phrase) }
            guard let (weekdays, end) = weekdays(at: index + 1) else { return nil }
            if let part = PartOfDay(core(end)), !words[end - 1].ends {
                return (.weekly(weekdays), end + 1, part.phrase)
            }
            return (.weekly(weekdays), end, nil)
        case "on":
            if next == "weekdays" { return (.weekdays, index + 2, nil) }
            if next == "weekends" { return (.weekly([.saturday, .sunday]), index + 2, nil) }
            if next == "the", let number = ordinal(at: index + 2),
                has(["of", "every", "month"], at: index + 3) || has(["of", "each", "month"], at: index + 3)
            {
                return (.monthly(number), index + 6, nil)
            }
            // "On Mondays" repeats, and "on Monday" doesn't.
            guard next.hasSuffix("days"), let (weekdays, end) = weekdays(at: index + 1) else { return nil }
            return (.weekly(weekdays), end, nil)
        default:
            // "Soccer Saturdays" repeats, and "plan for Saturdays" doesn't say when.
            guard core(index).hasSuffix("days"), let (weekdays, end) = weekdays(at: index), isFinal(end - 1),
                !Self.articles.contains(before), !Self.leadsElsewhere.contains(before),
                !Self.whichWeekday.contains(before)
            else { return nil }
            return (.weekly(weekdays), end, nil)
        }
    }

    /// "Monday", "Mondays and Wednesdays", "Monday, Wednesday and Friday", "Monday and every Thursday" or "Monday to Friday".
    private func weekdays(at index: Int) -> (Set<Weekday>, end: Int)? {
        guard let first = weekday(at: index) else { return nil }
        var (weekdays, end): (Set<Weekday>, Int) = ([first], index + 1)
        if ["to", "through", "-", "–"].contains(core(end)), !words[index].ends, let last = weekday(at: end + 1) {
            weekdays = Set(Weekday.allCases.filter { first.daysUntil($0) <= first.daysUntil(last) })
            return (weekdays, end + 2)
        }
        while true {
            var after = ["and", "&"].contains(core(end)) ? end + 1 : end
            guard after > end || words[end - 1].text.hasSuffix(",") else { break }
            if ["each", "every", "on"].contains(core(after)) { after += 1 }
            guard let another = weekday(at: after) else { break }
            weekdays.insert(another)
            end = after + 1
        }
        return (weekdays, end)
    }
}

extension RepeatRule {
    /// The same rule with each of its days a day later. Months differ in length, so there's none after the 28th, 29th and 30th.
    fileprivate var aDayLater: RepeatRule? {
        switch self {
        case .weekly(let weekdays): .weekly(Set(weekdays.map { Weekday.allCases[$0.rawValue % 7] }))
        case .monthly(let day) where day < 28: .monthly(day + 1)
        case .monthly(31): .monthly(1)
        case .monthly: nil
        default: self
        }
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
