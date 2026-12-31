import DesignSystem
import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("What the sync screens and Today say")
struct SyncWordsTests {
    /// Words at 0:30 in the morning on March 3, 2027 in `zone`, unless `now` says otherwise.
    func words(_ now: String = "2027-03-03 00:30", locale: String = "en_US", zone: TimeZone = .gmt) throws -> SyncWords
    {
        SyncWords(
            now: try date(now, zone: zone), locale: Locale(identifier: locale),
            calendar: Calendar(identifier: .gregorian),
            timeZone: zone)
    }

    func date(_ text: String, zone: TimeZone = .gmt) throws -> Date {
        let style = Date.VerbatimFormatStyle(
            format:
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: zone, calendar: Calendar(identifier: .gregorian))
        return try style.parseStrategy.parse(text)
    }

    /// Plain spaces, because the system puts a narrow one before AM and PM.
    func plain(_ text: String) -> String {
        text.replacing("\u{202F}", with: " ")
    }

    @Test(
        "Dates follow the owner's day, across midnight and the new year",
        arguments: [
            ("2027-03-03 00:30", "Just now", "just now"),
            ("2027-03-03 00:29", "Today at 12:29 AM", "today at 12:29 AM"),
            ("2027-03-02 23:59", "Yesterday at 11:59 PM", "yesterday at 11:59 PM"),
            ("2027-03-02 00:00", "Yesterday at 12:00 AM", "yesterday at 12:00 AM"),
            ("2027-03-01 23:59", "Mar 1 at 11:59 PM", "Mar 1 at 11:59 PM"),
            ("2026-12-31 08:05", "Dec 31, 2026 at 8:05 AM", "Dec 31, 2026 at 8:05 AM"),
            // The clock was ahead, and is right again.
            ("2027-03-03 07:00", "Today at 7:00 AM", "today at 7:00 AM"),
            ("2027-03-04 07:00", "Mar 4 at 7:00 AM", "Mar 4 at 7:00 AM"),
        ])
    func dates(text: String, expected: String, inSentence: String) throws {
        let words = try words()
        let date = try date(text)
        #expect(plain(words.date(date)) == expected)
        #expect(plain(words.date(date, isInSentence: true)) == inSentence)
    }

    @Test("Just before midnight, a minute ago is just now, and a minute later the same moment is yesterday")
    func midnight() throws {
        let synced = try date("2027-03-02 23:59")
        #expect(try words("2027-03-02 23:59").date(synced) == "Just now")
        #expect(plain(try words("2027-03-03 00:00").date(synced)) == "Yesterday at 11:59 PM")
    }

    @Test("The dates of two texts name their days, even today, so the owner can compare them")
    func days() throws {
        let words = try words()
        #expect(plain(words.day(words.now)) == "Mar 3 at 12:30 AM")
        #expect(plain(words.day(try date("2026-12-31 08:05"))) == "Dec 31, 2026 at 8:05 AM")
    }

    @Test("Dates and numbers are written the way the owner's region writes them, in the device's time zone")
    func locales() throws {
        let moment = try date("2027-03-02 18:15")
        #expect(try words(locale: "en_GB").date(moment) == "Yesterday at 18:15")
        #expect(try words(locale: "en_DE").changes(1200) == "1.200 changes")
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(plain(try words("2027-03-03 09:30", zone: tokyo).date(moment)) == "Today at 3:15 AM")
    }

    @Test("One is singular")
    func plurals() throws {
        let words = try words()
        #expect(words.changes(1) == "1 change")
        #expect(words.changes(2) == "2 changes")
        #expect(words.changes(1200) == "1,200 changes")
    }

    @Test(
        "How wrong the clock is, and which way",
        arguments: [
            (14.3, "14 minutes ahead"), (-11, "11 minutes behind"), (60, "1 hour ahead"),
            (200, "3 hours, 20 minutes ahead"), (-3187, "2 days, 5 hours behind"), (1500, "1 day, 1 hour ahead"),
        ])
    func clock(minutes: Double, expected: String) throws {
        #expect(try words().clock(wrongBy: minutes * minute) == expected)
    }

    @Test("A refused change is what the card says first, whatever else is going on")
    func refusedCard() throws {
        let words = try words()
        let one = SyncCard(.cantConnect, refused: .init(count: 1, last: words.now), on: "iPad", words: words)
        #expect(one.status == "Change refused")
        #expect(one.message.hasPrefix("The sync service sent a change that wasn't signed with your key."))
        let more = SyncCard(.upToDate, refused: .init(count: 3, last: words.now), on: "iPad", words: words)
        #expect(more.message.hasPrefix("The sync service sent 3 changes that weren't signed with your key."))
    }

    @Test("The card names this kind of device, and counts what it sends")
    func cards() throws {
        let words = try words()
        func message(_ status: SyncModel.Status) -> String {
            SyncCard(status, refused: nil, on: "iPad", words: words).message
        }
        #expect(message(.sending(1)) == "Sending 1 change. You can keep working or close Atrium.")
        #expect(message(.cantConnect).contains("saved on this iPad"))
        #expect(message(.clockWrong(by: -11 * minute)).hasPrefix("This iPad's clock is 11 minutes behind."))
        #expect(message(.failed).contains("Your changes are safe on this iPad"))
        #expect(message(.signedOut(.neverSignedIn)) == "This iPad shows only what's already on it.")
        #expect(message(.signedOut(.byOwner)).hasPrefix("You signed out on this iPad, so it no longer syncs."))
        #expect(
            message(.signedOut(.removed)).hasPrefix("This iPad was removed from your devices, so it no longer syncs."))
    }

    // MARK: - Kept texts

    static let written = Date(timeIntervalSince1970: 1_803_000_000)

    func entry(
        _ name: String?, _ state: ItemNow.State = .here(text: "now", editedAt: written, isInTrash: false),
        text: String = "kept", word: String = "note", item: SyncedItem = SyncedItem("notes", UUID())
    ) -> KeptEntry {
        let key = KeptKey(address: ItemAddress(table: "sealedNotes", id: item.id), column: "body", time: "")
        return KeptEntry(
            text: KeptText(
                item: item, itemWord: word, label: "Note", writtenAt: Self.written, text: text, key: key),
            item: ItemNow(name: name, state: state))
    }

    @Test("What the item holds now is said plainly for every way its text can end")
    func now() throws {
        let words = try words()
        let here = entry("Cabin").now(words)
        #expect(here.title.hasPrefix("In the note now · Feb 19 at "))
        #expect((here.text, here.note) == ("now", nil))

        let trashed = entry("Cabin", .here(text: "now", editedAt: nil, isInTrash: true)).now(words)
        #expect(trashed == .init(title: "In the note now", text: "now", note: "This note is in the trash."))
        // Nothing but spaces reads as nothing.
        #expect(entry("Cabin", .here(text: " \n", editedAt: nil, isInTrash: false)).now(words).text == nil)

        #expect(
            entry(nil, .waiting).now(words)
                == .init(title: "The note", note: "Atrium can't show this note on this device yet."))
        let erased = entry(nil, .erased).now(words)
        #expect(erased.title == "The note")
        #expect(erased.note?.hasPrefix("This note was erased. This text goes 30 days after that, ") == true)
        #expect(entry(" ").title == "Untitled note")
        #expect(entry(nil, .waiting, word: "AI chat").title == "AI chat")
    }

    @Test("Removing says what stays, but not for an item that's gone")
    func removeWarning() {
        #expect(entry("Cabin").removeWarning.hasSuffix("The note keeps the text it has now."))
        #expect(!entry(nil, .erased).removeWarning.contains("keeps"))
    }

    @Test("The list shows how a text starts on one line, and a very long text is cut only on the screen")
    func longTexts() {
        #expect(entry("Cabin", text: "Bring:\n\n- the lantern\n").preview == "Bring: - the lantern")
        let long = String(repeating: "a", count: 25_000)
        #expect(entry("Cabin", text: long).preview.count == 300)
        #expect(ShownText(long) == ShownText(long + "b"))
        #expect(ShownText(long).isCut)
        #expect(ShownText(long).text.count == 10_001)
        #expect(!ShownText(String(repeating: "a", count: 10_000)).isCut)
    }

    @Test("Today names the newest text's item, and counts the others by item")
    func keptNotice() throws {
        let cabin = SyncedItem("notes", UUID())
        func message(_ entries: KeptEntry...) -> String? { SyncModel.Notice.kept(entries)?.message }
        #expect(SyncModel.Notice.kept([]) == nil)
        #expect(message(entry("Cabin")) == "“Cabin” changed on two devices. The later edit shows.")
        // Its title and its body both lost.
        #expect(
            message(entry("Cabin", item: cabin), entry("Cabin", item: cabin))
                == "“Cabin” changed on two devices. The later edits show.")
        #expect(
            message(entry(nil, .erased), entry("Cabin"))
                == "“Cabin” and 1 other changed on two devices. The later edits show.")
        #expect(
            message(entry("A"), entry("B"), entry("C"))
                == "“A” and 2 others changed on two devices. The later edits show.")
        #expect(message(entry(nil, .erased)) == "The note it's from was erased. You can still copy it.")
        let two = try #require(SyncModel.Notice.kept([entry("A"), entry("B")]))
        #expect((two.title, two.actionTitle) == ("Atrium kept 2 texts for you", "See them"))
    }

    @Test("Today says how many changes were refused")
    func refusedNotice() throws {
        let words = try words()
        #expect(SyncModel.Notice.refused(1, words: words).title == "Atrium refused a change")
        let more = SyncModel.Notice.refused(3, words: words)
        #expect(more.title == "Atrium refused 3 changes")
        #expect(more.message.hasPrefix("They weren't"))
    }
}
