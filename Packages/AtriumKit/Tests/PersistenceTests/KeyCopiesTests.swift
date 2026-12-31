import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

// MARK: - The rule

@Suite("What becomes of each locked copy")
struct KeyCopiesTests {
    /// The keys on this device.
    static let keys = (1...2).compactMap { try? ContentKey(rawRepresentation: Data(repeating: $0, count: 32)) }
    static let keyring = Keyring(current: keys[0], previous: [keys[1]])
    /// A key that isn't.
    static let elsewhere = ContentKey.generate()

    /// A copy that lists these keys, of which the third is `elsewhere`. No code opens it, because deciding needs none.
    static func copy(_ keys: Int..., box: UInt8 = 0, madeAt milliseconds: Int = 5, replacing: [KeyBackup] = [])
        -> KeyBackup
    {
        let ids = keys.map { (Self.keys + [elsewhere])[$0].id.rawValue }.joined(separator: "+")
        let box = Data(repeating: box, count: 12 + 32 * keys.count + 16).base64EncodedString()
        return KeyBackup(
            text: "hqr1.\(ids).\(box)", milliseconds: milliseconds, replaces: Set(replacing.map(\.id)))
    }

    static let newer = KeyBackup(text: "hqr2.0000000a.AAAA", milliseconds: 5)
    static let damaged = KeyBackup(text: "hqr1.0000000a.AAAA", milliseconds: 5)
    static let mine = copy(0)
    /// Made to replace `mine`.
    static let next = copy(0, box: 1, madeAt: 6, replacing: [mine])
    /// Made without knowing of `mine`.
    static let other = copy(0, box: 2, madeAt: 7)
    /// Made to replace `next`, on a device that only heard its name.
    static let last = copy(0, box: 3, madeAt: 8, replacing: [next])
    /// Made to replace `last`, on a device that only heard its name.
    static let furthest = copy(0, box: 4, madeAt: 9, replacing: [last])
    /// The same as `last`, once its device knows what `next` had replaced.
    static let lastOfAll = copy(0, box: 3, madeAt: 8, replacing: [mine, next])

    struct Case: CustomTestStringConvertible {
        let testDescription: String
        let ours: [KeyBackup]
        let signed: [KeyBackup]
        let unsigned: [KeyBackup]
        let unknown: [KeyBackup]
        let partly: [KeyBackup]
        let keeps: [KeyBackup]
        let puts: [KeyBackup]
        let removes: [KeyBackup]

        /// - Parameters:
        ///   - unknown: What a key that isn't here signed.
        ///   - partly: What only this device's second key signed.
        ///   - keeps: What this device has in the end, if it isn't what it had.
        init(
            _ what: String, ours: [KeyBackup] = [], signed: [KeyBackup] = [], unsigned: [KeyBackup] = [],
            unknown: [KeyBackup] = [], partly: [KeyBackup] = [], keeps: [KeyBackup]? = nil, puts: [KeyBackup] = [],
            removes: [KeyBackup] = []
        ) {
            testDescription = what
            (self.ours, self.signed, self.unsigned, self.unknown) = (ours, signed, unsigned, unknown)
            (self.partly, self.keeps, self.puts, self.removes) = (partly, keeps ?? ours, puts, removes)
        }
    }

    static let cases = [
        Case("there are none"),
        Case("only ours", ours: [mine], puts: [mine]),
        Case("only ours, from a newer Atrium", ours: [newer], puts: [newer]),
        Case("only ours, and it's damaged, so the service wouldn't take it", ours: [damaged]),
        Case("only theirs", signed: [mine], keeps: [mine]),
        Case("ours is there", ours: [mine], signed: [mine]),

        Case("theirs replaced ours", ours: [mine], signed: [next], keeps: [next]),
        Case(
            "theirs replaced ours, which is still there", ours: [mine], signed: [mine, next], keeps: [next],
            removes: [mine]),
        Case("ours replaced theirs", ours: [next], signed: [mine], puts: [next], removes: [mine]),
        Case(
            "a clock that was behind changes nothing", ours: [copy(0, box: 1, madeAt: 1, replacing: [mine])],
            signed: [mine],
            puts: [copy(0, box: 1, madeAt: 1, replacing: [mine])], removes: [mine]),
        Case(
            "theirs replaced ours, with the keys in another order", ours: [copy(0, 1)],
            signed: [copy(1, 0, replacing: [copy(0, 1)])], keeps: [copy(1, 0, replacing: [copy(0, 1)])]),
        Case(
            "of several, only those that no other replaced are left", signed: [mine, next, other],
            keeps: [next, other],
            removes: [mine]),

        Case("neither knew of the other", ours: [mine], signed: [other], keeps: [mine, other], puts: [mine]),
        Case(
            "neither knew of the other, and theirs has more", ours: [mine], signed: [copy(0, 1)],
            keeps: [mine, copy(0, 1)],
            puts: [mine]),
        Case(
            "theirs replaced ours, but lacks one of its keys", ours: [copy(0, 1)],
            signed: [copy(0, replacing: [copy(0, 1)])],
            keeps: [copy(0, 1), copy(0, replacing: [copy(0, 1)])], puts: [copy(0, 1)]),
        Case(
            "ours replaced theirs, but lacks one of its keys", ours: [copy(0, replacing: [copy(0, 1)])],
            signed: [copy(0, 1)],
            keeps: [copy(0, 1), copy(0, replacing: [copy(0, 1)])], puts: [copy(0, replacing: [copy(0, 1)])]),

        Case(
            "one that replaced another also replaces all that this one had", ours: [last], signed: [next],
            keeps: [lastOfAll], puts: [lastOfAll], removes: [next]),
        Case(
            "it takes that along though the first is still there too", ours: [last], signed: [mine, next],
            keeps: [lastOfAll], puts: [lastOfAll], removes: [mine, next]),
        Case(
            "it takes along what they had replaced too, however long the chain", ours: [furthest],
            signed: [last, next], keeps: [copy(0, box: 4, madeAt: 9, replacing: [mine, next, last])],
            puts: [copy(0, box: 4, madeAt: 9, replacing: [mine, next, last])], removes: [last, next]),
        Case(
            "a list isn't taken from one that stays, because it holds a key that the other lacks",
            ours: [copy(0, replacing: [copy(0, 1, replacing: [other])])], signed: [copy(0, 1, replacing: [other])],
            keeps: [copy(0, replacing: [copy(0, 1)]), copy(0, 1, replacing: [other])],
            puts: [copy(0, replacing: [copy(0, 1)])]),

        Case("theirs isn't signed", ours: [mine], unsigned: [other], puts: [mine], removes: [other]),
        Case("theirs isn't signed, and we have none", unsigned: [mine], removes: [mine]),
        Case(
            "theirs isn't signed, and says that it replaced ours", ours: [mine], unsigned: [next], puts: [mine],
            removes: [next]),
        Case(
            "theirs is ours, with another date", ours: [mine], unsigned: [copy(0, madeAt: 9)], puts: [mine],
            removes: [copy(0, madeAt: 9)]),
        Case("one is signed and another isn't", ours: [mine], signed: [mine], unsigned: [other], removes: [other]),

        Case("theirs can't be checked yet", ours: [mine], unknown: [other], puts: [mine]),
        Case("theirs can't be checked yet, and we have none", unknown: [mine]),
        Case(
            "theirs can't be checked yet, and says that it replaced ours", ours: [mine], unknown: [next], puts: [mine]),
        Case("theirs is ours, with a signature that can't be checked yet", ours: [mine], unknown: [mine], puts: [mine]),
        Case(
            "ours replaced one that nobody can check, because its key isn't inside", ours: [next], unknown: [mine],
            puts: [next], removes: [mine]),
        Case(
            "ours replaced one that a device with its key can check, and that one still has to learn its list",
            ours: [copy(0, 2, box: 1, replacing: [copy(0, 2)])], unknown: [copy(0, 2)],
            puts: [copy(0, 2, box: 1, replacing: [copy(0, 2)])]),
        Case(
            "ours replaced one that can't be checked yet, but lacks one of its keys",
            ours: [copy(0, replacing: [copy(0, 1)])], unknown: [copy(0, 1)], puts: [copy(0, replacing: [copy(0, 1)])]),

        Case(
            "ours replaced one from a newer Atrium, whose keys nobody can tell", ours: [copy(0, replacing: [newer])],
            signed: [newer], keeps: [newer, copy(0, replacing: [newer])], puts: [copy(0, replacing: [newer])]),
        Case(
            "one from a newer Atrium replaced ours, and nobody can tell whether it has our key", ours: [mine],
            signed: [KeyBackup(text: newer.text, milliseconds: 5, replaces: [mine.id])],
            keeps: [mine, KeyBackup(text: newer.text, milliseconds: 5, replaces: [mine.id])], puts: [mine]),

        Case(
            "theirs says more about the same copy", ours: [KeyBackup(text: next.text, milliseconds: 1)], signed: [next],
            keeps: [next]),
        Case(
            "ours says more about the same copy", ours: [next], signed: [copy(0, box: 1, madeAt: 6)], puts: [next],
            removes: [copy(0, box: 1, madeAt: 6)]),
        Case(
            "each of our keys signed something else about the same copy", signed: [copy(0, 1, madeAt: 1)],
            partly: [copy(0, 1, replacing: [other])], keeps: [copy(0, 1, replacing: [other])],
            puts: [copy(0, 1, replacing: [other])], removes: [copy(0, 1, madeAt: 1)]),
        Case(
            "a key that isn't here signed something else about ours, which is another device's to settle",
            ours: [mine], signed: [mine], unknown: [copy(0, madeAt: 9)]),

        Case(
            "one of our keys hasn't signed theirs, so a device that has only that one couldn't check it",
            partly: [copy(0, 1)], keeps: [copy(0, 1)], puts: [copy(0, 1)]),
    ]

    @Test("The rule, case by case", arguments: cases)
    func rule(_ expected: Case) throws {
        /// The copy once for each key, unless it says that the key isn't inside.
        func there(_ copies: [KeyBackup], signedBy keys: [ContentKey] = Self.keys) throws -> [SignedKeyCopy] {
            try copies.flatMap { copy in
                let inside = try? copy.lockedKeys.get().keyIDs
                return try keys.filter { inside?.contains($0.id) ?? true }.map {
                    try SignedKeyCopy(copy, signedWith: $0)
                }
            }
        }
        func isSame(_ some: [SignedKeyCopy], _ others: [SignedKeyCopy]) -> Bool {
            some.count == others.count && some.allSatisfy(others.contains)
        }
        let forged = expected.unsigned.map { copy in
            SignedKeyCopy(
                text: copy.text, madeAt: copy.milliseconds, replaces: copy.replacesText,
                signature: "as1.\(Self.keys[0].id).\(Data(count: 32).base64EncodedString())")
        }
        let unknown = try expected.unknown.map { try SignedKeyCopy($0, signedWith: Self.elsewhere) }
        let theirs = try there(expected.signed) + forged + unknown + there(expected.partly, signedBy: [Self.keys[1]])
        let settlement = try KeyCopies(expected.ours).settled(with: theirs, keyring: Self.keyring)
        #expect(settlement.ours == KeyCopies(expected.keeps))
        #expect(isSame(settlement.put, try there(expected.puts).filter { !theirs.contains($0) }))
        #expect(isSame(settlement.remove, theirs.filter { expected.removes.contains($0.unproven) }))
        #expect(settlement.refused == forged)
        #expect(settlement.unchecked == unknown)

        // Then the service has what it should, and there's nothing left to do.
        let left = theirs.filter { !settlement.remove.contains($0) }
        let next = try settlement.ours.settled(with: left + settlement.put, keyring: Self.keyring)
        #expect(next.ours == settlement.ours && next.put.isEmpty && next.remove.isEmpty)
    }

    @Test("What a new code replaces: every copy that its device knew, and all that those had replaced")
    func replacesAll() throws {
        let lockedKeys = try LockedKeys.lock([.generate()], with: .generate())
        let made = KeyBackup(lockedKeys, madeAt: Date(), replacing: [Self.next, Self.other])
        #expect(made.replaces == [Self.mine.id, Self.next.id, Self.other.id])

        // The service takes a hundred. Those that are still around come first.
        let before = Set((0..<150).map { String(format: "%032x", $0) })
        let long = KeyBackup(text: "long", milliseconds: 5, replaces: before)
        let last = KeyBackup(lockedKeys, madeAt: Date(), replacing: [long, Self.mine])
        #expect(last.replaces.count == 100)
        #expect(last.replaces.isSuperset(of: [long.id, Self.mine.id]))
    }

    @Test("A list never grows past the hundred that the service takes, and what it had already comes first")
    func longLists() throws {
        func names(_ range: Range<Int>) -> Set<String> { Set(range.map { String(format: "%032x", $0) }) }
        let old = Self.copy(0, box: 9)
        let first = KeyBackup(text: old.text, milliseconds: 5, replaces: names(0..<100))
        let second = KeyBackup(
            text: Self.next.text, milliseconds: 6, replaces: names(200..<250).union([old.id]))
        let kept = try #require(KeyCopies([first, second]).all.first)
        #expect(kept.text == second.text && kept.replaces == second.replaces.union(names(0..<49)))
        #expect(KeyCopies([first, kept]).all == [kept])

        // Two devices that each know a hundred end up with the same ones.
        let halves = [names(0..<100), names(50..<150)].map { KeyBackup(text: old.text, milliseconds: 5, replaces: $0) }
        let merged = KeyCopies(halves)
        #expect(merged == KeyCopies(halves.reversed()) && merged.all.map(\.replaces.count) == [100])
        for half in halves { #expect(KeyCopies(merged.all + [half]) == merged) }
    }

    /// What a device with these keys puts there, once it has made or opened the copy.
    private func put(_ copy: KeyBackup, with keys: ContentKey...) throws -> [SignedKeyCopy] {
        let keyring = Keyring(current: keys[0], previous: Array(keys.dropFirst()))
        return try KeyCopies([copy]).settled(with: [], keyring: keyring).put
    }

    @Test("Each key inside a copy that a device has signs it by itself, so whoever has one of them can check it")
    func everyKey() throws {
        let (keys, other) = ([ContentKey.generate(), .generate()], ContentKey.generate())
        let copy = KeyBackup(try LockedKeys.lock(keys, with: .generate()), madeAt: Date(), replacing: [])
        let there = try put(copy, with: other, keys[0], keys[1])
        #expect(there.count == 2)
        for (key, signed) in zip(keys, there) {
            #expect(signed.unproven == copy)
            #expect(try signed.check(with: Keyring(current: key)) == .signedByOwner)
            #expect(try signed.check(with: Keyring(current: other)) == .cannotTellYet)
        }
        // Whoever has none of its keys leaves it to others. One from a newer Atrium may hold any key.
        #expect(try put(copy, with: other).isEmpty)
        #expect(try put(Self.newer, with: other, keys[0]).count == 2)
    }

    @Test("Devices with different keys never undo each other's work, whatever each knows of the same copy")
    func differentKeys() throws {
        let locked = try LockedKeys.lock(Self.keys, with: .generate())
        let known = [Self.mine, Self.other].map { KeyBackup(locked, madeAt: Date(), replacing: [$0]) }
        var devices = zip(Self.keys, known).map { (Keyring(current: $0), KeyCopies([$1])) }
        var there: [SignedKeyCopy] = []
        /// Every device looks once. Gives how many had something to change.
        func look() throws -> Int {
            try devices.indices.count { index in
                let settlement = try devices[index].1.settled(with: there, keyring: devices[index].0)
                devices[index].1 = settlement.ours
                there = there.filter { !settlement.remove.contains($0) } + settlement.put
                return !settlement.put.isEmpty || !settlement.remove.isEmpty
            }
        }
        #expect(try look() == 2)
        #expect(try look() == 0)
        #expect(there.count == 2)
        // A device with both keys tells each of them what the other one knew.
        devices.append((Self.keyring, KeyCopies([])))
        #expect(try look() == 1)
        #expect(try look() == 0)
        #expect(there.count == 2 && there[0].replaces == there[1].replaces)
        #expect(devices.allSatisfy { $0.1.all.map(\.replaces) == [known[0].replaces.union(known[1].replaces)] })
    }
}

// MARK: - The signature

@Suite("The signature of a locked copy")
struct KeyCopySignatureTests {
    struct Answer {
        let text: String
        let madeAt: Int
        let replaces: String
        /// One from each key inside.
        let signatures: [String]
    }

    static let oneKey = "hqr1.9170e41f.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+n17b/vMMHYKlnhlTCtO53H"
    static let twoKeys =
        "hqr1.9170e41f+ad2b5c52.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+kLPBdwEBfxP3pW+nu+vpBb3y/Q3Ggqpy"
        + "vcJuFp1q1O2IOek+yVgaEQuyqBZu3LIsE="

    /// From `scripts/sealing-reference.py`, written from docs/privacy/encryption-format.md. The keys are 0x00 to 0x1f and
    /// 0x20 to 0x3f.
    static let knownAnswers = [
        Answer(
            text: oneKey, madeAt: 1_798_156_800_123, replaces: "",
            signatures: ["as1.9170e41f.pNOxlgxWogaUS972snzwfwSf+ppf7jtrG7SFr5GYlO0="]),
        Answer(
            text: twoKeys, madeAt: 5, replaces: "fa2b48590f88839d8f9f6d52b5ac02d6",
            signatures: [
                "as1.9170e41f.7unDoLwB+q4/85AdRwTgCTMVNB0GCF7qlUkOY6Z+51s=",
                "as1.ad2b5c52.qOt/5vFve+4S/2SaBMAFlLfYLY7fcJ2zmqxt/KCX+HY=",
            ]),
        Answer(
            text: twoKeys, madeAt: 5, replaces: "db3e0a7b40c36c3f69fce27d27dae587 fa2b48590f88839d8f9f6d52b5ac02d6",
            signatures: [
                "as1.9170e41f.kp2MIiSVePOeeKewOkXe2usdbAjTfNbkhMZgGW8auB0=",
                "as1.ad2b5c52.HdzAOE63ldXla9R4kXnoHfnk+RP10GdPYC+ux9wNZCI=",
            ]),
    ]

    @Test("What other copies call one matches an independent implementation")
    func id() {
        #expect(KeyBackup(text: Self.oneKey, milliseconds: 5).id == "fa2b48590f88839d8f9f6d52b5ac02d6")
        #expect(KeyBackup(text: "hqr2.anything", milliseconds: 0).id == "db3e0a7b40c36c3f69fce27d27dae587")
    }

    @Test(
        "It matches an independent implementation, for a copy as it was made and as it comes back",
        arguments: knownAnswers)
    func knownAnswer(_ answer: Answer) throws {
        let replaces = try #require(KeyBackup.replaces(from: answer.replaces))
        let made = KeyBackup(
            text: answer.text, madeAt: Date(timeIntervalSince1970: Double(answer.madeAt) / 1000), replaces: replaces)
        for (bytes, signature) in zip([Data(0..<32), Data(32..<64)], answer.signatures) {
            let key = try ContentKey(rawRepresentation: bytes)
            let there = SignedKeyCopy(
                text: answer.text, madeAt: answer.madeAt, replaces: answer.replaces, signature: signature)
            #expect(try SignedKeyCopy(made, signedWith: key) == there)
            #expect(try there.check(with: Keyring(current: key)) == .signedByOwner)
            #expect(there.unproven == made)

            // Another date, text or list isn't what was signed.
            for (text, madeAt, replaces) in [
                (answer.text, answer.madeAt + 1, answer.replaces), (answer.text + "=", answer.madeAt, answer.replaces),
                (answer.text, answer.madeAt, "0123456789abcdef0123456789abcdef"), (answer.text, answer.madeAt, "junk"),
            ] {
                let changed = SignedKeyCopy(text: text, madeAt: madeAt, replaces: replaces, signature: signature)
                let isSame = replaces == "junk" && answer.replaces.isEmpty
                #expect(
                    try changed.check(with: Keyring(current: key)) == (isSame ? .signedByOwner : .notSignedByOwner))
            }
        }
    }
}

// MARK: - Carrying it out

@Suite("Settling this device's locked copies with the service's")
struct SettlingTests {
    static let monday = KeyManagerTests.monday
    let key = ContentKey.generate()
    let setup: KeyManagerTests.Setup

    init() async throws {
        setup = try KeyManagerTests.Setup([StoredKey(key: key, madeAt: Self.monday)])
        try await setup.manager.refresh()
    }

    /// A copy of these keys as the service would hold it, signed with the first unless `signer` is someone else.
    func copy(
        of keys: [ContentKey], with code: RecoveryCode = .generate(), at date: Date = monday,
        replacing: [SignedKeyCopy] = [], signedBy signer: ContentKey? = nil
    ) throws -> SignedKeyCopy {
        let copy = KeyBackup(
            try LockedKeys.lock(keys, with: code), madeAt: date, replacing: replacing.map(\.unproven))
        return try SignedKeyCopy(copy, signedWith: signer ?? #require(keys.first))
    }

    /// What the owner hasn't acknowledged yet.
    func refused() throws -> RefusedChanges? {
        try setup.fixture.database.read(RefusedChanges.read)
    }

    @Test("A copy that one of the owner's keys signed is saved, and the code that Atrium asked for is there")
    func saves() async throws {
        #expect(try await setup.manager.refresh().backup == .none)
        let there = try copy(of: [key])
        #expect(try await setup.manager.settle(with: [there]) == nil)
        #expect(try setup.saved() == [there.unproven])
        #expect(try await setup.manager.refresh().backup == .complete(madeAt: Self.monday))
        #expect(try refused() == nil)
    }

    @Test(
        "A copy that nobody signed is counted once, never saved, and removed, and this device's goes there if it has one"
    )
    func refuses() async throws {
        let forged = try copy(of: [.generate()], signedBy: .generate())
        let fake = SignedKeyCopy(
            text: forged.text, madeAt: forged.madeAt,
            signature: "as1.\(key.id).\(Data(count: 32).base64EncodedString())")
        for _ in 1...3 {
            #expect(try await setup.manager.settle(with: [fake]) == KeyCopyChange(put: [], remove: [fake]))
        }
        #expect(try setup.saved() == [])
        #expect(try refused() == RefusedChanges(count: 1, last: Self.monday))

        try await setup.manager.saveRecoveryCode(.generate())
        let saved = try setup.saved()
        // The new code doesn't replace what the owner never made.
        #expect(saved.map(\.replaces) == [[]])
        let change = try #require(try await setup.manager.settle(with: [fake]))
        #expect(change.put.map(\.unproven) == saved)
        #expect(change.remove == [fake])
        #expect(try change.put.map { try $0.check(with: Keyring(current: key)) } == [.signedByOwner])
        #expect(try setup.saved() == saved)
        #expect(try refused()?.count == 1)
    }

    @Test("The owner hears of a refused copy at once", .timeLimit(.minutes(1)))
    func hearsOfRefused() async throws {
        var changes = MirrorFixture.mirror.localChanges(in: setup.fixture.database).makeAsyncIterator()
        #expect(try await changes.next()?.unsentCount == 0)
        // It hears of an edit, so whoever watches is there by now.
        try setup.fixture.edit(#"INSERT INTO "lists" ("title") VALUES ('Groceries')"#)
        #expect(try await changes.next()?.unsentCount == 1)
        let fake = SignedKeyCopy(text: "my key", madeAt: 5, signature: "mine")
        _ = try await setup.manager.settle(with: [fake])
        #expect(try await changes.next()?.refused?.count == 1)
    }

    @Test("A copy signed with a key that isn't here waits, and counts once the key comes")
    func waits() async throws {
        let second = ContentKey.generate()
        let there = try copy(of: [second])
        #expect(try await setup.manager.settle(with: [there]) == nil)
        #expect(try setup.saved() == [])
        setup.store.arrive(second, madeAt: Self.monday - 5)
        try await setup.manager.refresh()
        #expect(try await setup.manager.settle(with: [there]) == nil)
        #expect(try setup.saved() == [there.unproven])
        #expect(try refused() == nil)
    }

    @Test("Without a key it does nothing: it saves nothing, refuses nothing and has nothing to put")
    func withoutKey() async throws {
        let setup = try KeyManagerTests.Setup()
        try await setup.manager.refresh()
        #expect(try await setup.manager.settle(with: [copy(of: [key])]) == nil)
        #expect(try setup.saved() == [])
        try setup.save(copy(of: [key]).unproven)
        #expect(try await setup.manager.settle(with: []) == nil)
        #expect(try await setup.fixture.database.read(RefusedChanges.read) == nil)
    }

    @Test("Two codes made without knowing of each other both work, and Atrium asks for nothing")
    func bothWork() async throws {
        let codes = [RecoveryCode.generate(), .generate()]
        try await setup.manager.saveRecoveryCode(codes[0])
        let ours = try setup.saved()
        let there = try copy(of: [key], with: codes[1], at: Self.monday + 300)
        let change = try #require(try await setup.manager.settle(with: [there]))
        #expect(change.put.map(\.unproven) == ours && change.remove == [])
        #expect(try setup.saved() == [there.unproven] + ours)
        #expect(try await setup.manager.refresh().backup == .complete(madeAt: Self.monday + 300))
        for code in codes {
            try await setup.manager.check(code)
            let device = try newDevice()
            try await device.manager.recover(with: code, orFrom: [there] + change.put)
            #expect(try device.saved() == setup.saved())
        }

        // The next one replaces both, though its clock is behind theirs.
        try await setup.manager.saveRecoveryCode(.generate())
        let last = try #require(try await setup.manager.settle(with: [there] + change.put))
        #expect(last.put.count == 1 && last.remove == [there] + change.put)
        #expect(try setup.saved().count == 1)
        for code in codes {
            await #expect(throws: KeyManagerError.lockedKeys(.wrongCode)) { try await setup.manager.check(code) }
        }
    }

    @Test("If a later copy lacks a key of this device's, both stay until a new code covers everything")
    func lacksOne() async throws {
        let second = ContentKey.generate()
        setup.store.arrive(second, madeAt: Self.monday + 5)
        try await setup.manager.saveRecoveryCode(.generate())
        let change = try #require(try await setup.manager.settle(with: []))
        // Another device didn't have the second key yet.
        let there = try copy(of: [key], at: Self.monday + 300, replacing: change.put)
        #expect(try await setup.manager.settle(with: [there] + change.put) == nil)
        #expect(try setup.saved().count == 2)
        #expect(try await setup.manager.refresh().backup == .incomplete(madeAt: Self.monday + 300))

        let code = RecoveryCode.generate()
        #expect(try await setup.manager.saveRecoveryCode(code).backup == .complete(madeAt: Self.monday))
        let last = try #require(try await setup.manager.settle(with: [there] + change.put))
        for put in last.put { #expect(try put.unproven.lockedKeys.get().unlock(with: code) == [key, second]) }
        #expect(last.put.count == 2 && last.remove == [there] + change.put)
        #expect(try await setup.manager.settle(with: last.put) == nil)
    }

    @Test("A new code replaces those that its device could check, though it couldn't ask again, and nothing else")
    func knew() async throws {
        let first = try copy(of: [key])
        let stranger = ContentKey.generate()
        let unknown = try copy(of: [stranger], replacing: [first])
        #expect(try await setup.manager.settle(with: [first, unknown]) == nil)
        for _ in 1...2 { try await setup.manager.saveRecoveryCode(.generate()) }
        // After a restart too.
        let manager = KeyManager(
            store: setup.store, database: setup.fixture.database, keys: setup.fixture.keys,
            mirror: MirrorFixture.mirror)
        try await manager.refresh()
        let change = try #require(try await manager.settle(with: [first, unknown]))
        #expect(change.put.map(\.unproven) == (try setup.saved()))
        #expect(change.remove == [first])
        #expect(try setup.saved().allSatisfy { !$0.replaces.contains(unknown.unproven.id) })
    }

    @Test("If a copy's key came since the last look, a new code replaces that copy, with all that it had replaced")
    func keyCameSince() async throws {
        let second = ContentKey.generate()
        let older = try copy(of: [second])
        let there = try copy(of: [second], at: Self.monday + 5, replacing: [older])
        let forged = SignedKeyCopy(
            text: try copy(of: [second]).text, madeAt: 5, signature: try copy(of: [second]).signature)
        #expect(try await setup.manager.settle(with: [there, forged]) == nil)

        setup.store.arrive(second, madeAt: Self.monday + 5)
        try await setup.manager.saveRecoveryCode(.generate())
        #expect(try setup.saved().map(\.replaces) == [[there, older].map(\.unproven.id)].map(Set.init))
        let change = try #require(try await setup.manager.settle(with: [there, forged]))
        #expect(change.put.count == 2 && change.remove == [forged, there])

        // A device that was offline all along still has the older one, and it goes.
        #expect(try await setup.manager.settle(with: [older] + change.put)?.remove == [older])
    }

    // MARK: - With the code

    /// A device without a key, and perhaps with a locked copy.
    func newDevice(with copies: SignedKeyCopy...) throws -> KeyManagerTests.Setup {
        let device = try KeyManagerTests.Setup()
        try device.save(copies.map(\.unproven))
        return device
    }

    @Test("The code opens the service's copy, which is saved only then")
    func recovers() async throws {
        let code = RecoveryCode.generate()
        let there = try copy(of: [key], with: code)
        let device = try newDevice()
        await #expect(throws: KeyManagerError.lockedKeys(.wrongCode)) {
            try await device.manager.recover(with: .generate(), orFrom: [there])
        }
        #expect(try device.saved() == [])
        #expect(try device.store.keys().isEmpty)

        let state = try await device.manager.recover(with: code, orFrom: [there])
        #expect(state == KeyState(keys: .present([key.id]), backup: .complete(madeAt: Self.monday)))
        #expect(try device.saved() == [there.unproven])
    }

    @Test("An older code that the service still holds works, and gives way to the one that replaced it")
    func eitherCode() async throws {
        let (codes, second) = ([RecoveryCode.generate(), .generate()], ContentKey.generate())
        let old = try copy(of: [key], with: codes[0])
        let new = try copy(of: [key, second], with: codes[1], at: Self.monday + 5, replacing: [old])
        for (here, there) in [(old, new), (new, old)] {
            for (code, keys) in [(codes[0], [key.id]), (codes[1], [key.id, second.id])] {
                let device = try newDevice(with: here)
                #expect(try await device.manager.recover(with: code, orFrom: [there]).keys == .present(keys))
                #expect(try device.saved() == [new.unproven])
            }
        }
        // One code opens both, and only the later copy has every key.
        let both = try copy(of: [key, second], with: codes[0], at: Self.monday + 5)
        let device = try newDevice(with: old)
        #expect(
            try await device.manager.recover(with: codes[0], orFrom: [both]).keys == .present([key.id, second.id]))
    }

    @Test(
        "A date that nobody signed doesn't make a recovered key the one that seals, and one that the owner's key signed does"
    )
    func unsignedDate() async throws {
        let (code, other) = (RecoveryCode.generate(), ContentKey.generate())
        let real = try copy(of: [other], with: code, at: Self.monday - 100)
        let spoiled = SignedKeyCopy(text: real.text, madeAt: 0, signature: "as2.x")
        for (there, sealing) in [(spoiled, key), (real, other)] {
            let device = try KeyManagerTests.Setup([StoredKey(key: key, madeAt: Self.monday - 50)])
            try await device.manager.refresh()
            try await device.manager.recover(with: code, orFrom: [there])
            #expect(device.fixture.keys.keyring?.current == sealing)
            #expect(try device.store.keys().count == 2)
        }
    }

    enum Beside: CaseIterable {
        case earlier, later, signature, list
    }

    @Test(
        "A copy that the code opened is kept, though someone changed what stands beside it", arguments: Beside.allCases)
    func changedBeside(_ change: Beside) async throws {
        let code = RecoveryCode.generate()
        let real = try copy(of: [key], with: code)
        let hidden = try copy(of: [key])
        let changed = SignedKeyCopy(
            text: real.text, madeAt: real.madeAt + (change == .earlier ? -9_999_000 : change == .later ? 9_999_000 : 0),
            replaces: change == .list ? hidden.unproven.id : "",
            signature: change == .signature ? "as2.x" : real.signature)
        let device = try newDevice()
        let state = try await device.manager.recover(with: code, orFrom: [changed, hidden])
        // The later of the two dates, and none from later than now.
        #expect(state == KeyState(keys: .present([key.id]), backup: .complete(madeAt: Self.monday)))
        // Nobody signed that list, so it takes nothing away.
        #expect(try Set(device.saved().map(\.text)) == [real.text, hidden.text])
        try await device.manager.check(code)

        // It goes back signed, and that's all.
        let sent = try #require(try await device.manager.settle(with: [changed, hidden]))
        let isForNewerAtrium = change == .signature
        #expect(sent.put.map(\.text) == [real.text] && sent.remove == (isForNewerAtrium ? [] : [changed]))
        #expect(
            try await device.manager.settle(with: [hidden] + sent.put + (isForNewerAtrium ? [changed] : [])) == nil)
    }

    @Test("If the keychain fails after the first of two keys, Atrium knows that one is missing, and the code brings it")
    func halfway() async throws {
        let (code, second) = (RecoveryCode.generate(), ContentKey.generate())
        let there = try copy(of: [key, second], with: code)
        let device = try newDevice()
        device.store.failWhenAdding(with: .failed(-1), after: 1)
        await #expect(throws: KeyManagerError.keyStore(.failed(-1))) {
            try await device.manager.recover(with: code, orFrom: [there])
        }
        device.store.failWhenAdding(with: nil)
        let halfway = KeyState(keys: .present([key.id]), backup: .missingKey(madeAt: Self.monday))
        #expect(try await device.manager.refresh() == halfway)

        // A new code can't cover the missing key, so the old one stays with it, here and on the service.
        let newCode = RecoveryCode.generate()
        #expect(try await device.manager.saveRecoveryCode(newCode) == halfway)
        #expect(try await device.manager.settle(with: [there])?.remove == [])
        #expect(try await device.manager.recover(with: newCode) == halfway)
        #expect(
            try await device.manager.recover(with: code)
                == KeyState(keys: .present([key.id, second.id]), backup: .incomplete(madeAt: Self.monday)))
        #expect(try await device.manager.saveRecoveryCode(.generate()).backup == .complete(madeAt: Self.monday))
        #expect(try await device.manager.settle(with: [there])?.remove == [there])
    }

    @Test("What the owner hears: a wrong code before a damaged copy, and no copy only if there's none")
    func failures() async throws {
        let device = try newDevice()
        await #expect(throws: KeyManagerError.noBackup) { try await device.manager.recover(with: .generate()) }
        let junk = SignedKeyCopy(text: "my key", madeAt: 9_999_999_999_999, signature: "")
        await #expect(throws: KeyManagerError.lockedKeys(.malformed)) {
            try await device.manager.recover(with: .generate(), orFrom: [junk])
        }
        let withCopy = try newDevice(with: copy(of: [key]))
        await #expect(throws: KeyManagerError.lockedKeys(.wrongCode)) {
            try await withCopy.manager.recover(with: .generate(), orFrom: [junk])
        }
        let newer = SignedKeyCopy(text: "hqr2.0000000a.AAAA", madeAt: 5, signature: "")
        await #expect(throws: KeyManagerError.lockedKeys(.unsupportedVersion("hqr2"))) {
            try await device.manager.recover(with: .generate(), orFrom: [newer])
        }
    }
}

extension Date {
    fileprivate static func + (date: Date, seconds: TimeInterval) -> Date { date.addingTimeInterval(seconds) }
    fileprivate static func - (date: Date, seconds: TimeInterval) -> Date { date.addingTimeInterval(-seconds) }
}
