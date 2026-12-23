import Core
import Foundation
import Observation

/// The sign-in record (`SignInRecord`), kept in a file on this device: `sign-in-record.json` in Atrium's folder
/// (`DeviceFolder`).
///
/// Every tab notes its pages here. The file holds site IDs, kinds of events and dates, in JSON the owner can
/// read. With the rest of Atrium's folder it stays out of iPhone and iPad backups, and it never syncs.
///
/// It reads the file the first time it's needed, not when it's made, so making one has no side effects.
@Observable
@MainActor
public final class SignInLog {
    /// Where the record is kept.
    public enum Storage: Sendable {
        /// `sign-in-record.json` in Atrium's folder on this device.
        case device
        /// A file of the caller's choosing, for tests.
        case file(URL)
        /// Only in memory, starting with a given record: previews, screenshots and tests.
        case memory(SignInRecord)
    }

    /// Something that stopped the record from being read or saved. The sign-in test shows it.
    public enum Problem: Equatable, Sendable {
        /// The file couldn't be read. Atrium keeps a new record in memory and leaves the file alone.
        case couldNotRead
        /// The file wasn't a record Atrium can read. Atrium moved it aside, to `sign-in-record.unreadable.json`, and
        /// started a new one.
        case unreadable
        /// The record couldn't be saved. Until it can, new events are kept only in memory.
        case couldNotSave
    }

    public static let fileName = "sign-in-record.json"
    public static let unreadableFileName = "sign-in-record.unreadable.json"

    public private(set) var record: SignInRecord
    public private(set) var problem: Problem?

    @ObservationIgnored private let storage: Storage
    @ObservationIgnored private var isLoaded = false
    /// Whether saving may replace the file. It's off when the file couldn't be read, so a passing problem
    /// never costs the record.
    @ObservationIgnored private var maySave = true

    public init(_ storage: Storage) {
        self.storage = storage
        if case .memory(let record) = storage {
            self.record = record
            isLoaded = true
        } else {
            self.record = SignInRecord()
        }
    }

    /// Reads the file, the first time it's called. The tabs call it before they note anything, and the sign-in
    /// test before it shows the record.
    public func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let file = fileURL() else { return }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            if !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return }
            maySave = false
            problem = .couldNotRead
            return
        }
        do {
            record = try Self.decoder.decode(SignInRecord.self, from: data)
        } catch {
            let aside = file.deletingLastPathComponent().appending(path: Self.unreadableFileName)
            try? FileManager.default.removeItem(at: aside)
            do {
                try FileManager.default.moveItem(at: file, to: aside)
                problem = .unreadable
            } catch {
                maySave = false
                problem = .couldNotRead
            }
        }
    }

    /// Notes the kind of page a site's tab is showing, and saves the record if that changed it.
    public func note(_ kind: Page.Kind, site: String, at date: Date = .now, calendar: Calendar = .current) {
        loadIfNeeded()
        if record.note(kind, site: site, at: date, calendar: calendar) {
            save()
        }
    }

    /// Removes everything about a site, as when the owner makes Atrium forget its sign-in.
    public func forget(site: String) {
        loadIfNeeded()
        let before = record
        record.forget(site: site)
        if record != before {
            save()
        }
    }

    private func save() {
        guard maySave, let file = fileURL() else { return }
        do {
            try Self.encoder.encode(record).write(to: file, options: .atomic)
            if problem == .couldNotSave { problem = nil }
        } catch {
            problem = .couldNotSave
        }
    }

    /// The file, or `nil` when the record lives only in memory or Atrium's folder couldn't be made.
    private func fileURL() -> URL? {
        switch storage {
        case .device:
            do {
                return try DeviceFolder.url().appending(path: Self.fileName)
            } catch {
                maySave = false
                problem = .couldNotRead
                return nil
            }
        case .file(let url):
            return url
        case .memory:
            return nil
        }
    }

    // ISO 8601 dates and sorted keys, so the owner can read the file.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
