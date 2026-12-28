import Foundation
import Persistence
import Testing

@testable import SyncTest

@Suite("A text in an open editor")
struct EditedTextTests {
    @Test("A field that repeats what it was told to show doesn't bring back an old text")
    func repeating() {
        var text = EditedText("old")
        text.take("new", since: "old")
        text.type("old", over: "old")
        #expect(text.shown == "new")
        #expect(!text.isChanged)
    }

    @Test("Going back to what was there before leaves nothing to save")
    func undone() {
        var text = EditedText("start")
        text.type("start!", over: "start")
        #expect(text.isChanged)
        text.type("start", over: "start!")
        #expect(!text.isChanged)
    }

    @Test("What's typed while a save runs stays, and is saved next")
    func typedDuringSave() {
        var text = EditedText("")
        text.type("a", over: "")
        text.type("ab", over: "a")
        text.take("a", since: "a")
        #expect(text.shown == "ab")
        #expect(text.seen == "a")
    }

    @Test("What's typed while a newer text arrives was typed without having seen it")
    func typedDuringArrival() {
        var text = EditedText("start")
        text.type("start!", over: "start")
        text.take("from another device", since: "start")
        #expect(text.shown == "start!")
        #expect(text.seen == "start")
    }
}

@Suite("What an open editor saves")
struct DraftTests {
    @Test("Only the text that was changed here, so another device's change to the other text stays")
    func onlyWhatChanged() async throws {
        let notes = try await Notes()
        let note = try await notes.add(title: "Trip", body: "Pack")
        var draft = try #require(try await notes.open(note))
        try await notes.change(note) { $0.body = "Pack and go" }
        draft.type("Trip to the sea", in: .title, over: "Trip")

        #expect(draft.step(over: [.title: "Trip", .body: "Pack and go"]) == .write([.title]))
        draft = try await notes.look(draft)
        #expect(try await notes.all == [["Trip to the sea", "Pack and go"]])
        #expect(draft.texts[.body]?.shown == "Pack and go")
        #expect(!draft.isChanged)
        #expect(!draft.isCopy)
    }

    @Test("A newer text that nobody here has seen stays, and what was typed goes to a copy")
    func copy() async throws {
        let notes = try await Notes()
        let list = try await notes.addList("Plans")
        let note = try await notes.add(title: "Trip", body: "Pack", list: list.id)
        var draft = try #require(try await notes.open(note))
        try await notes.change(note) { $0.body = "From the iPhone" }
        draft.type("From the Mac", in: .body, over: "Pack")

        draft = try await notes.look(draft)
        #expect(try await notes.all == [["Trip", "From the Mac"], ["Trip", "From the iPhone"]])
        #expect(draft.isCopy)
        #expect(draft.item != note)
        #expect(draft.listID == list.id)
        // The editor goes on in the copy.
        draft.type("From the Mac, too", in: .body, over: "From the Mac")
        _ = try await notes.look(draft)
        #expect(try await notes.note(note)?.body == "From the iPhone")
        #expect(try await notes.note(draft.item)?.body == "From the Mac, too")
    }

    @Test("Once the newer text shows here, typing over it replaces it")
    func seen() async throws {
        let notes = try await Notes()
        let note = try await notes.add(body: "start")
        var draft = try #require(try await notes.open(note))
        try await notes.change(note) { $0.body = "From the iPhone" }
        draft = try await notes.look(draft)
        #expect(draft.texts[.body]?.shown == "From the iPhone")
        draft.type("From the iPhone, and the Mac", in: .body, over: "From the iPhone")
        draft = try await notes.look(draft)
        #expect(!draft.isCopy)
        #expect(try await notes.all == [["", "From the iPhone, and the Mac"]])
    }

    @Test("The same text typed on both devices is no conflict")
    func same() async throws {
        let notes = try await Notes()
        let note = try await notes.add(body: "start")
        var draft = try #require(try await notes.open(note))
        try await notes.change(note) { $0.body = "the same" }
        draft.type("the same", in: .body, over: "start")
        #expect(draft.step(over: [.title: "", .body: "the same"]) == .write([]))
        draft = try await notes.look(draft)
        #expect(!draft.isChanged && !draft.isCopy)
        #expect(try await notes.all == [["", "the same"]])
    }

    @Test("In the trash, it's still saved, and the editor says where it is")
    func trashed() async throws {
        let notes = try await Notes()
        let list = try await notes.addList()
        let note = try await notes.add(body: "start", list: list.id)
        var draft = try #require(try await notes.open(note))
        #expect(draft.place == .here)
        try await notes.items.moveToTrash(note)
        draft.type("start and more", in: .body, over: "start")
        draft = try await notes.look(draft)
        #expect(draft.place == .trash)
        #expect(try await notes.note(note)?.body == "start and more")

        try await notes.items.putBack(note)
        #expect(try await notes.look(draft).place == .here)
        // A note goes to the trash with its list.
        try await notes.items.moveToTrash(list)
        #expect(try await notes.look(draft).place == .trash)
    }

    @Test("An item that was erased while someone typed comes back whole, without its list if that's gone")
    func broughtBack() async throws {
        let notes = try await Notes()
        let list = try await notes.addList()
        let note = try await notes.add(title: "Trip", body: "Pack", list: list.id)
        var draft = try #require(try await notes.open(note))
        try await notes.erase(list)
        #expect(try await notes.note(note) == nil)
        draft.type("Pack and go", in: .body, over: "Pack")
        draft = try await notes.look(draft)
        #expect(draft.place == .here)
        #expect(draft.item == note)
        #expect(draft.listID == nil)
        #expect(try await notes.all == [["Trip", "Pack and go"]])
    }

    @Test("Nothing typed, nothing written: an erased item stays erased")
    func erased() async throws {
        let notes = try await Notes()
        let note = try await notes.add(title: "Trip")
        let draft = try #require(try await notes.open(note))
        try await notes.erase(note)
        // Without anything to save, the editor only reads.
        let after = try await notes.items.database.read { db in try draft.look(in: db) }
        #expect(after.place == .erased)
        #expect(try await notes.all.isEmpty)
    }

    @Test("A list has a title and no text")
    func list() async throws {
        let notes = try await Notes()
        let list = try await notes.addList("Plans")
        var draft = try #require(try await notes.open(list))
        #expect(draft.texts.keys.map(\.self) == [.title])
        draft.type("Old plans", in: .title, over: "Plans")
        draft = try await notes.look(draft)
        #expect(try await notes.open(list)?.texts[.title]?.shown == "Old plans")
    }
}

@MainActor
@Suite("An open editor")
struct ItemEditorTests {
    @Test("Saves as the owner types, and shows what another device changes")
    func follows() async throws {
        let notes = try await Notes()
        let note = try await notes.add(title: "Trip")
        let editor = ItemEditor(note, in: notes.items.database)
        let following = Task { await editor.follow() }
        defer { following.cancel() }
        try await until("it reads the note") { editor.draft?.texts[.title]?.shown == "Trip" }

        for text in ["P", "Pa", "Pack"] { editor.type(text, in: .body, over: String(text.dropLast())) }
        try await until("it saves") { try await notes.note(note)?.body == "Pack" }

        try await notes.change(note) { $0.title = "From the iPhone" }
        try await until("it shows the new title") { editor.draft?.texts[.title]?.shown == "From the iPhone" }
        #expect(editor.draft?.texts[.body]?.shown == "Pack")

        try await notes.erase(note)
        try await until("it says that the note is erased") { editor.draft?.place == .erased }
    }

    @Test("Follows the copy once what was typed is there")
    func followsCopy() async throws {
        let notes = try await Notes()
        let note = try await notes.add(body: "start")
        let editor = ItemEditor(note, in: notes.items.database)
        await editor.look()
        try await notes.change(note) { $0.body = "From the iPhone" }
        editor.type("From the Mac", in: .body, over: "start")
        await editor.look()
        #expect(editor.item != note)
        #expect(try await notes.all.count == 2)
    }

    @Test("Says so if the note was gone before it opened")
    func missing() async throws {
        let notes = try await Notes()
        let editor = ItemEditor(.note(UUID()), in: notes.items.database)
        await editor.look()
        #expect(editor.isMissing)
        editor.type("a", in: .title, over: "")
        await editor.look()
        #expect(try await notes.all.isEmpty)
    }

    private func until(_ what: String, _ isTrue: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while try await !isTrue() {
            try #require(ContinuousClock.now < deadline, "It never happened: \(what)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
