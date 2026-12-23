import Foundation

/// What Atrium remembers on this device about setting it up: whether the owner said they've used Atrium on another
/// device, so this one waits for that key instead of making one.
@MainActor
public struct SetupMemory {
    let load: () -> Bool
    let save: (Bool) -> Void

    public init(load: @escaping () -> Bool, save: @escaping (Bool) -> Void) {
        self.load = load
        self.save = save
    }

    /// The answer in `defaults`, for the app.
    public static func stored(in defaults: UserDefaults) -> SetupMemory {
        let key = "encryption.expectsExistingKey"
        return SetupMemory(load: { defaults.bool(forKey: key) }, save: { defaults.set($0, forKey: key) })
    }

    /// The answer in memory, for tests, previews and screenshots.
    public static func inMemory(_ value: Bool = false) -> SetupMemory {
        let box = Box(value)
        return SetupMemory(load: { box.value }, save: { box.value = $0 })
    }

    private final class Box {
        var value: Bool

        init(_ value: Bool) {
            self.value = value
        }
    }
}
