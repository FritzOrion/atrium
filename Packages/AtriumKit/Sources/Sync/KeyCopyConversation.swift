import Core
import Foundation
import Persistence

/// One look at the locked copies of the keys that the sync service holds (`server/sync/README.md`, `/v1/key-copy`).
///
/// It carries the copies to `KeyManager`, which decides (`KeyCopies`), and carries out what that says about the service.
struct KeyCopyConversation {
    let service: SyncService
    let manager: KeyManager

    /// How often it asks for a change. One is enough, unless another device puts a copy at the same moment, or the owner makes
    /// a code. So more than a few in a row mean that something is wrong.
    private static let mostChanges = 4

    func look() async throws(KeyCopyProblem) -> KeyCopyReply {
        var reply = try await ask(nil)
        for _ in 1...Self.mostChanges {
            let change: KeyCopyChange?
            do {
                change = try await manager.settle(with: reply.copies)
            } catch {
                throw .failed
            }
            guard let change else { return reply }
            reply = try await ask(change)
        }
        Log.sync.error("The sync service doesn't change the copies of the keys")
        throw .failed
    }

    /// Asks what the service holds, after a change if there's one.
    private func ask(_ change: KeyCopyChange?) async throws(KeyCopyProblem) -> KeyCopyReply {
        do {
            let body = try change.map { try JSONEncoder.forService.encode($0) } ?? Data("{}".utf8)
            return try JSONDecoder().decode(KeyCopyReply.self, from: try await service.post("v1/key-copy", body))
        } catch let problem as SyncProblem {
            throw KeyCopyProblem(problem)
        } catch {
            Log.sync.error("The sync service broke the contract for the locked copies of the keys")
            throw .failed
        }
    }
}

extension KeyCopyProblem {
    fileprivate init(_ problem: SyncProblem) {
        self =
            switch problem {
            case .signedOut: .signedOut
            case .cantConnect: .cantConnect
            case .clockWrong: .clockWrong
            case .noKey, .failed: .failed
            }
    }
}

extension DeviceAccess {
    /// The way to the service's locked copies of the keys. While the device is signed out, it asks nothing.
    public var keyCopies: KeyCopyService {
        let service = SyncService(connection, login: login)
        return KeyCopyService(login: login) { manager async throws(KeyCopyProblem) in
            try await KeyCopyConversation(service: service, manager: manager).look()
        }
    }
}
