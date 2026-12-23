import Foundation

/// Who this copy of Atrium belongs to.
///
/// The values come from Info.plist keys that the gitignored `Config/Private.xcconfig` fills in, so the
/// owner's name never appears in the public repo (ADR 0001).
public struct OwnerConfig: Equatable, Sendable {
    /// The app's name, for example "Atrium".
    public let appDisplayName: String
    /// The owner's first name for greetings, or `nil` to greet without a name.
    public let ownerDisplayName: String?

    public init(appDisplayName: String = "Atrium", ownerDisplayName: String? = nil) {
        let app = appDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appDisplayName = app.isEmpty ? "Atrium" : app
        let owner = ownerDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An unset build setting can arrive as a literal "$(…)" placeholder.
        self.ownerDisplayName = owner.isEmpty || owner.hasPrefix("$(") ? nil : owner
    }

    /// Reads `CFBundleDisplayName` and `AtriumOwnerDisplayName` from the bundle's Info.plist.
    public init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        let app = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "Atrium"
        self.init(appDisplayName: app, ownerDisplayName: info["AtriumOwnerDisplayName"] as? String)
    }

    /// Generic values for previews, tests and screenshots.
    public static let generic = OwnerConfig()
}
