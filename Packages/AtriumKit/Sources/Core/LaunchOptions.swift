import Foundation

/// Overrides passed as launch arguments, for screenshots and design review.
///
/// Example: `-AtriumDayPhase evening -AtriumReduceTransparency YES -AtriumLink atrium://gallery/controls`.
/// They only change how Atrium looks. They never touch data: `-AtriumEncryption` and `-AtriumSync` use made-up keys in
/// memory and throwaway databases instead of the owner's.
public struct LaunchOptions: Equatable, Sendable {
    /// Pins the time of day, as if the clock said so.
    public var dayPhase: DayPhase?
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool
    /// The module to show first, by ID.
    public var module: String?
    /// An `atrium://` link to open at launch, which can reach a screen inside a module.
    public var link: String?
    public var opensPalette: Bool
    /// Use generic owner details (`OwnerConfig.generic`), so screenshots never show the owner's name.
    public var usesGenericOwner: Bool
    /// A made-up state for the encryption screens, such as `ready` or `code` (`EncryptionDemo`). With it, Atrium
    /// never touches the keychain or the owner's database.
    public var encryption: String?
    /// A made-up state of sync, such as `ready` or `paused` (`SyncDemo`). With it, Atrium never touches the keychain, the
    /// owner's database or the sync service.
    public var sync: String?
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
        sync: String? = nil,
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
        self.sync = sync
        self.runsTour = runsTour
    }

    /// Launch arguments land in the argument domain of `UserDefaults.standard`.
    public init(defaults: UserDefaults) {
        self.init(
            dayPhase: defaults.string(forKey: "AtriumDayPhase").flatMap { DayPhase(rawValue: $0.lowercased()) },
            reduceTransparency: defaults.bool(forKey: "AtriumReduceTransparency"),
            increaseContrast: defaults.bool(forKey: "AtriumIncreaseContrast"),
            reduceMotion: defaults.bool(forKey: "AtriumReduceMotion"),
            module: defaults.string(forKey: "AtriumModule")?.lowercased(),
            link: defaults.string(forKey: "AtriumLink"),
            opensPalette: defaults.bool(forKey: "AtriumOpenPalette"),
            usesGenericOwner: defaults.bool(forKey: "AtriumGenericOwner"),
            encryption: defaults.string(forKey: "AtriumEncryption")?.lowercased(),
            sync: defaults.string(forKey: "AtriumSync")?.lowercased(),
            runsTour: defaults.bool(forKey: "AtriumTour")
        )
    }

    public static let none = LaunchOptions()
}
