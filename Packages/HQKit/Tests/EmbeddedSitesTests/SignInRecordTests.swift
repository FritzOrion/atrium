import Foundation
import Testing

@testable import EmbeddedSites

@Suite("The sign-in record")
struct SignInRecordTests {
    private typealias Kind = SignInRecord.EventKind

    private func kinds(_ record: SignInRecord, site: String = "example") -> [Kind] {
        record.events.filter { $0.site == site }.map(\.kind)
    }

    @Test("Using the tab is noted once a day")
    func usedOncePerDay() {
        var record = SignInRecord()
        do {
            let changed = record.note(.site, site: "example", at: date(3, 1, 9), calendar: calendar)
            #expect(changed)
        }
        do {
            let unchanged = record.note(.site, site: "example", at: date(3, 1, 23), calendar: calendar)
            #expect(!unchanged)
        }
        do {
            let changed = record.note(.site, site: "example", at: date(3, 2, 0), calendar: calendar)
            #expect(changed)
        }
        #expect(kinds(record) == [.used, .used])
    }

    @Test("A sign-in page means a sign-in was needed, once per sign-in; the site's page after it means signed in")
    func signingIn() {
        var record = SignInRecord()
        do {
            let changed = record.note(.signIn, site: "example", at: date(3, 1, 9), calendar: calendar)
            #expect(changed)
        }
        do {
            let unchanged = record.note(.signIn, site: "example", at: date(3, 1, 9), calendar: calendar)
            #expect(!unchanged)
        }
        do {
            let changed = record.note(.site, site: "example", at: date(3, 1, 10), calendar: calendar)
            #expect(changed)
        }
        #expect(kinds(record) == [.signInNeeded, .signedIn, .used])
        // Back on the site, later the same day: nothing new.
        do {
            let unchanged = record.note(.site, site: "example", at: date(3, 1, 11), calendar: calendar)
            #expect(!unchanged)
        }
    }

    @Test("Pages on other websites change nothing")
    func elsewhere() {
        var record = SignInRecord()
        do {
            let unchanged = record.note(.elsewhere, site: "example", at: date(3, 1), calendar: calendar)
            #expect(!unchanged)
        }
        record.note(.signIn, site: "example", at: date(3, 1), calendar: calendar)
        do {
            let unchanged = record.note(.elsewhere, site: "example", at: date(3, 1), calendar: calendar)
            #expect(!unchanged)
        }
        #expect(kinds(record) == [.signInNeeded])
    }

    @Test("Each site has its own record")
    func sitesApart() {
        var record = SignInRecord()
        record.note(.signIn, site: "a", at: date(3, 1), calendar: calendar)
        record.note(.site, site: "b", at: date(3, 1), calendar: calendar)
        record.note(.site, site: "a", at: date(3, 1), calendar: calendar)
        #expect(kinds(record, site: "a") == [.signInNeeded, .signedIn, .used])
        #expect(kinds(record, site: "b") == [.used])
        record.forget(site: "a")
        #expect(kinds(record, site: "a").isEmpty)
        #expect(kinds(record, site: "b") == [.used])
    }

    @Test("Never signed in: no sign-in, nothing needed")
    func neverSignedIn() {
        var record = SignInRecord()
        record.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        let summary = record.summary(for: "example", now: date(3, 5), calendar: calendar)
        #expect(summary == SignInSummary(daysUsed: 1, lastUsed: date(3, 1)))
        #expect(!summary.reachedGoal)
        #expect(record.summary(for: "other", now: date(3, 5), calendar: calendar) == SignInSummary())
    }

    @Test("A sign-in that lasts 30 days reaches the goal")
    func lastingSignIn() {
        var record = SignInRecord()
        record.note(.signIn, site: "example", at: date(3, 1, 20), calendar: calendar)
        record.note(.site, site: "example", at: date(3, 1, 21), calendar: calendar)
        let early = record.summary(for: "example", now: date(3, 30, 23), calendar: calendar)
        #expect(early.daysSignedIn == 29)
        #expect(!early.reachedGoal)
        // Clocks go forward in Berlin on 28 March: whole days still count as days.
        let summary = record.summary(for: "example", now: date(3, 31, 1), calendar: calendar)
        #expect(summary.signedInSince == date(3, 1, 21))
        #expect(summary.daysSignedIn == 30)
        #expect(summary.longestDays == 30)
        #expect(summary.signInsNeededSinceFirst == 0)
        #expect(summary.reachedGoal)
    }

    @Test("Signing in again starts a new sign-in and is counted; the longest one is kept")
    func signingInAgain() {
        var record = SignInRecord()
        record.note(.signIn, site: "example", at: date(3, 1), calendar: calendar)
        record.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        record.note(.signIn, site: "example", at: date(3, 11), calendar: calendar)
        // While the sign-in page is showing, there's no current sign-in.
        let between = record.summary(for: "example", now: date(3, 11), calendar: calendar)
        #expect(between.signedInSince == nil)
        #expect(between.daysSignedIn == nil)
        #expect(between.longestDays == 10)
        record.note(.site, site: "example", at: date(3, 12), calendar: calendar)
        let summary = record.summary(for: "example", now: date(3, 15), calendar: calendar)
        #expect(summary.signedInSince == date(3, 12))
        #expect(summary.daysSignedIn == 3)
        #expect(summary.longestDays == 10)
        #expect(summary.signInsNeededSinceFirst == 1)
        #expect(summary.daysUsed == 2)
        #expect(summary.lastUsed == date(3, 12))
    }

    @Test("The record survives being saved and read back")
    func codable() throws {
        var record = SignInRecord()
        record.note(.signIn, site: "example", at: date(3, 1, 9), calendar: calendar)
        record.note(.site, site: "example", at: date(3, 1, 10), calendar: calendar)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(record)
        #expect(try decoder.decode(SignInRecord.self, from: data) == record)
        // It holds site IDs, event kinds and dates, nothing more.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"signedIn\""))
        #expect(!text.contains("http"))
    }

    @Test("Past the limit, the oldest events go")
    func limit() {
        let start = date(1, 1, year: 2027)
        let old = (0..<SignInRecord.eventLimit + 5).map { day in
            SignInRecord.Event(site: "example", kind: .used, date: start.addingTimeInterval(Double(day) * 86_400))
        }
        var record = SignInRecord(events: old)
        #expect(record.events.count == SignInRecord.eventLimit)
        #expect(record.events.first == old[5])
        record.note(.signIn, site: "example", at: date(1, 1, year: 2040), calendar: calendar)
        #expect(record.events.count == SignInRecord.eventLimit)
        #expect(record.events.first == old[6])
        #expect(record.events.last?.kind == .signInNeeded)
    }
}
