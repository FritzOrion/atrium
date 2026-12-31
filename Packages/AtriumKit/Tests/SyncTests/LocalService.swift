import CryptoKit
import Foundation
import Persistence
import Sealing
import Synchronization
import Testing

@testable import Sync

/// One database of the real sync service, on this Mac. `make test-sync` starts the service beside the tests
/// (`server/sync/test/`). Everything it stores is made up.
struct LocalService: Sendable {
    /// The address of the database, without what comes after it (`server/sync/test/worker.ts`).
    let url: URL

    /// The one that the test that's running has for itself (`.usesService`), or `nil` if it uses none.
    @TaskLocal static var current: LocalService?

    /// What a device calls the service at this moment.
    func url(at time: Date) -> URL {
        url.appending(path: "\(time.milliseconds)")
    }

    /// What a device calls the service as it is online: it answers only those who signed in.
    func onlineURL(at time: Date) -> URL {
        url.appending(path: "online/\(time.milliseconds)")
    }

    // MARK: - What the service can't notice

    /// Makes a setup code that works until then, as the owner's command will.
    func addCode(until end: Date) async throws -> SetupCode {
        let characters = RecoveryCode.generate().formatted.filter { $0 != "-" }.prefix(16)
        struct Code: Encodable {
            let hash: String
            let until: Int
        }
        let hash = SHA256.hash(data: Data(characters.utf8)).hex
        try await step("code", JSONEncoder().encode(Code(hash: hash, until: end.milliseconds)))
        return try #require(SetupCode(typed: characters.lowercased()))
    }

    func empty() async throws {
        try await step("empty")
    }

    /// Copies the database, for `rewind()`.
    func copy() async throws {
        try await step("copy")
    }

    /// Puts the database back in time, to the copy. Nothing tells the service or the devices.
    func rewind() async throws {
        try await step("rewind")
    }

    /// Stores rows as someone who took over the service could.
    func forge(_ rows: StoredField...) async throws {
        try await step("forge", JSONEncoder().encode(rows))
    }

    /// Writes these locked copies of the keys in place of what's there, as someone who took over the service could.
    func writeKeyCopies(_ copies: SignedKeyCopy...) async throws {
        try await step("keyCopies", JSONEncoder().encode(copies))
    }

    /// Runs the job that the service runs every day.
    func runDailyJob(at time: Date) async throws {
        try await step("daily/\(time.milliseconds)")
    }

    struct Stored: Decodable {
        let fields: [StoredField]
        /// Values that lost a conflict.
        let kept: [StoredField]
    }

    func stored() async throws -> Stored {
        try JSONDecoder().decode(Stored.self, from: await step("stored"))
    }

    /// What the service logged about one request.
    struct LogLine: Decodable {
        let route, code: String
        let items, read, written: Int
    }

    /// What the service logged since the last time, for every database. So this is for a test that runs alone.
    func log() async throws -> [LogLine] {
        try JSONDecoder().decode([LogLine].self, from: await step("log"))
    }

    @discardableResult
    private func step(_ name: String, _ body: Data = Data()) async throws -> Data {
        var request = URLRequest(url: url.appending(path: "test").appending(path: name))
        request.httpMethod = "POST"
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        try #require((response as? HTTPURLResponse)?.statusCode == 200, "The test server failed at \(name)")
        return data
    }
}

/// A value as the service stores it. An erase has no column, and its value lists what its author had seen.
struct StoredField: Codable, Hashable {
    var table, id, column, time: String
    var value: String?
    var signature: String

    /// Swift would leave out a value that's NULL. The service never does.
    func encode(to encoder: any Encoder) throws {
        var field = encoder.container(keyedBy: CodingKeys.self)
        try field.encode(table, forKey: .table)
        try field.encode(id, forKey: .id)
        try field.encode(column, forKey: .column)
        try field.encode(time, forKey: .time)
        try field.encode(value, forKey: .value)
        try field.encode(signature, forKey: .signature)
    }
}

extension Date {
    var milliseconds: Int {
        Int((timeIntervalSince1970 * 1000).rounded())
    }
}

// MARK: - Sharing the databases

/// Gives each test a database of the service that nothing else uses meanwhile. Without the service, the tests are skipped.
struct UsesService: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing work: @Sendable () async throws -> Void
    ) async throws {
        try await Databases.shared.withOne { service in
            try await LocalService.$current.withValue(service) { try await work() }
        }
    }
}

extension Trait where Self == UsesService {
    static var usesService: UsesService { UsesService() }
}

extension Trait where Self == ConditionTrait {
    static var needsService: ConditionTrait {
        .enabled(if: Databases.address != nil, "make test-sync starts the service that this needs")
    }
}

/// The service's databases, and who waits for one.
actor Databases {
    static let shared = Databases()
    /// Where the service is. `server/sync/test/run-with-service.ts` says so.
    static let address = ProcessInfo.processInfo.environment["ATRIUM_SYNC_TEST_SERVER"].flatMap(URL.init(string:))
    static let count = ProcessInfo.processInfo.environment["ATRIUM_SYNC_TEST_DATABASES"].flatMap { Int($0) } ?? 0

    private var free = Array(0..<Databases.count)
    private var waiting: [CheckedContinuation<Int, Never>] = []

    nonisolated func withOne(_ work: @Sendable (LocalService) async throws -> Void) async throws {
        let address = try #require(Self.address)
        let number = await take()
        let result = await Result { () async throws in
            let service = LocalService(url: address.appending(path: "\(number)"))
            try await service.empty()
            try await work(service)
        }
        await giveBack(number)
        try result.get()
    }

    private func take() async -> Int {
        if let number = free.popLast() { return number }
        return await withCheckedContinuation { waiting.append($0) }
    }

    private func giveBack(_ number: Int) {
        if waiting.isEmpty { free.append(number) } else { waiting.removeFirst().resume(returning: number) }
    }
}
