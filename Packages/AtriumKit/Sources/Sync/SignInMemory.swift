import Foundation

/// What Atrium remembers on this device about signing in to one sync service, besides the login itself (`DeviceLogin`).
struct SignInMemory {
    struct State: Codable, Equatable {
        /// The owner chose "Not now", so the screen no longer shows by itself.
        var isPutOff = false
        /// The IDs of the devices that the owner knows are in, or `nil` until this device has seen the list.
        var known: Set<String>?
    }

    let load: () -> State
    let save: (State) -> Void

    /// In `defaults`, for the app. Another service starts from nothing.
    static func stored(in defaults: UserDefaults, for host: String) -> SignInMemory {
        let key = "sync.signIn.\(host)"
        return SignInMemory(
            load: {
                defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
            },
            save: { defaults.set(try? JSONEncoder().encode($0), forKey: key) })
    }

    /// In memory, for tests, previews and screenshots.
    static func inMemory(_ state: State = State()) -> SignInMemory {
        let box = Box(state)
        return SignInMemory(load: { box.state }, save: { box.state = $0 })
    }

    private final class Box {
        var state: State

        init(_ state: State) {
            self.state = state
        }
    }
}
