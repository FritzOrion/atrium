import Foundation

/// Atrium's folder on this device, `Atrium` in Application Support. It holds what Atrium keeps only here, such as its
/// database and the record of the tabs' sign-ins.
///
/// On iPhone and iPad it stays out of device backups. What's in it is readable, and must never reach iCloud
/// Backup: a new device gets Atrium's data through sync instead, sealed (ADR 0018). On the Mac, Time Machine copies
/// stay on the owner's own disks.
public enum DeviceFolder {
    /// The folder, created if needed. `base` is for tests: the app uses Application Support, which is in its
    /// container on iPhone, iPad and the Mac.
    public static func url(in base: URL? = nil) throws -> URL {
        // FileManager's form, because Linux's Foundation has no `URL.applicationSupportDirectory`.
        let base =
            try base
            ?? FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        let folder = base.appending(path: "Atrium", directoryHint: .isDirectory)
        try prepare(folder)
        return folder
    }

    /// Creates `folder` if needed, and on iPhone and iPad keeps it out of device backups. Set on a folder, the
    /// exclusion covers everything in it, including files made later.
    public static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try folder.setResourceValues(values)
        #endif
    }
}
