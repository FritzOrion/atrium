import Core
import Foundation
import Persistence

/// The sync service, as this device reaches it once it's in. Tests put themselves in between, or in its place.
struct SyncService: Sendable {
    /// Sends JSON to a path, such as `v1/sync`, and gives back what the service answered.
    let post: @Sendable (_ path: String, _ body: Data) async throws(SyncProblem) -> Data
}

extension SyncService {
    /// The owner's service, which answers only a device that's signed in. It signs each request, and while the device is
    /// signed out it sends none.
    init(_ connection: ServiceConnection, login: DeviceLogin) {
        post = { path, body async throws(SyncProblem) in
            let current: Login
            do throws(KeyStoreError) {
                current = try login.read()
            } catch {
                Log.sync.error("Atrium can't read whether it's signed in: \(error, privacy: .public)")
                throw .failed
            }
            guard case .signedIn(let key) = current else { throw .signedOut }
            do throws(Refusal) {
                return try await connection.post(path, body, signedWith: key)
            } catch {
                if case .signedOut(let reason) = error { login.signOut(key, reason ?? .removed) }
                throw SyncProblem(error)
            }
        }
    }

    /// A service on this Mac that signs requests by itself (`server/sync/test/stand-in.ts`), for the sync test app and tests.
    init(onThisMac url: URL) {
        let connection = ServiceConnection(url: url, host: "localhost")
        post = { path, body async throws(SyncProblem) in
            do throws(Refusal) {
                return try await connection.post(path, body)
            } catch {
                throw SyncProblem(error)
            }
        }
    }
}

extension SyncProblem {
    init(_ refusal: Refusal) {
        self =
            switch refusal {
            case .cantConnect: .cantConnect
            case .signedOut: .signedOut
            case .clockWrong(let difference): .clockWrong(by: difference)
            case .wrongCode, .wrongPasskey, .notSetUp, .tooLate, .failed: .failed
            }
    }
}
