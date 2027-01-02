import Planning
import Testing

/// Builds thousands of texts from parts whose meaning is known. Each must be planned for just that, or stay as it is. A wrong
/// guess would put something on a day that the owner didn't mean.
@Suite("Texts with a known meaning")
struct ReadingMeaningTests {
    enum Meaning: Hashable {
        case day(Day), rule(RepeatRule)
        /// No day or rule says the same, so the text stays as it is.
        case unreadable
    }

    /// What each part means on Thursday, March 4. Most can also stay as they are.
    private static let parts: [(text: String, meaning: Meaning)] = [
        ("tomorrow", .day(thursday + 1)), ("on Friday", .day(thursday + 1)), ("Friday", .day(thursday + 1)),
        ("Fri", .day(thursday + 1)),
        ("this Friday", .day(thursday + 1)), ("next Friday", .day(thursday + 8)),
        ("Friday next week", .day(thursday + 8)),
        ("on Friday of next week", .day(thursday + 8)), ("next week on Friday", .day(thursday + 8)),
        ("Friday week", .day(thursday + 8)),
        ("Friday 12th", .day(thursday + 8)), ("on Friday the 12th", .day(thursday + 8)),
        ("on Friday 12", .day(thursday + 8)),
        ("Friday, March 12", .day(thursday + 8)), ("on Friday 12 March", .day(thursday + 8)),
        ("Saturday March 12", .unreadable),
        ("March 12", .day(thursday + 8)), ("on Mar 12th", .day(thursday + 8)), ("on the 12th", .day(thursday + 8)),
        ("the 12th of March", .day(thursday + 8)), ("2027-03-12", .day(thursday + 8)), ("on 3/12", .day(thursday + 8)),
        ("in 8 days", .day(thursday + 8)), ("in a week", .day(thursday + 7)),
        ("a week from tomorrow", .day(thursday + 8)),
        ("March 12 next year", .unreadable), ("March 12 in 2029", .unreadable), ("every March 12", .unreadable),
        ("on the 12th next month", .unreadable),
        ("on the 12th of next month", .unreadable), ("March 12-15", .unreadable), ("March 12 to 15", .unreadable),
        ("March 12 and 13", .unreadable),
        ("in two months", .unreadable), ("in a few days", .unreadable), ("in a couple of days", .unreadable),
        ("in April", .unreadable),
        ("next month", .unreadable), ("this weekend", .unreadable), ("on New Year's Day", .unreadable),
        ("on Friday in two weeks", .unreadable),
        ("on Friday after next", .unreadable), ("the Friday after next", .unreadable), ("last Friday", .unreadable),
        ("on the first Friday", .unreadable),
        ("Friday or Saturday", .unreadable), ("Friday and Saturday", .unreadable), ("Friday, Saturday", .unreadable),
        ("Mon-Fri", .unreadable),
        ("Tue/Thu", .unreadable), ("by Friday", .unreadable), ("before Friday", .unreadable),
        ("after March 12", .unreadable), ("not on Friday", .unreadable),
        ("the day after Friday", .unreadable), ("two days before Friday", .unreadable),
        ("at the end of the month", .unreadable),
        ("on the 1st of the month", .unreadable),
        ("tmrw", .day(thursday + 1)), ("tommorow", .day(thursday + 1)), ("in 8 days from now", .unreadable),
        ("in 2 wks", .day(thursday + 14)), ("in a week from Friday", .unreadable), ("a week from now", .unreadable),
        ("on the twelfth", .day(thursday + 8)), ("the twelfth of March", .day(thursday + 8)),
        ("on March twelfth", .day(thursday + 8)), ("April first", .unreadable),
        ("on the twenty-first", .day(thursday + 17)),
        ("on the twenty first", .unreadable), ("Weds", .day(thursday + 6)), ("on Wensday", .day(thursday + 6)),
        ("Thrusday", .unreadable), ("fri", .day(thursday + 1)), ("sun", .day(thursday + 3)),
        ("sat", .day(thursday + 2)),
        ("Friday & Saturday", .unreadable), ("Friday + Saturday", .unreadable), ("Friday / Saturday", .unreadable),
        ("Friday thru Sunday", .unreadable), ("Friday plus Sunday", .unreadable), ("Friday also Sunday", .unreadable),
        ("March 12 & March 14", .unreadable), ("March 12 thru March 14", .unreadable), ("March 12 & 14", .unreadable),
        ("Monday Wednesday Friday", .unreadable),

        ("every day", .rule(.daily)), ("daily", .rule(.daily)), ("each day", .rule(.daily)),
        ("every weekday", .rule(.weekdays)), ("weekdays", .rule(.weekdays)),
        ("every Friday", .rule(.weekly([.friday]))), ("on Fridays", .rule(.weekly([.friday]))),
        ("Fridays", .rule(.weekly([.friday]))),
        ("every week on Friday", .rule(.weekly([.friday]))), ("weekly on Friday", .rule(.weekly([.friday]))),
        ("every Friday and Saturday", .rule(.weekly([.friday, .saturday]))),
        ("Fridays and Saturdays", .rule(.weekly([.friday, .saturday]))),
        ("every month on the 12th", .rule(.monthly(12))),
        ("monthly on the 12th", .rule(.monthly(12))), ("on the 12th of every month", .rule(.monthly(12))),
        ("every other Friday", .unreadable), ("every second Friday", .unreadable), ("every 2nd Friday", .unreadable),
        ("every second day", .unreadable),
        ("every 2 weeks", .unreadable), ("every two weeks on Friday", .unreadable), ("every 8 hours", .unreadable),
        ("once a week", .unreadable),
        ("once a week on Friday", .unreadable), ("three times a week", .unreadable), ("twice a day", .unreadable),
        ("every year", .unreadable),
        ("yearly on March 12", .unreadable), ("every quarter", .unreadable),
        ("every month on the 2nd Friday", .unreadable),
        ("every month on the last day", .unreadable), ("every month on the 1st and 15th", .unreadable),
        ("every first Friday", .unreadable),
        ("every Friday in March", .unreadable), ("every day except Friday", .unreadable),
        ("every weekday but Friday", .unreadable),
        ("every Mon-Fri", .unreadable), ("every Tue/Thu", .unreadable),
        ("every day from Monday to Friday", .unreadable),
        ("every Friday or Saturday", .unreadable),
        ("Fridays + Saturdays", .rule(.weekly([.friday, .saturday]))), ("every Monday thru Friday", .rule(.weekdays)),
        ("Friday and Saturday afternoons", .unreadable), ("daily except weekends", .unreadable),
        ("every day apart from Friday", .unreadable),
        ("every Friday starting in April", .unreadable), ("every Friday from April", .unreadable),
        ("every Friday after March 12", .unreadable), ("every Friday from next month", .unreadable),
        ("twice weekly", .unreadable), ("three times daily", .unreadable), ("2x daily", .unreadable),
    ]

    /// These are always understood.
    private static let understood: Set = [
        "tomorrow", "on Friday", "Friday", "next Friday", "Friday next week", "Friday 12th", "on Friday the 12th",
        "Friday, March 12", "March 12", "on the 12th", "in 8 days", "every day", "daily", "every weekday",
        "every Friday",
        "on Fridays", "every Friday and Saturday", "every month on the 12th",
    ]

    private static let tasks = ["call Sam", "dentist", "review the budget", "buy 2 lamps for Alex"]

    @Test("A text is planned for what it means, or stays as it is", arguments: ["", "at 3pm", "3pm", "at 3", "15:00"])
    func knownMeanings(time: String) {
        for (when, meaning) in Self.parts {
            for task in Self.tasks {
                let orders = [
                    [task, when, time], [task, time, when], [when, time, task], [time, when, task], [time, task, when],
                    [when, task, time], [task, when + ",", time], [when + ",", task, time],
                ]
                for (number, parts) in orders.enumerated() {
                    let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
                    let mayStay = number > 1 || !Self.understood.contains(when)
                    if let problem = problem(text, task: task, time: time, meaning: meaning, mayStay: mayStay) {
                        Issue.record("“\(text)” \(problem)")
                    }
                }
            }
        }
    }

    private func problem(_ text: String, task: String, time: String, meaning: Meaning, mayStay: Bool) -> String? {
        let reading = Reading(text, now: now(), for: thursday)
        let title = reading.title.lowercased()
        if title == text.lowercased(), reading.plan == .once(.day(thursday)) {
            return mayStay ? nil : "wasn't understood"
        }
        let found: Meaning
        var foundTime: TimeOfDay?
        switch reading.plan {
        case .once(.at(let moment)): (found, foundTime) = (.day(moment.day), moment.time)
        case .once(.day(let day)): found = .day(day)
        case .once: found = .unreadable
        case .repeating(let rule, let time, _): (found, foundTime) = (.rule(rule), time)
        }
        let became = "became “\(reading.title)”, \(reading.plan)"
        guard found == meaning, meaning != .unreadable else { return became }
        // A time that isn't read stays where the owner sees it.
        if foundTime == nil, !time.isEmpty {
            return title.contains(task.lowercased()) && title.contains(time) ? nil : became
        }
        let isRightTime = time.isEmpty ? foundTime == nil : foundTime == TimeOfDay(hour: 15)
        return isRightTime && title == task.lowercased() ? nil : became
    }
}
