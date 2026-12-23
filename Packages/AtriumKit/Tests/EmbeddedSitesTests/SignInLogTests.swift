import Foundation
import Testing

@testable import EmbeddedSites

@MainActor
@Suite("The sign-in log on the device")
final class SignInLogTests {
    let folder: URL
    let file: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "SignInLogTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        file = folder.appending(path: SignInLog.fileName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test("A new log starts empty, saves what it notes, and another log reads it back")
    func savesAndReads() {
        let log = SignInLog(.file(file))
        log.loadIfNeeded()
        #expect(log.record.events.isEmpty)
        #expect(!exists(file))

        log.note(.signIn, site: "example", at: date(3, 1, 9), calendar: calendar)
        log.note(.site, site: "example", at: date(3, 1, 10), calendar: calendar)
        #expect(log.problem == nil)

        let reread = SignInLog(.file(file))
        reread.loadIfNeeded()
        #expect(reread.record == log.record)
        #expect(reread.record.events.map(\.kind) == [.signInNeeded, .signedIn, .used])
    }

    @Test("The file holds only site IDs, kinds of events and dates, which the owner can read")
    func fileContents() throws {
        let log = SignInLog(.file(file))
        log.note(.site, site: "example", at: date(3, 1, 10), calendar: calendar)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let events = try #require(json["events"] as? [[String: Any]])
        #expect(json.keys.sorted() == ["events"])
        #expect(events.count == 1)
        #expect(events[0].keys.sorted() == ["date", "kind", "site"])
        // ISO 8601 in UTC: 10:00 in Berlin in March is 09:00Z.
        #expect(events[0]["date"] as? String == "2027-03-01T09:00:00Z")
    }

    @Test("Making a log reads nothing: the file is read when it's first needed")
    func lazy() {
        let log = SignInLog(.file(file))
        // Written after the log was made, before it was used.
        let earlier = SignInLog(.file(file))
        earlier.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        log.loadIfNeeded()
        #expect(log.record.events.count == 1)
    }

    @Test("Notes that change nothing don't rewrite the file")
    func unchangedNotSaved() throws {
        let log = SignInLog(.file(file))
        log.note(.site, site: "example", at: date(3, 1, 9), calendar: calendar)
        try FileManager.default.removeItem(at: file)
        log.note(.site, site: "example", at: date(3, 1, 10), calendar: calendar)
        log.note(.elsewhere, site: "example", at: date(3, 1, 11), calendar: calendar)
        #expect(!exists(file))
    }

    @Test("Forgetting a site removes its events, keeps the others, and saves")
    func forget() {
        let log = SignInLog(.file(file))
        log.note(.site, site: "a", at: date(3, 1), calendar: calendar)
        log.note(.site, site: "b", at: date(3, 1), calendar: calendar)
        log.forget(site: "a")

        let reread = SignInLog(.file(file))
        reread.loadIfNeeded()
        #expect(reread.record.events.map(\.site) == ["b"])
    }

    @Test("A file Atrium can't read as a record is moved aside, and a new record starts")
    func unreadable() throws {
        let garbage = Data("not a record".utf8)
        try garbage.write(to: file)
        let log = SignInLog(.file(file))
        log.loadIfNeeded()
        #expect(log.problem == .unreadable)
        #expect(log.record.events.isEmpty)
        #expect(try Data(contentsOf: folder.appending(path: SignInLog.unreadableFileName)) == garbage)

        log.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        let reread = SignInLog(.file(file))
        reread.loadIfNeeded()
        #expect(reread.record == log.record)
    }

    @Test("A file that can't be read is never replaced")
    func couldNotRead() throws {
        // A folder where the file should be: it exists, but can't be read as a file.
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let log = SignInLog(.file(file))
        log.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        #expect(log.problem == .couldNotRead)
        #expect(log.record.events.count == 1)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false), isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }

    @Test("When saving fails it says so, and the next save that works clears it")
    func couldNotSave() throws {
        let missing = folder.appending(path: "missing", directoryHint: .isDirectory)
        let log = SignInLog(.file(missing.appending(path: SignInLog.fileName)))
        log.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        #expect(log.problem == .couldNotSave)

        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: false)
        log.note(.site, site: "example", at: date(3, 2), calendar: calendar)
        #expect(log.problem == nil)
        let reread = SignInLog(.file(missing.appending(path: SignInLog.fileName)))
        reread.loadIfNeeded()
        #expect(reread.record.events.count == 2)
    }

    @Test("A log in memory starts with its record and never touches a file")
    func memory() throws {
        var start = SignInRecord()
        start.note(.site, site: "example", at: date(3, 1), calendar: calendar)
        let log = SignInLog(.memory(start))
        #expect(log.record == start)
        log.note(.signIn, site: "example", at: date(3, 2), calendar: calendar)
        #expect(log.record.events.count == 2)
        #expect(log.problem == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).isEmpty)
    }
}
