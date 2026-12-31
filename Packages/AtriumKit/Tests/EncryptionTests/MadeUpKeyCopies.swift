import Foundation
import Sealing
import Synchronization

@testable import Persistence

/// A stand-in for the sync service's side of the locked copies, and for how `Sync` asks it. `KeyCopyCases` in `SyncTests` uses
/// the real ones.
final class MadeUpKeyCopies: Sendable {
    struct State {
        var copies: [SignedKeyCopy] = []
        var isFirst = false
        /// Why it can't be asked, if it can't.
        var problem: KeyCopyProblem?
        /// Whether answers wait until this is `false` again.
        var holds = false
        /// The one look whose answer waits, counted from 1, while later ones get theirs.
        var heldLook: Int?
        /// How often it was asked. While the device is signed out, nothing asks it.
        var looks = 0
        /// Seconds since the test began.
        var time = 0.0
    }

    let login = DeviceLogin(store: InMemoryLoginStore())
    private let state = Mutex(State())
    private let start = ContinuousClock.now

    init(isSignedIn: Bool = true, _ change: (inout State) -> Void = { _ in }) throws {
        if isSignedIn { try login.signIn(with: login.keyToTry()) }
        state.withLock { change(&$0) }
    }

    var now: State { state.withLock { $0 } }

    func set(_ change: (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    @Sendable func uptime() -> ContinuousClock.Instant {
        start + .seconds(now.time)
    }

    var service: KeyCopyService {
        KeyCopyService(login: login) { [self] manager async throws(KeyCopyProblem) in
            guard login.signedOut == nil else { throw .signedOut }
            let look = state.withLock { state in
                state.looks += 1
                return state.looks
            }
            while now.holds || now.heldLook == look { try? await Task.sleep(for: .milliseconds(5)) }
            if let problem = now.problem { throw problem }
            do {
                while let change = try await manager.settle(with: now.copies) {
                    set { state in
                        state.copies.removeAll(where: change.remove.contains)
                        state.copies += change.put
                    }
                }
            } catch {
                throw .failed
            }
            return KeyCopyReply(copies: now.copies, isFirst: now.isFirst)
        }
    }
}
