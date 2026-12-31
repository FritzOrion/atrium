import Foundation
import GRDB
import Sealing
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// What the service does with the locked copies (`server/sync/src/keyCopy.ts`), without the rest of it. `KeyCopyCases` asks the
/// real one.
final class MadeUpKeyCopies: Sendable {
    private let held = Mutex<[SignedKeyCopy]>([])

    var copies: [SignedKeyCopy] {
        held.withLock { $0 }
    }

    private struct Request: Decodable {
        let put: [SignedKeyCopy]?
        let remove: [SignedKeyCopy]?
    }

    /// How often a device had something to change.
    private let changes = Counter()
    var changeCount: Int { changes.value }

    func answer(_ body: Data) throws -> Data {
        let request = try JSONDecoder().decode(Request.self, from: body)
        let copies = held.withLock { held in
            if let remove = request.remove { held.removeAll(where: remove.contains) }
            held += (request.put ?? []).filter { !held.contains($0) }
            return held
        }
        if request.put != nil { _ = changes.next() }
        let text = String(decoding: try JSONEncoder().encode(copies), as: UTF8.self)
        return Data(#"{"copies":\#(text),"isFirst":false}"#.utf8)
    }

    /// Writes as someone who broke in could: this copy, beside those with its text or in place of them, or nothing at all.
    func tamper(_ copy: SignedKeyCopy?, beside: Bool = false) {
        held.withLock { held in
            held.removeAll { copy == nil || (!beside && $0.text == copy?.text) }
            if let copy { held.append(copy) }
        }
    }
}

@Suite("Looking at the service's locked copies")
struct KeyCopyTests {
    let world = World()
    let key = ContentKey.generate()
    let device: Device
    let manager: KeyManager

    init() async throws {
        device = try world.device(hasKey: false)
        manager = device.keyManager(for: InMemoryKeyStore([StoredKey(key: key, madeAt: world.time)]))
        try await manager.refresh()
    }

    func look(_ answer: @escaping @Sendable (Data) async throws(SyncProblem) -> Data) async throws -> KeyCopyReply {
        let service = SyncService { path, body async throws(SyncProblem) in
            #expect(path == "v1/key-copy")
            return try await answer(body)
        }
        return try await KeyCopyConversation(service: service, manager: manager).look()
    }

    @Test("It asks with an empty request, then puts its copy and removes the one that this replaces")
    func requests() async throws {
        let service = MadeUpKeyCopies()
        let bodies = Mutex<[Data]>([])
        var texts: [String] = []
        for _ in 1...2 {
            try await manager.saveRecoveryCode(.generate())
            texts.append(try #require(try await device.database.read(KeyCopies.read).all.first).text)
            for _ in 1...2 {
                _ = try await look { body async throws(SyncProblem) in
                    bodies.withLock { $0.append(body) }
                    do { return try service.answer(body) } catch { throw .failed }
                }
            }
        }
        let sent = try bodies.withLock { $0 }.map {
            try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
        // Each second look finds this device's copy there, and asks for nothing.
        #expect(
            sent.map { $0.keys.sorted() } == [[], ["put", "remove"], [], [], ["put", "remove"], []])
        let put = try sent.compactMap { $0["put"] }.map { try JSONSerialization.data(withJSONObject: $0) }
        let removed = try sent.compactMap { $0["remove"] }.map { try JSONSerialization.data(withJSONObject: $0) }
        let copies = try (put + removed).map { try JSONDecoder().decode([SignedKeyCopy].self, from: $0) }
        #expect(copies[2] == [] && copies[3] == copies[0])
        for (index, replaces) in [(1, ""), (4, KeyBackup(text: texts[0], milliseconds: 0).id)] {
            let put = try #require(sent[index]["put"] as? [[String: Any]])
            #expect(put.count == 1)
            #expect(put.first?["madeAt"] as? Int == world.time.milliseconds)
            #expect(put.first?["text"] as? String == texts[index / 4])
            #expect(put.first?["replaces"] as? String == replaces)
            #expect(put.first?.keys.sorted() == ["madeAt", "replaces", "signature", "text"])
        }
        #expect(service.copies.map(\.text) == [texts[1]])
    }

    @Test(
        "An answer that breaks the contract is no answer",
        arguments: [
            "", "[]", "{}", #"{"isFirst":true}"#, #"{"copies":[]}"#, #"{"copies":[],"isFirst":1}"#,
            #"{"copies":null,"isFirst":true}"#, #"{"copies":[{}],"isFirst":true}"#,
            #"{"copies":[{"text":"hqr1.x","madeAt":"1","replaces":"","signature":"x"}],"isFirst":true}"#,
            #"{"copies":[{"text":"hqr1.x","madeAt":1,"replaces":""}],"isFirst":true}"#,
            #"{"copies":[{"text":"hqr1.x","madeAt":1,"signature":"x"}],"isFirst":true}"#,
        ])
    func brokenAnswer(answer: String) async throws {
        await #expect(throws: KeyCopyProblem.failed) { try await look { _ in Data(answer.utf8) } }
        #expect(try await device.refused() == 0)
    }

    @Test(
        "Why it couldn't ask reaches whoever asked",
        arguments: [
            (SyncProblem.signedOut, KeyCopyProblem.signedOut), (.cantConnect, .cantConnect),
            (.clockWrong(by: 900), .clockWrong), (.failed, .failed),
        ])
    func problems(problem: SyncProblem, expected: KeyCopyProblem) async throws {
        await #expect(throws: expected) { try await look { _ async throws(SyncProblem) in throw problem } }
    }

    @Test("If the service never takes its copy, it gives up after a few tries")
    func givesUp() async throws {
        try await manager.saveRecoveryCode(.generate())
        let requests = Counter()
        await #expect(throws: KeyCopyProblem.failed) {
            try await look { _ in
                _ = requests.next()
                return Data(#"{"copies":[],"isFirst":false}"#.utf8)
            }
        }
        #expect((2...5).contains(requests.value))
    }
}

/// Random histories of codes made here and there, on devices that have some of the owner's keys, while requests and answers
/// get lost, looks overlap and clocks are off. In every other one, someone also writes to the service's database.
@Suite("Locked copies, at random")
struct KeyCopyHistoryTests {
    @Test(
        "Every code works until one that was made knowing it takes its place, and no key that a code could bring is lost",
        arguments: 0..<120)
    func history(seed: Int) async throws {
        let problems = try await KeyCopyHistory(seed: seed).run()
        #expect(problems == [], "Seed \(seed)")
    }
}

actor KeyCopyHistory {
    private struct Holder {
        let device: Device
        let store = InMemoryKeyStore()
        var manager: KeyManager

        init(_ device: Device) {
            self.device = device
            manager = device.keyManager(for: store)
        }
    }

    private let world = World()
    private let service = MadeUpKeyCopies()
    private let pool: [StoredKey]
    private var holders: [Holder] = []
    private var random: SeededNumbers
    /// Every copy ever made, in order, with the code that opens it.
    private var made: [(copy: KeyBackup, code: RecoveryCode)] = []
    private var isFailing = true
    private var isOverlapping = false
    private let isAttacked: Bool
    private var problems: [String] = []
    /// What the service ever held, which whoever writes to it may put back.
    private var seen: [SignedKeyCopy] = []

    init(seed: Int) {
        isAttacked = seed % 2 == 1
        random = SeededNumbers(state: UInt64(seed))
        pool = (0..<3).map { [world] in StoredKey(key: .generate(), madeAt: world.time - Double(100 - $0)) }
    }

    /// Runs the history and says what's wrong. Nothing means that every promise held.
    func run() async throws -> [String] {
        for skew in [0, -5 * minute, 5 * minute] {
            holders.append(Holder(try world.device(hasKey: false, skew: skew)))
        }
        for number in holders.indices {
            for key in pool where roll(2) == 0 { holders[number].store.arrive(key.key, madeAt: key.madeAt) }
            try await holders[number].manager.refresh()
        }
        for turn in 0..<60 {
            world.wait(TimeInterval(roll(120)))
            try await act(on: roll(holders.count))
            let lost = try await lostKeys()
            if !lost.isEmpty { return ["Turn \(turn): no copy holds \(lost) any more"] }
        }
        return try await end()
    }

    private func act(on number: Int) async throws {
        let holder = holders[number]
        switch roll(11) {
        case 0:
            let key = pool[roll(pool.count)]
            holder.store.arrive(key.key, madeAt: key.madeAt)
            try await holder.manager.refresh()
        case 1: holder.device.skew = Double(roll(600) - 300)
        case 2, 3: try await makeCode(on: number)
        case 4: await recover(on: number)
        case 5:
            // Atrium starts again, and knows only what it saved.
            holders[number].manager = holder.device.keyManager(for: holder.store)
            try await holders[number].manager.refresh()
        default: _ = try? await look(from: number)
        }
    }

    private func makeCode(on number: Int) async throws {
        let holder = holders[number]
        guard holder.device.keys.keyring != nil else { return }
        let code = RecoveryCode.generate()
        let known = try await copies(on: number).reduce(into: Set()) { $0.formUnion($1.replaces.union([$1.id])) }
        try await holder.manager.saveRecoveryCode(code)
        let found = try await copies(on: number).first { (try? $0.lockedKeys.get().unlock(with: code)) != nil }
        let copy = try #require(found)
        if !copy.replaces.isSuperset(of: known) { problems.append("A new code doesn't replace what its device knew") }
        // Beside that, it names only the owner's copies that stood on the service, and what those had replaced. Nothing that
        // someone else wrote there gets into a list.
        var allowed = known.union(Set(seen.map(\.unproven.id)).intersection(made.map(\.copy.id))), before: Set<String>
        repeat {
            before = allowed
            for (copy, _) in made where before.contains(copy.id) { allowed.formUnion(copy.replaces) }
        } while allowed != before
        if !copy.replaces.isSubset(of: allowed) {
            problems.append("A new code replaces something that its device never saw")
        }
        made.append((copy, code))
    }

    /// The owner types one of their codes, new or old, as `EncryptionModel` handles it.
    private func recover(on number: Int) async {
        guard let code = made.randomElement(using: &random)?.code else { return }
        let there = try? await look(from: number).copies
        _ = try? await holders[number].manager.recover(with: code, orFrom: there ?? [])
    }

    @discardableResult
    private func look(from number: Int) async throws -> KeyCopyReply {
        let service = SyncService { [self] _, body async throws(SyncProblem) in try await carry(body, from: number) }
        return try await KeyCopyConversation(service: service, manager: holders[number].manager).look()
    }

    /// A request or its answer can vanish. Meanwhile another device looks, or the owner makes a code on this one.
    private func carry(_ body: Data, from number: Int) async throws(SyncProblem) -> Data {
        do {
            guard isFailing else { return try service.answer(body) }
            let (fate, meanwhile) = (roll(10), isOverlapping ? 9 : roll(10))
            if fate == 0 { throw SyncProblem.cantConnect }
            if meanwhile == 0 { try await makeCode(on: number) }
            if meanwhile == 1 { await another(than: number) }
            if isAttacked, roll(4) == 0 { try attack() }
            seen += service.copies.filter { !seen.contains($0) }
            let answer = try service.answer(body)
            seen += service.copies.filter { !seen.contains($0) }
            if meanwhile == 2 { try await makeCode(on: number) }
            if meanwhile == 3 { await another(than: number) }
            if fate == 1 { throw SyncProblem.cantConnect }
            return answer
        } catch {
            throw error as? SyncProblem ?? .failed
        }
    }

    /// Someone changes what stands beside a copy, puts back what was there, plants a copy of their own, or deletes everything.
    private func attack() throws {
        guard let one = seen.randomElement(using: &random) else { return }
        let everyID = made.map(\.copy.id).suffix(100).joined(separator: " ")
        func changed(madeAt: Int? = nil, replaces: String? = nil, signature: String? = nil) -> SignedKeyCopy {
            SignedKeyCopy(
                text: one.text, madeAt: madeAt ?? one.madeAt, replaces: replaces ?? one.replaces,
                signature: signature ?? one.signature)
        }
        let beside = roll(2) == 0
        switch roll(8) {
        case 0: service.tamper(one, beside: beside)
        case 1: service.tamper(changed(madeAt: roll(2) == 0 ? 0 : 9_999_999_999_999), beside: beside)
        case 2: service.tamper(changed(replaces: roll(2) == 0 ? "" : everyID), beside: beside)
        case 3: service.tamper(changed(signature: "as2.x"), beside: beside)
        case 4:
            let signature = "as1.ffffffff.\(Data(count: 32).base64EncodedString())"
            service.tamper(changed(signature: signature), beside: beside)
        case 5:
            let (key, code) = (ContentKey.generate(), RecoveryCode.generate())
            let names = beside ? made.map(\.copy.id).suffix(100) : (0..<100).map { String(format: "%032x", $0) }
            let planted = KeyBackup(
                text: try LockedKeys.lock([key], with: code).text, milliseconds: world.time.milliseconds + 1000,
                replaces: Set(names))
            service.tamper(try SignedKeyCopy(planted, signedWith: key))
        case 6: service.tamper(nil)
        default: service.tamper(changed(signature: seen.randomElement(using: &random)?.signature), beside: beside)
        }
    }

    private func another(than number: Int) async {
        isOverlapping = true
        defer { isOverlapping = false }
        _ = try? await look(from: (number + 1 + roll(holders.count - 1)) % holders.count)
    }

    /// Every device has every key and a connection. The owner makes a code wherever Today asks for one, and then one more.
    private func end() async throws -> [String] {
        isFailing = false
        try await lookEverywhere()
        // The devices still have different keys, and each may know something else about the same copy.
        try await expectQuiet()
        for holder in holders {
            for key in pool { holder.store.arrive(key.key, madeAt: key.madeAt) }
            try await holder.manager.refresh()
        }
        try await lookEverywhere()
        // The codes that the owner may still count on. The rule is written out here again, on purpose.
        let working = try made.filter { old in
            let keys = try old.copy.lockedKeys.get().keyIDs
            return try !made.contains { new in
                try new.copy.replaces.contains(old.copy.id)
                    && Set(new.copy.lockedKeys.get().keyIDs).isSuperset(of: keys)
            }
        }
        let expected = Set(working.map(\.copy.text))
        if Set(copiesThere().map(\.text)) != expected { return ["The service has other copies than those that count"] }
        for (number, holder) in holders.enumerated() {
            if try await Set(copies(on: number).map(\.text)) != expected {
                return ["Device \(number) has other copies than those that count"]
            }
            if try Set(holder.store.keys().map(\.key.id)) != Set(pool.map(\.key.id)) {
                return ["Device \(number) has a key that isn't the owner's"]
            }
            for (_, code) in working { try await holder.manager.check(code) }
        }

        var asked = 0
        repeat {
            try await lookEverywhere()
            guard let number = try await whereAtriumAsks() else { break }
            try await makeCode(on: number)
            asked += 1
        } while asked <= holders.count
        guard asked <= holders.count else { return ["Atrium keeps asking for a new code"] }

        try await makeCode(on: roll(holders.count))
        try await lookEverywhere()
        // Each key signed it, so it's there once for each.
        guard let last = made.last, let held = copiesThere().first?.unproven, held == last.copy,
            copiesThere().filter({ $0.unproven == held }).count >= pool.count,
            Set(copiesThere().map(\.text)).count == 1
        else { return ["The service doesn't have the last copy that was made, and only that one"] }
        try await expectQuiet()
        let back = try held.lockedKeys.get().unlock(with: last.code)
        // A recovered key gets a date from the clock of the device that made the code, so the order can differ.
        if Set(back.map(\.id)) != Set(pool.map(\.key.id)) {
            problems.append("The last code doesn't bring every key back")
        }
        for number in holders.indices where try await copies(on: number) != [held] {
            problems.append("Device \(number) has another copy than the service")
        }
        if try await whereAtriumAsks() != nil { problems.append("Atrium still asks for a new code") }
        if !isAttacked {
            for holder in holders where try await holder.device.refused() > 0 { problems.append("A copy was refused") }
        }
        return problems
    }

    /// Nobody has anything to change any more, so no two devices write for ever.
    private func expectQuiet() async throws {
        let changes = service.changeCount
        try await lookEverywhere()
        if service.changeCount != changes { problems.append("The devices keep changing the service's copies") }
    }

    /// Twice, because the first device can only hear of what the last one brings after that.
    private func lookEverywhere() async throws {
        for _ in 1...2 { for number in holders.indices { try await look(from: number) } }
    }

    /// A device whose Today asks for a new code.
    private func whereAtriumAsks() async throws -> Int? {
        for (number, holder) in holders.enumerated() {
            switch try await holder.manager.refresh().backup {
            case .incomplete: return number
            case .none, .complete, .missingKey, .unreadable: break
            }
        }
        return nil
    }

    /// Keys that were in some copy, and are in none any more. Nobody can count on what the service holds, if someone writes there.
    private func lostKeys() async throws -> [KeyID] {
        var held = isAttacked ? [] : try service.copies.flatMap { try $0.unproven.lockedKeys.get().keyIDs }
        for number in holders.indices {
            held += try await copies(on: number).flatMap { try $0.lockedKeys.get().keyIDs }
        }
        let everHeld = try made.flatMap { try $0.copy.lockedKeys.get().keyIDs }
        return Set(everHeld).subtracting(held).sorted { $0.rawValue < $1.rawValue }
    }

    /// The owner's copies on the service. A stranger's may stay, because no device can tell that it isn't the last way to a key.
    private func copiesThere() -> [SignedKeyCopy] {
        service.copies.filter { copy in made.contains { $0.copy.text == copy.text } }
    }

    private func copies(on number: Int) async throws -> [KeyBackup] {
        try await holders[number].device.database.read(KeyCopies.read).all
    }

    private func roll(_ sides: Int) -> Int {
        Int.random(in: 0..<sides, using: &random)
    }
}

extension Device {
    /// What looks after this device's keys, with a stand-in for the keychain.
    func keyManager(for store: InMemoryKeyStore) -> KeyManager {
        KeyManager(
            store: store, database: database, keys: keys, mirror: mirror,
            now: { [weak self] in self?.time ?? .distantPast })
    }
}
