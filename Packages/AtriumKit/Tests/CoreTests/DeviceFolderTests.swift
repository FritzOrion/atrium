import Foundation
import Testing

@testable import Core

@Suite("Atrium's folder on the device")
final class DeviceFolderTests {
    let base: URL

    init() {
        base = FileManager.default.temporaryDirectory
            .appending(path: "DeviceFolderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    @Test("It's Atrium in the folder it's given, created when first asked for, and asking again changes nothing")
    func created() throws {
        let folder = try DeviceFolder.url(in: base)
        #expect(folder.lastPathComponent == "Atrium")
        #expect(folder.deletingLastPathComponent().standardizedFileURL == base.standardizedFileURL)
        #expect(isDirectory(folder))

        let file = folder.appending(path: "kept.txt")
        try Data("kept".utf8).write(to: file)
        #expect(try DeviceFolder.url(in: base) == folder)
        #expect(try Data(contentsOf: file) == Data("kept".utf8))
    }

    @Test("Preparing a folder creates the folders above it too")
    func nested() throws {
        let folder = base.appending(path: "a/b/c", directoryHint: .isDirectory)
        try DeviceFolder.prepare(folder)
        #expect(isDirectory(folder))
    }

    #if canImport(Darwin)
    @Test("It stays out of iPhone and iPad backups; the Mac's Time Machine keeps it")
    func backups() throws {
        let folder = try DeviceFolder.url(in: base)
        let excluded = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #if os(iOS)
        #expect(excluded == true)
        #else
        #expect(excluded == false)
        #endif
    }
    #endif
}
