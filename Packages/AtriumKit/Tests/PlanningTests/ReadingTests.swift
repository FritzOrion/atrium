import Planning
import Testing

@Suite("Reading what the owner types")
struct ReadingTests {
    /// Reads a text and writes what it understood: the title, then the day, time or rule.
    private func read(_ text: String, at time: String = "2027-03-04T10:20", for day: Day? = nil) -> String {
        let now = now(time)
        let reading = Reading(text, now: now, for: day ?? now.today)
        return switch reading.plan {
        case .once(let when): "\(reading.title) | \(when.stored ?? "later")"
        case .repeating(let rule, let time, _):
            "\(reading.title) | \(rule.stored)" + (time.map { " at \($0.text)" } ?? "")
        }
    }

    @Test(
        "Times",
        arguments: [
            ("Call Alex", "Call Alex | 2027-03-04"),
            ("Call Alex at 3pm", "Call Alex | 2027-03-04T15:00"),
            ("Call Alex at 3:30 PM about rent", "Call Alex about rent | 2027-03-04T15:30"),
            ("Call Alex 3pm", "Call Alex | 2027-03-04T15:00"),
            ("Call Alex at 3 p.m.", "Call Alex | 2027-03-04T15:00"),
            ("call Alex back at two.", "Call Alex back | 2027-03-04T14:00"),
            ("a workout at five thirty", "A workout | 2027-03-04T17:30"),
            ("Dinner at seven forty-five", "Dinner | 2027-03-04T19:45"),
            ("Dinner at seven forty five pm", "Dinner | 2027-03-04T19:45"),
            ("Lunch at noon", "Lunch | 2027-03-04T12:00"),
            ("Party at midnight", "Party | 2027-03-05T00:00"),
            ("Pick up Sam at 15:20", "Pick up Sam | 2027-03-04T15:20"),
            ("Stretch at 11", "Stretch | 2027-03-04T11:00"),
            ("Stretch at 9", "Stretch | 2027-03-04T21:00"),
            ("Stretch at 6 o'clock", "Stretch | 2027-03-04T18:00"),
            ("At 4, water the plants", "Water the plants | 2027-03-04T16:00"),
            ("At four water the plants", "Water the plants | 2027-03-04T16:00"),
            ("Do laundry tonight", "Do laundry tonight | 2027-03-04"),
            ("Do laundry tonight at 9", "Do laundry tonight | 2027-03-04T21:00"),
            ("Read at 11 at night", "Read | 2027-03-04T23:00"),
            ("Feed the baby at 3 at night", "Feed the baby | 2027-03-05T03:00"),
            ("Take medicine tonight at 1", "Take medicine tonight | 2027-03-05T01:00"),
            ("Visit Sam at 12 at night", "Visit Sam | 2027-03-05T00:00"),
            ("Wake up at 6", "Wake up | 2027-03-05T06:00"),
            ("Get up tomorrow at 6", "Get up | 2027-03-05T06:00"),
            ("Alarm tomorrow at 5:30", "Alarm | 2027-03-05T05:30"),
            ("Drinks Friday at 8", "Drinks | 2027-03-05T20:00"),
            ("Date night Friday at 8", "Date night | 2027-03-05T20:00"),
            ("Dentist @ 3pm tomorrow", "Dentist | 2027-03-05T15:00"),
            ("Enjoy the sun at noon", "Enjoy the sun | 2027-03-04T12:00"),
            // Two times, and a time that's only half understood.
            ("Dentist at 3 leave at 2", "Dentist at 3 leave at 2 | 2027-03-04"),
            ("Pick up kids at 3 drop off at 5", "Pick up kids at 3 drop off at 5 | 2027-03-04"),
            ("Call Sam at three oh five pm", "Call Sam at three oh five pm | 2027-03-04"),
            ("Take pills at 8 and 20", "Take pills at 8 and 20 | 2027-03-04"),
        ])
    func times(text: String, understood: String) {
        #expect(read(text) == understood)
    }

    @Test(
        "Days",
        arguments: [
            ("Send Priya the invoice tomorrow", "Send Priya the invoice | 2027-03-05"),
            ("Tomorrow I have to send Priya the invoice.", "I have to send Priya the invoice. | 2027-03-05"),
            ("Tomorrow, call the bank", "Call the bank | 2027-03-05"),
            ("Tomorrow at 9 call the bank", "Call the bank | 2027-03-05T09:00"),
            ("Call the bank tomorrow morning", "Call the bank in the morning | 2027-03-05"),
            ("Call the bank tomorrow morning at 7", "Call the bank in the morning | 2027-03-05T07:00"),
            ("Call the bank tomorrow at 7", "Call the bank | 2027-03-05T19:00"),
            ("Call the bank tomorrow at 8", "Call the bank | 2027-03-05T08:00"),
            ("Call the bank tomorrow at 12", "Call the bank | 2027-03-05T12:00"),
            ("Run at 6 in the morning tomorrow", "Run | 2027-03-05T06:00"),
            ("Pack the day after tomorrow", "Pack | 2027-03-06"),
            ("Dentist on Monday at 9", "Dentist | 2027-03-08T09:00"),
            ("Dentist Monday at 9", "Dentist | 2027-03-08T09:00"),
            ("Dentist on Monday morning", "Dentist in the morning | 2027-03-08"),
            ("Movie on Friday night at 8", "Movie at night | 2027-03-05T20:00"),
            ("Dinner on Thursday", "Dinner | 2027-03-11"),
            ("Dinner this Friday", "Dinner | 2027-03-05"),
            ("Dinner next Friday", "Dinner | 2027-03-12"),
            ("Dinner next Monday", "Dinner | 2027-03-08"),
            ("Plan the trip next week", "Plan the trip | 2027-03-08"),
            ("Check the paint in 3 days", "Check the paint | 2027-03-07"),
            ("Check the paint in two weeks", "Check the paint | 2027-03-18"),
            ("Check the paint in a week", "Check the paint | 2027-03-11"),
            ("Renew the lease March 12", "Renew the lease | 2027-03-12"),
            ("Renew the lease on March 12th at 2pm", "Renew the lease | 2027-03-12T14:00"),
            ("Renew the lease on January 5", "Renew the lease | 2028-01-05"),
            ("Renew the lease on January 5, 2029", "Renew the lease | 2029-01-05"),
            ("Pay rent on the 1st", "Pay rent | 2027-04-01"),
            ("Pay rent on the 4th", "Pay rent | 2027-04-04"),
            ("Celebrate on February 29", "Celebrate | 2028-02-29"),
            ("Call Mom today", "Call Mom | 2027-03-04"),
            // A day with a name is the one on the calendar, also in its early hours.
            ("Flight on March 12 at 2am", "Flight | 2027-03-12T02:00"),
            ("Airport Friday at 4:30am", "Airport | 2027-03-05T04:30"),
            ("Train tomorrow at 1am", "Train | 2027-03-05T01:00"),
            ("Airport on March 12 at 4:30am", "Airport | 2027-03-12T04:30"),
            ("Dentist Mar 12 at 9am", "Dentist | 2027-03-12T09:00"),
            ("Dentist on Mon at 9am", "Dentist | 2027-03-08T09:00"),
            ("Call Sam Fri at 3pm", "Call Sam | 2027-03-05T15:00"),
            ("Dentist Friday 3pm", "Dentist | 2027-03-05T15:00"),
            ("Dentist Fri 3 pm", "Dentist | 2027-03-05T15:00"),
            ("Friday 3pm dentist", "Dentist | 2027-03-05T15:00"),
            ("Dentist Friday 15:30", "Dentist | 2027-03-05T15:30"),
            ("3pm Friday dentist", "Dentist | 2027-03-05T15:00"),
            ("Flight 22:30 tomorrow", "Flight | 2027-03-05T22:30"),
            ("Lunch Friday noon", "Lunch | 2027-03-05T12:00"),
            ("Dinner sat 7pm", "Dinner | 2027-03-06T19:00"),
            ("Dinner on Friday at 8", "Dinner | 2027-03-05T20:00"),
            ("Breakfast with Sam on Friday at 7", "Breakfast with Sam | 2027-03-05T07:00"),
            ("Interview Friday 3-4pm", "Interview 3-4pm | 2027-03-05"),
            ("Call Sam Friday at half past 3", "Call Sam at half past 3 | 2027-03-05"),
            ("Diet starting Monday", "Diet | 2027-03-08"),
            ("Sick day tomorrow", "Sick day | 2027-03-05"),
            ("Plan the week on Sunday", "Plan the week | 2027-03-07"),
            ("Half marathon Saturday 8am", "Half marathon | 2027-03-06T08:00"),
            ("Celebrate our 5th anniversary on Friday", "Celebrate our 5th anniversary | 2027-03-05"),
            ("Ask April on Friday about the trip", "Ask April about the trip | 2027-03-05"),
            ("Dentist tomorrow 10:15", "Dentist | 2027-03-05T10:15"),
            ("Dentist March 12 2pm", "Dentist | 2027-03-12T14:00"),
            ("Call Sam on Sat", "Call Sam | 2027-03-06"),
            ("Flight on the 12th of March at 9am", "Flight | 2027-03-12T09:00"),
            ("Flight 12 March at 9am", "Flight | 2027-03-12T09:00"),
            ("Pay rent on the first", "Pay rent | 2027-04-01"),
            // Another day may be there if it doesn't say when.
            ("Buy tickets tomorrow for Friday", "Buy tickets for Friday | 2027-03-05"),
            ("Tomorrow at 9 prepare the Monday meeting", "Prepare the Monday meeting | 2027-03-05T09:00"),
            ("Buy candy tomorrow for Friday and Saturday", "Buy candy for Friday and Saturday | 2027-03-05"),
            ("Move the dentist to Friday tomorrow", "Move the dentist to Friday | 2027-03-05"),
            ("Prepare Monday slides tomorrow", "Prepare Monday slides | 2027-03-05"),
            ("Buy Friday dinner tomorrow at 5pm", "Buy Friday dinner | 2027-03-05T17:00"),
            ("Lunch Monday dinner Friday", "Lunch Monday dinner Friday | 2027-03-04"),
            ("Call Mom tomorrow, first thing", "Call Mom first thing | 2027-03-05"),
            // Nobody means the midnight that Friday starts with.
            ("Party on Friday at midnight", "Party | 2027-03-06T00:00"),
        ])
    func days(text: String, understood: String) {
        #expect(read(text) == understood)
    }

    @Test(
        "What repeats",
        arguments: [
            ("Take out the trash every Tuesday", "Take out the trash | weekly 3"),
            ("Every Tuesday take out the trash", "Take out the trash | weekly 3"),
            ("Every day at 9 take vitamins", "Take vitamins | daily at 09:00"),
            ("Take out the trash every Tuesday at 7pm", "Take out the trash | weekly 3 at 19:00"),
            ("Yoga every Tuesday 7pm", "Yoga | weekly 3 at 19:00"),
            ("Yoga every Tuesday 19:30", "Yoga | weekly 3 at 19:30"),
            ("Take out the trash every Tuesday evening at 7", "Take out the trash in the evening | weekly 3 at 19:00"),
            ("Gym on Mondays", "Gym | weekly 2"),
            ("Gym on Mondays and Wednesdays at 6", "Gym | weekly 2 4 at 18:00"),
            ("Soccer Saturdays 10am", "Soccer | weekly 7 at 10:00"),
            ("Take pills daily at 9am", "Take pills | daily at 09:00"),
            ("Run weekdays at 7am", "Run | weekly 2 3 4 5 6 at 07:00"),
            ("Gym weekends at 10am", "Gym | weekly 1 7 at 10:00"),
            ("Review the budget weekly on Friday", "Review the budget | weekly 6"),
            ("Pay rent monthly on the 1st", "Pay rent | monthly 1"),
            ("Take pills every day from Monday at 9am", "Take pills | daily at 09:00"),
            ("Gym every Monday, Wednesday and Friday", "Gym | weekly 2 4 6"),
            ("Tidy the kitchen every day", "Tidy the kitchen | daily"),
            ("Tidy the kitchen everyday", "Tidy the kitchen | daily"),
            ("Stretch every morning at 7", "Stretch in the morning | daily at 07:00"),
            ("Read every night", "Read at night | daily"),
            ("Check the mail every weekday", "Check the mail | weekly 2 3 4 5 6"),
            ("Check the mail on weekdays at noon", "Check the mail | weekly 2 3 4 5 6 at 12:00"),
            ("Call Mom every weekend", "Call Mom | weekly 7"),
            ("Water the plants on weekends", "Water the plants | weekly 1 7"),
            ("Clean the car every week", "Clean the car | weekly 5"),
            ("Clean the car every week on Sunday", "Clean the car | weekly 1"),
            ("Pay rent every month", "Pay rent | monthly 4"),
            ("Pay rent every month on the 1st", "Pay rent | monthly 1"),
            ("Pay rent on the 31st of every month", "Pay rent | monthly 31"),
            ("Pay rent on the 1st of each month", "Pay rent | monthly 1"),
            ("Gym every Monday to Friday", "Gym | weekly 2 3 4 5 6"),
            ("Gym every week on Monday and Thursday", "Gym | weekly 2 5"),
            ("Take a pill every Monday at 4am", "Take a pill | weekly 2 at 04:00"),
            ("Gym every Monday and every Thursday", "Gym | weekly 2 5"),
            ("Gym on Mondays, on Thursdays", "Gym | weekly 2 5"),
            ("Gym every Mon, Wed and Fri at 6pm", "Gym | weekly 2 4 6 at 18:00"),
            ("Pay rent every month on the first", "Pay rent | monthly 1"),
            ("Take out the trash every week starting Monday", "Take out the trash | weekly 2"),
            ("Pay rent every month starting on April 2", "Pay rent | monthly 2"),
            // Of several times, it takes none.
            ("Take pills every day at 8am, 2pm and 8pm", "Take pills at 8am, 2pm and 8pm | daily"),
            ("Take pills at 8, 2 and 8 every day", "Take pills at 8, 2 and 8 | daily"),
            ("Take a pill every day until Friday at 9am", "Take a pill until Friday | daily at 09:00"),
            // Monday's midnight is the one that Tuesday starts with.
            ("Back up every Monday at midnight", "Back up | weekly 3 at 00:00"),
            ("Back up on the 1st of every month at midnight", "Back up | monthly 2 at 00:00"),
            ("Back up on the 31st of every month at midnight", "Back up | monthly 1 at 00:00"),
            // No rule says "the day after the 30th", so the time stays in the title.
            ("Back up on the 30th of every month at midnight", "Back up at midnight | monthly 30"),
        ])
    func rules(text: String, understood: String) {
        #expect(read(text) == understood)
    }

    @Test("What repeats starts with the next one that's still to come")
    func firstDay() {
        func start(_ text: String, for day: Day = thursday) -> Day? {
            guard case .repeating(_, _, let start) = Reading(text, now: now(), for: day).plan else { return nil }
            return start
        }
        #expect(start("Stretch every day") == thursday)
        #expect(start("Stretch every day at 3pm") == thursday)
        #expect(start("Stretch every day at 7am") == thursday + 1)
        #expect(start("Stretch every day at 7am", for: thursday + 1) == thursday + 1)
        #expect(start("Stretch every day starting tomorrow") == thursday + 1)
        #expect(start("Stretch every day at 7am starting tomorrow") == thursday + 1)
        #expect(start("Gym every Tuesday starting March 20") == thursday + 16)
        #expect(start("Stretch every day from Monday") == thursday + 4)
    }

    @Test(
        "What it isn't sure about stays in the title",
        arguments: [
            "Look at 3 apartments", "Send the report by 3pm", "Submit taxes before March 12", "Prepare the 3pm meeting",
            "Work from 3pm to 5pm", "Meeting 3pm to 4pm", "Fix the tap on the 4th floor", "Review Monday numbers",
            "Buy everyday shoes", "Move it to Friday", "Water the plants every other week", "Pay taxes every year",
            "Change the filter every 3 months", "March 12 miles", "Ask about tomorrow", "Prepare for Monday",
            "Read Genesis 3:16",
            "At 25", "Buy 2 lamps", "Meet at 13", "Plan the summer", "May I call Sam", "One thing at a time",
            "Look at two or three apartments", "Look at 3 or 4 apartments", "Look at one and decide",
            "Watch Friday Night Lights", "Water the plants every other Monday", "Book club every second Tuesday",
            "Book club on the first Monday", "Call Mom every day except Sunday", "Take pills at 8am and 8pm",
            "Gym Monday and Wednesday", "Call on Monday or Tuesday", "Call Sam back in a day or two",
            "Pay rent every month on the 1st and 15th", "Gym not on Monday",
            // A part of these would say something else than the whole.
            "Yoga Monday 6pm or Tuesday 7pm", "Yoga Monday 6pm, next Tuesday 7pm", "Run 5 km 24:30", "Run 5 km 22:30",
            "Gym Monday, Wednesday and Friday", "Gym on Monday, Wednesday and Friday at 6pm",
            "Meet Sam tomorrow, Friday",
            "Run Monday at 7am and Thursday at 6pm", "Call Sam at 9am and Alex at 3pm",
            "Every Monday call Sam on Tuesday",
            "Run every Monday at 7am and Thursday at 6pm", "Call Mom every day at 9 except Sunday",
            "Call Mom on the last Friday of every month", "Pay rent every month on the last day",
            "Pay rent on the 1st and the 15th",
            "Pay rent on the 1st, 15th", "Back up every Tuesday and on the 1st", "Trip March 12 to 15",
            "Call on March 5, March 9",
            "Every two weeks on Monday call Mom", "Dentist on the 1st Monday", "Book club every second Tuesday at 7pm",
            "Water the plants every 2 days at 9am", "Call Mom every first Monday of the month",
            // The time may belong to a day that it can't read, or that doesn't say when.
            "Dentist on 3/12 at 9am", "Dinner this weekend at 7pm", "Call Sam next month at 3pm",
            "Meet Sam tomorrow or Friday at 3pm",
            "Party on New Year's Eve at 10pm", "Finish the report by Friday at 5pm",
            "Check in 24 hours before Friday at 9am",
            // These are names, or words of their own.
            "Work on Monday slides", "Watch The Day After Tomorrow", "Meet at Five Guys",
            "Plan Black Friday", "Shop on Black Friday at 9am", "Get some sun at home", "Look at where we sat",
        ])
    func unsure(_ text: String) {
        #expect(read(text) == "\(text) | 2027-03-04")
    }

    @Test("In the evening, things are for tomorrow unless they say otherwise")
    func inTheEvening() {
        let evening = "2027-03-04T21:30"
        func read(_ text: String) -> String { self.read(text, at: evening, for: thursday + 1) }
        #expect(read("Call the bank") == "Call the bank | 2027-03-05")
        #expect(read("Call the bank at 9") == "Call the bank | 2027-03-05T09:00")
        #expect(read("Do laundry tonight") == "Do laundry tonight | 2027-03-04")
        #expect(read("Clean the car every week") == "Clean the car | weekly 6")
        #expect(read("Set an alarm at 4:30am") == "Set an alarm | 2027-03-05T04:30")
        #expect(read("Set an alarm tomorrow at 4:30am") == "Set an alarm | 2027-03-05T04:30")
        #expect(read("Take medicine at 2 at night") == "Take medicine | 2027-03-05T02:00")
        #expect(read("Party at midnight") == "Party | 2027-03-05T00:00")
    }

    @Test("After midnight, it's still today")
    func afterMidnight() {
        #expect(read("Go to bed at 1", at: "2027-03-05T00:30") == "Go to bed | 2027-03-05T01:00")
        #expect(read("Call Sam tomorrow", at: "2027-03-05T00:30") == "Call Sam | 2027-03-05")
    }

    @Test("A time that has passed is tomorrow's, unless the text says today")
    func passedTimes() {
        #expect(read("Call Sam at 9am") == "Call Sam | 2027-03-05T09:00")
        #expect(read("Call Sam today at 9am") == "Call Sam | 2027-03-04T09:00")
        #expect(read("Call Sam at 3", at: "2027-03-04T23:30") == "Call Sam | 2027-03-05T15:00")
        #expect(read("Go to bed at 12:10am", at: "2027-03-05T00:30") == "Go to bed | 2027-03-06T00:10")
    }

    @Test(
        "Titles",
        arguments: [
            ("tomorrow", "tomorrow | 2027-03-05"), ("every Tuesday", "every Tuesday | weekly 3"),
            ("iPhone case", "iPhone case | 2027-03-04"),
            ("  buy   milk \n and eggs ", "Buy milk and eggs | 2027-03-04"), ("", " | 2027-03-04"),
            ("...", "... | 2027-03-04"),
            ("éclairs", "Éclairs | 2027-03-04"), ("“Call Sam” tomorrow", "“Call Sam” | 2027-03-05"),
            ("Call Sam (tomorrow)", "Call Sam | 2027-03-05"),
        ])
    func titles(text: String, understood: String) {
        #expect(read(text) == understood)
    }

    /// Whatever the owner types, each word is in the title or says when, and the order stays.
    @Test("No word is lost, whatever the owner types")
    func noWordLost() {
        let when: Set = [
            "at", "on", "in", "the", "every", "each", "next", "this", "a", "and", "of", "day", "days", "week", "weeks",
            "month", "weekday", "weekdays", "weekend", "weekends", "today", "tomorrow", "after", "morning", "evening",
            "night", "monday", "tuesday", "mondays", "march", "12", "3", "3pm", "pm", "4th", "five", "thirty", "noon",
            "starting", "first", "mon", "fri",
        ]
        let other = ["call", "Alex", "bank", "to", "by", "for", "rent,", "home.", "or", "until", "my"]
        let words = when.sorted() + other
        var random = Seeded(state: 1)
        for _ in 0..<20_000 {
            let typed = (0..<Int.random(in: 1...9, using: &random)).map { _ in words.randomElement(using: &random) ?? ""
            }
            let title = Reading(typed.joined(separator: " "), now: now(), for: thursday).title
            var left = title.lowercased().split(separator: " ").map(String.init)[...]
            for word in typed.map({ $0.lowercased() }) {
                if left.first == word {
                    left.removeFirst()
                } else if !when.contains(word) {
                    Issue.record("“\(typed.joined(separator: " "))” lost “\(word)” in “\(title)”")
                    return
                }
                // The part of the day comes back in other words.
                for phrase in [["in", "the", "morning"], ["in", "the", "evening"], ["at", "night"]]
                where ["morning", "evening", "night"].contains(word) && left.starts(with: phrase) {
                    left.removeFirst(phrase.count)
                }
            }
        }
    }

    /// The title can't tell the owner that a day is gone, so the plan has to have it.
    @Test("A weekday that leaves the title is one that the plan is for")
    func noDayLost() {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let other = [
            "call", "Alex", "on", "every", "and", "or", "at", "9", "3pm", "tomorrow", "next", "the", "1st", "until",
            "each",
            "week", "to", "starting", "first", "before", "Good",
        ]
        var random = Seeded(state: 2)
        for _ in 0..<10_000 {
            let words = (0..<Int.random(in: 2...6, using: &random)).map { _ in
                (Bool.random(using: &random) ? names : other).randomElement(using: &random)!
                    + (Int.random(in: 0..<5, using: &random) == 0 ? "," : "")
            }
            let text = words.joined(separator: " ")
            let reading = Reading(text, now: now(), for: thursday)
            var left = reading.title.lowercased().replacing(",", with: "").split(separator: " ").map(String.init)
            for (word, weekday) in words.compactMap({ word in
                names.firstIndex(of: word.replacing(",", with: "")).map {
                    (names[$0].lowercased(), Weekday.allCases[$0])
                }
            }) {
                if let index = left.firstIndex(of: word) {
                    left.remove(at: index)
                    continue
                }
                let isPlanned =
                    switch reading.plan {
                    case .once(.at(let moment)): moment.day.weekday == weekday
                    case .once(.day(let day)): day.weekday == weekday
                    case .repeating(.weekly(let days), _, let start): days.contains(weekday) || start.weekday == weekday
                    case .repeating(_, _, let start): start.weekday == weekday || (start - 1).weekday == weekday
                    default: false
                    }
                if !isPlanned { Issue.record("“\(text)” lost \(word) in “\(reading.title)”, \(reading.plan)") }
            }
        }
    }

    @Test("No scrap of a text stops it")
    func scraps() {
        let scraps = [
            "15:00", ":", "3:", ":30", "-", "–", "3-", "3-4pm", "12-15", "1/", "3/12", "2027-03-12", "99:99", "am",
            "pm", "3", "0", "12th",
            "99th", "the", "on", "at", "in", "a", "of", "next", "last", "every", "each", "other", "week", "weeks",
            "day", "days", "month",
            "couple", "few", "March", "Friday", "Fri", "sat", "Fridays", "tomorrow", "tonight", "noon", "midnight",
            "daily", "from",
            "starting", "and", "or", "to", ",", "“", "”.", "...", "()", "half", "past", "Day", "five", "thirty", "call",
            "Sam",
        ]
        var random = Seeded(state: 4)
        for _ in 0..<5000 {
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in scraps.randomElement(using: &random)! }
                .joined(separator: " ")
            for (time, day) in [("2027-03-04T10:20", thursday), ("2027-03-04T21:30", thursday + 1)] {
                let reading = Reading(text, now: now(time), for: day)
                if reading.title.isEmpty { Issue.record("“\(text)” has no title") }
            }
        }
    }

    @Test("A text that keeps a day in its title is planned for no other")
    func allOrNothing() {
        let days = ["Monday", "Tuesday", "Wednesday", "Friday", "Saturday", "Sunday", "tomorrow"]
        // A day beside any of these says when. In "the Monday meeting" and "review Monday numbers", it says which one.
        let other = ["with Alex", "on", "every", "and", "or", "at 9", "at two", "3pm", "15:30", "next", "starting"]
        var random = Seeded(state: 3)
        var kept = 0
        for _ in 0..<5000 {
            let words = (0..<Int.random(in: 2...6, using: &random)).map { _ in
                (Bool.random(using: &random) ? days : other).randomElement(using: &random)!
                    + (Int.random(in: 0..<5, using: &random) == 0 ? "," : "")
            }
            let text = "Call " + words.joined(separator: " ")
            let reading = Reading(text, now: now(), for: thursday)
            guard days.contains(where: reading.title.contains) else { continue }
            kept += 1
            if reading.plan != .once(.day(thursday)) {
                Issue.record("“\(text)” became “\(reading.title)”, \(reading.plan)")
            }
        }
        #expect(kept > 500)
    }
}

/// A made-up source of chance that gives the same every time.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
