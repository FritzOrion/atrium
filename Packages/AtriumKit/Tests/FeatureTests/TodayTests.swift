import Core
import Foundation
import Testing

@testable import Dashboard

@Suite("Today")
struct TodayTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(hour: Int, minute: Int = 0) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: hour, minute: minute))!
    }

    @Test(
        "The day's greeting follows the clock before noon, and never says evening",
        arguments: [(11, "Good morning"), (12, "Good afternoon"), (16, "Good afternoon"), (20, "Good afternoon")]
    )
    func daytimeGreeting(hour: Int, greeting: String) {
        #expect(HeroCopy.daytimeGreeting(at: date(hour: hour), calendar: Self.calendar) == greeting)
    }

    @Test("Greetings use the owner's name only when there is one")
    func greetingName() {
        let named = HeroCopy(
            phase: .morning, now: date(hour: 8), owner: OwnerConfig(ownerDisplayName: "Sam"), calendar: Self.calendar)
        #expect(named.title == "Good morning, Sam.")
        let generic = HeroCopy(phase: .day, now: date(hour: 13), owner: .generic, calendar: Self.calendar)
        #expect(generic.title == "Good afternoon.")
    }

    @Test("Every phase has the hero's words")
    func copy() {
        for phase in DayPhase.allCases {
            let copy = HeroCopy(phase: phase, now: date(hour: 12), owner: .generic, calendar: Self.calendar)
            #expect(!copy.title.isEmpty && !copy.eyebrow.isEmpty && !copy.action.isEmpty)
            #expect(!copy.lines.isEmpty && !copy.steps.isEmpty)
        }
    }

    @Test("The cards keep their order, and news rests at night")
    func cards() {
        let day = TodayCard.cards(for: .day).map(\.id)
        #expect(day == ["agenda", "top3", "habits", "important", "readiness", "checkin", "news", "brain", "weather"])
        #expect(TodayCard.cards(for: .night).map(\.id) == day.filter { $0 != "news" })
        #expect(Set(day).count == day.count)
    }

    @Test("A card's glyph defaults to its accent's")
    func cardGlyphs() throws {
        let agenda = try #require(TodayCard.all.first { $0.id == "agenda" })
        #expect(agenda.systemImage == agenda.accent.systemImage)
        let weather = try #require(TodayCard.all.first { $0.id == "weather" })
        #expect(weather.systemImage == "cloud.sun")
    }
}
