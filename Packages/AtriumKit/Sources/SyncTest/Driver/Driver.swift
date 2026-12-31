import Foundation
import GRDB
import Persistence
import SQLiteData
import SwiftUI
import Sync

/// Lets `scripts/sync-app.py` use a copy of the test app as a person would, without the network: the script writes numbered
/// commands in a folder, and the copy writes what each came to beside them. Only `make test-sync-app` starts a copy with one.
@MainActor
final class Driver {
    let watch = ListWatch()
    private let folder: URL
    private let database: SharedDatabase
    private let sync: SyncModel
    private var isRunning = false
    /// How often another app has come in front of this one.
    private var timesBehind = 0

    init(folder: URL, database: SharedDatabase, sync: SyncModel) {
        self.folder = folder
        self.database = database
        self.sync = sync
    }

    /// Does the script's commands, one after the other, for as long as the app runs. Only the first call does anything.
    func start() async {
        guard !isRunning else { return }
        isRunning = true
        watchFront()
        var number = 1
        while !Task.isCancelled {
            if let text = await Self.read(folder.appending(path: "\(number).command.json")) {
                await Self.write(await answer(text), to: folder.appending(path: "\(number).answer.json"))
                number += 1
            } else {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func answer(_ text: Data) async -> Answer {
        do {
            return try await run(JSONDecoder().decode(Command.self, from: text))
        } catch {
            return Answer(error: "\(error)")
        }
    }

    private func run(_ command: Command) async throws -> Answer {
        let opened = try await database.open()
        let items = Items(opened)
        switch command {
        case .addList(let id, let title):
            try await items.add(NoteList(id: id, title: title))
        case .addNote(let id, let list, let title, let text):
            try await items.add(Note(id: id, listID: list, title: title, body: text))
        case .addNotes(let count):
            let notes = (1...count).map { number in
                Note(id: UUID(), title: "Note \(number)", body: String(repeating: "0123456789", count: 50))
            }
            try await opened.database.write { db in try Note.insert { notes }.execute(db) }
        case .type(let item, let column, let text):
            let editor = ItemEditor(item.synced, in: opened.database)
            await editor.look()
            editor.type(text, in: column, over: editor.draft?.texts[column]?.shown ?? "")
            await editor.look()
            guard !editor.isMissing, !editor.couldNotSave else {
                throw DriverError(message: "The editor couldn't save")
            }
        case .trash(let item): try await items.moveToTrash(item.synced)
        case .putBack(let item): try await items.putBack(item.synced)
        case .erase(let item): try await items.erase([item.synced])
        case .comeToFront: SyncTestCopy.comeToFront()
        case .look: return Answer(report: try await report(on: opened))
        case .calibrate(let milliseconds):
            let meter = MainThreadMeter()
            meter.start()
            try await Task.sleep(for: .milliseconds(100))
            Self.block(for: .milliseconds(milliseconds))
            try await Task.sleep(for: .milliseconds(100))
            return Answer(waits: meter.stop())
        case .measure(let rows, let seconds): return try await measure(until: rows, for: .seconds(seconds))
        }
        return Answer()
    }

    /// Keeps the main thread busy, to check that the meter notices.
    private static func block(for duration: Duration) {
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {}
    }

    // MARK: - What the copy holds

    private func report(on opened: SharedDatabase.Opened) async throws -> Report {
        let (status, kept, failed) = ("\(sync.status)", sync.keptTexts, sync.failedConnections)
        let (isInFront, timesBehind) = (isInFront, timesBehind)
        return try await opened.database.read { db in
            let visible = try Set(VisibleNote.select(\.id).fetchAll(db) + VisibleList.select(\.id).fetchAll(db))
            let lists = try NoteList.order(by: \.id).fetchAll(db).map { list in
                Report.Item(
                    table: NoteList.tableName, id: list.id, list: nil, title: list.title, text: "",
                    trashed: list.deletedAt, isVisible: visible.contains(list.id))
            }
            let notes = try Note.order(by: \.id).fetchAll(db).map { note in
                Report.Item(
                    table: Note.tableName, id: note.id, list: note.listID, title: note.title, text: note.body,
                    trashed: note.deletedAt, isVisible: visible.contains(note.id))
            }
            return Report(
                items: lists + notes, unsent: try opened.mirror.unsentCount(in: db),
                waiting: try Int.fetchOne(db, sql: #"SELECT count(*) FROM "unopenedRows""#) ?? 0, kept: kept?.sorted(),
                status: status, failedConnections: failed, isInFront: isInFront, timesBehind: timesBehind)
        }
    }

    // MARK: - The main thread

    /// Measures how long the main thread doesn't answer, until the list of notes has shown `rows` rows and stayed the same
    /// for two seconds. The driver does nothing else meanwhile.
    private func measure(until rows: Int, for limit: Duration) async throws -> Answer {
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        let wasShown = watch.isListShown && isInFront
        watch.startAgain()
        let timesBehind = timesBehind
        let meter = MainThreadMeter()
        meter.start()
        while watch.rows < rows || clock.now - watch.lastUpdate < .seconds(2) {
            guard clock.now < deadline else {
                _ = meter.stop()
                throw DriverError(message: "The list showed \(watch.rows) of \(rows) rows when time ran out")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return Answer(
            waits: meter.stop(),
            list: ListReport(
                wasOnScreen: wasShown && watch.isListShown && isInFront && timesBehind == self.timesBehind,
                counts: watch.counts, rowsDrawn: watch.rowsDrawn))
    }

    // MARK: - The front

    private func watchFront() {
        #if os(macOS)
        let leaves = NSApplication.didResignActiveNotification
        #else
        let leaves = UIApplication.willResignActiveNotification
        #endif
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: leaves).map({ _ in }) {
                self?.timesBehind += 1
            }
        }
    }

    private var isInFront: Bool {
        #if os(macOS)
        NSApplication.shared.isActive
            && NSApplication.shared.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    // MARK: - Files

    @concurrent private nonisolated static func read(_ file: URL) async -> Data? {
        try? Data(contentsOf: file)
    }

    /// The script never sees half an answer, because the file appears whole.
    @concurrent private nonisolated static func write(_ answer: Answer, to file: URL) async {
        try? JSONEncoder().encode(answer).write(to: file, options: .atomic)
    }
}

/// What the list of notes shows on the screen, for a measurement.
@MainActor
final class ListWatch {
    /// Whether the list is on the screen, and not another page.
    var isListShown = false
    /// How many notes it showed after each update, since `startAgain()`.
    private(set) var counts: [Int] = [0]
    private(set) var lastUpdate = ContinuousClock.now
    /// How many rows came into the window.
    private(set) var rowsDrawn = 0

    var rows: Int { counts.last ?? 0 }

    func showed(_ count: Int) {
        counts.append(count)
        lastUpdate = .now
    }

    func drew() { rowsDrawn += 1 }

    func startAgain() {
        counts = [rows]
        rowsDrawn = 0
        lastUpdate = .now
    }
}
