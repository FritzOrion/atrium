import Foundation
import Testing

@testable import EmbeddedSites

/// A made-up site: chat on `chat.example.com`, signing in on `auth.example.net` or `chat.example.com/login`.
let site = EmbeddedSite(
    id: "example",
    name: "Example Chat",
    home: "https://chat.example.com/",
    domains: ["Example.com."],
    signInPages: [
        PageMatch(host: "AUTH.example.net"),
        PageMatch(host: "chat.example.com", pathPrefixes: ["/login/", "/magic-link"]),
    ],
    dataStoreID: "00000000-0000-4000-8000-000000000001"
)

func url(_ string: String) -> URL {
    URL(string: string)!
}

/// A fixed calendar in a zone with daylight saving, so the tests don't depend on the machine's settings.
let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

func date(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}
