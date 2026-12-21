import Foundation

/// Overrides passed as launch arguments, for screenshots and design review.
///
/// Example: `-HQDayPhase evening -HQReduceTransparency YES -HQLink hq://gallery/controls`.
/// They only change how HQ looks. They never touch data: `-HQEncryption` uses made-up keys in memory and a
/// throwaway database instead of the owner's.
public struct LaunchOptions: Equatable, Sendable {
    /// Pins the time of day, as if the clock said so.
    public var dayPhase: DayPhase?
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool
    /// The module to show first, by ID.
    public var module: String?
    /// An `hq://` link to open at launch, which can reach a screen inside a module.
    public var link: String?
    public var opensPalette: Bool
    /// Use generic owner details (`OwnerConfig.generic`), so screenshots never show the owner's name.
    public var usesGenericOwner: Bool
    /// A made-up state for the encryption screens, such as `ready` or `code` (`EncryptionDemo`). With it, HQ
    /// never touches the keychain or the owner's database.
    public var encryption: String?
    /// Runs the smoothness tour (`SmoothnessTour`), which `make hitches` records.
    public var runsTour: Bool

    public init(
        dayPhase: DayPhase? = nil,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        reduceMotion: Bool = false,
        module: String? = nil,
        link: String? = nil,
        opensPalette: Bool = false,
        usesGenericOwner: Bool = false,
        encryption: String? = nil,
        runsTour: Bool = false
    ) {
        self.dayPhase = dayPhase
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
        self.module = module
        self.link = link
        self.opensPalette = opensPalette
        self.usesGenericOwner = usesGenericOwner
        self.encryption = encryption
        self.runsTour = runsTour
    }

    /// Launch arguments land in the argument domain of `UserDefaults.standard`.
    public init(defaults: UserDefaults) {
        self.init(
            dayPhase: defaults.string(forKey: "HQDayPhase").flatMap { DayPhase(rawValue: $0.lowercased()) },
            reduceTransparency: defaults.bool(forKey: "HQReduceTransparency"),
            increaseContrast: defaults.bool(forKey: "HQIncreaseContrast"),
            reduceMotion: defaults.bool(forKey: "HQReduceMotion"),
            module: defaults.string(forKey: "HQModule")?.lowercased(),
            link: defaults.string(forKey: "HQLink"),
            opensPalette: defaults.bool(forKey: "HQOpenPalette"),
            usesGenericOwner: defaults.bool(forKey: "HQGenericOwner"),
            encryption: defaults.string(forKey: "HQEncryption")?.lowercased(),
            runsTour: defaults.bool(forKey: "HQTour")
        )
    }

    public static let none = LaunchOptions()
}
