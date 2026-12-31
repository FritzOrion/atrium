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
    /// The host of the owner's sync service (`ATRIUM_SYNC_HOST`), such as "sync.example.com", or `nil` if nothing syncs.
    public let syncHost: String?

    public init(appDisplayName: String = "Atrium", ownerDisplayName: String? = nil, syncHost: String? = nil) {
        let app = appDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appDisplayName = app.isEmpty ? "Atrium" : app
        self.ownerDisplayName = Self.setting(ownerDisplayName)
        self.syncHost = Self.setting(syncHost).flatMap(Self.host)
    }

    /// A build setting's value, or `nil` if it's not set. An unset one can arrive as a literal "$(…)" placeholder.
    private static func setting(_ value: String?) -> String? {
        let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty || value.hasPrefix("$(") ? nil : value
    }

    /// The host, if it's nothing else, by the rule that the service has for its own (`settings` in
    /// `server/sync/src/service.ts`). The devices sign it, so it must be spelled the same way there.
    private static func host(_ text: String) -> String? {
        guard text.wholeMatch(of: /([a-z0-9-]+\.)+[a-z0-9-]+/) != nil else {
            #if canImport(OSLog)
            Log.sync.error("The sync service's host isn't a bare host name, so nothing syncs")
            #endif
            return nil
        }
        return text
    }

    /// Reads `CFBundleDisplayName`, `AtriumOwnerDisplayName` and `AtriumSyncHost` from the bundle's Info.plist.
    public init(bundle: Bundle) {
        let info = bundle.infoDictionary ?? [:]
        let app = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "Atrium"
        self.init(
            appDisplayName: app, ownerDisplayName: info["AtriumOwnerDisplayName"] as? String,
            syncHost: info["AtriumSyncHost"] as? String)
    }

    /// Generic values for previews, tests and screenshots.
    public static let generic = OwnerConfig()
}
