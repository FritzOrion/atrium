import Foundation
import Testing

@testable import Core

@Suite("Launch options")
struct LaunchOptionsTests {
    /// A throwaway defaults domain, so the tests never touch the real one.
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "LaunchOptionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    @Test("No arguments means no overrides")
    func empty() {
        withDefaults { defaults in
            #expect(LaunchOptions(defaults: defaults) == .none)
        }
    }

    @Test("Reads every override")
    func allOverrides() {
        withDefaults { defaults in
            defaults.set("Evening", forKey: "AtriumDayPhase")
            defaults.set("YES", forKey: "AtriumReduceTransparency")
            defaults.set(true, forKey: "AtriumIncreaseContrast")
            defaults.set(true, forKey: "AtriumReduceMotion")
            defaults.set("Gallery", forKey: "AtriumModule")
            defaults.set("atrium://gallery/controls", forKey: "AtriumLink")
            defaults.set(true, forKey: "AtriumOpenPalette")
            defaults.set(true, forKey: "AtriumGenericOwner")
            defaults.set("Code", forKey: "AtriumEncryption")
            defaults.set("Paused", forKey: "AtriumSync")
            defaults.set("YES", forKey: "AtriumTour")

            let options = LaunchOptions(defaults: defaults)
            #expect(options.dayPhase == .evening)
            #expect(options.reduceTransparency)
            #expect(options.increaseContrast)
            #expect(options.reduceMotion)
            #expect(options.module == "gallery")
            #expect(options.link == "atrium://gallery/controls")
            #expect(options.opensPalette)
            #expect(options.usesGenericOwner)
            #expect(options.encryption == "code")
            #expect(options.sync == "paused")
            #expect(options.runsTour)
        }
    }

    @Test("An unknown phase is ignored")
    func unknownPhase() {
        withDefaults { defaults in
            defaults.set("brunch", forKey: "AtriumDayPhase")
            #expect(LaunchOptions(defaults: defaults).dayPhase == nil)
        }
    }
}
