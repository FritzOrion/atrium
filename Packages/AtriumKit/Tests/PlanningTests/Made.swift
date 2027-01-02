import Foundation
import Planning
import Testing

/// Thursday, March 4, 2027, unless a test says otherwise.
let thursday = day("2027-03-04")

func day(_ text: String) -> Day {
    guard let day = Day(text) else { fatalError("Not a day: \(text)") }
    return day
}

func moment(_ text: String) -> Moment {
    guard let moment = Moment(text) else { fatalError("Not a moment: \(text)") }
    return moment
}

func date(_ text: String, zone: String = "UTC") -> Date {
    let moment = moment(text)
    let (parts, minutes) = (moment.day.parts, moment.time.minutes)
    let components = DateComponents(
        calendar: calendar(zone), year: parts.year, month: parts.month, day: parts.day, hour: minutes / 60,
        minute: minutes % 60)
    guard let date = components.date else { fatalError("Not a date: \(text)") }
    return date
}

func calendar(_ zone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
    return calendar
}

func now(_ text: String = "2027-03-04T10:20") -> Now {
    guard let dayStart = TimeOfDay(hour: 5) else { fatalError("5 AM is a time") }
    return Now(date(text), calendar: calendar(), dayStart: dayStart)
}

/// IDs that sort by their number.
func id(_ number: Int) -> UUID {
    let digits = String(number)
    let text = "00000000-0000-0000-0000-" + String(repeating: "0", count: 12 - digits.count) + digits
    guard let id = UUID(uuidString: text) else { fatalError("Not an ID: \(number)") }
    return id
}

func item(_ number: Int, _ when: When, goal: Goal? = nil, minutes: Int? = nil, done: String? = nil) -> PlanItem {
    PlanItem(
        id: id(number), title: "Task \(number)", when: when, firstDay: now().day(of: when), minutes: minutes,
        goal: goal,
        doneAt: done.map { date($0) }, addedAt: date("2027-03-01T09:00").addingTimeInterval(Double(number)))
}

func at(_ text: String) -> When { .at(moment(text)) }
