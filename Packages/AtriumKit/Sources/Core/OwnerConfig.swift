import Foundation

/// Who this copy of Atrium belongs to.
///
/// The values come from Info.plist keys that the gitignored `Config/Private.xcconfig` fills in, so the
/// owner's name and service never appear in the public repo (ADR 0001).
public struct OwnerConfig: Equatable, Sendable {
    /// The app's name, for example "Atrium".
    public let appDisplayName: String
    /// The owner's first name for greetings, or `nil` to greet without a name.
    public let ownerDisplayName: String?
    /// The address of the owner's sync service (`ATRIUM_SYNC_URL`), or `nil` if nothing syncs.
    public let syncURL: URL?

    public init(appDisplayName: String = "Atrium", ownerDisplayName: String? = nil, syncAddress: String? = nil) {
        let app = appDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appDisplayName = app.isEmpty ? "Atrium" : app
        self.ownerDisplayName = Self.setting(ownerDisplayName)
        self.syncURL = Self.setting(syncAddress).flatMap(Self.serviceURL)
    }

    /// A build setting's value, or `nil` if it's not set. An unset one can arrive as a literal "$(…)" placeholder.
    private static func setting(_ value: String?) -> String? {
        let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty || value.hasPrefix("$(") ? nil : value
    }

    /// The address, if it's an https one. In an xcconfig file, "//" starts a comment, so an address written plainly
    /// arrives as "https:".
    private static func serviceURL(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https", url.host()?.isEmpty == false else {
            #if canImport(OSLog)
            Log.sync.error("The sync service's address isn't an https address, so nothing syncs")
            #endif
            return nil
        }
        return url
    }

    /// Reads `CFBundleDisplayName`, `AtriumOwnerDisplayName` and `AtriumSyncURL` from the bundle's Info.plist.
    public init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        let app = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "Atrium"
        self.init(
            appDisplayName: app, ownerDisplayName: info["AtriumOwnerDisplayName"] as? String,
            syncAddress: info["AtriumSyncURL"] as? String)
    }

    /// Generic values for previews, tests and screenshots.
    public static let generic = OwnerConfig()
}
