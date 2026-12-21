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
            defaults.set("Evening", forKey: "HQDayPhase")
            defaults.set("YES", forKey: "HQReduceTransparency")
            defaults.set(true, forKey: "HQIncreaseContrast")
            defaults.set(true, forKey: "HQReduceMotion")
            defaults.set("Gallery", forKey: "HQModule")
            defaults.set("hq://gallery/controls", forKey: "HQLink")
            defaults.set(true, forKey: "HQOpenPalette")
            defaults.set(true, forKey: "HQGenericOwner")
            defaults.set("Code", forKey: "HQEncryption")
            defaults.set("YES", forKey: "HQTour")

            let options = LaunchOptions(defaults: defaults)
            #expect(options.dayPhase == .evening)
            #expect(options.reduceTransparency)
            #expect(options.increaseContrast)
            #expect(options.reduceMotion)
            #expect(options.module == "gallery")
            #expect(options.link == "hq://gallery/controls")
            #expect(options.opensPalette)
            #expect(options.usesGenericOwner)
            #expect(options.encryption == "code")
            #expect(options.runsTour)
        }
    }

    @Test("An unknown phase is ignored")
    func unknownPhase() {
        withDefaults { defaults in
            defaults.set("brunch", forKey: "HQDayPhase")
            #expect(LaunchOptions(defaults: defaults).dayPhase == nil)
        }
    }
}
