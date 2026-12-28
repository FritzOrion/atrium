import Foundation
import Testing

@testable import Core

@Suite("Owner config")
struct OwnerConfigTests {
    @Test("Names are trimmed")
    func trimming() {
        let config = OwnerConfig(appDisplayName: "  My Atrium \n", ownerDisplayName: " Alex ")
        #expect(config.appDisplayName == "My Atrium")
        #expect(config.ownerDisplayName == "Alex")
    }

    @Test("An empty app name falls back to Atrium")
    func emptyAppName() {
        #expect(OwnerConfig(appDisplayName: "   ").appDisplayName == "Atrium")
    }

    @Test("An unset or empty owner name means no name", arguments: [nil, "", "   ", "$(ATRIUM_OWNER_DISPLAY_NAME)"])
    func missingOwnerName(value: String?) {
        #expect(OwnerConfig(appDisplayName: "Atrium", ownerDisplayName: value).ownerDisplayName == nil)
    }

    @Test(
        "Nothing syncs without a whole https address",
        arguments: [
            nil, "", " ", "$(ATRIUM_SYNC_URL)", "https:", "https://", "http://sync.example.com", "sync.example.com",
        ])
    func noSyncAddress(value: String?) {
        #expect(OwnerConfig(syncAddress: value).syncURL == nil)
    }

    @Test("The sync service's address is read")
    func syncAddress() {
        #expect(
            OwnerConfig(syncAddress: " https://sync.example.com\n").syncURL == URL(string: "https://sync.example.com"))
    }

    @Test("The generic config has no owner name, and nothing syncs with it")
    func generic() {
        #expect(OwnerConfig.generic.syncURL == nil)
        #expect(OwnerConfig.generic == OwnerConfig(appDisplayName: "Atrium", ownerDisplayName: nil))
    }

    @Test("Reads the Info.plist keys from a bundle")
    func fromBundle() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OwnerConfigTests-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.owner-config-tests",
            "CFBundleDisplayName": "Test Atrium",
            "AtriumOwnerDisplayName": "Sam",
            "AtriumSyncURL": "https://sync.example.com",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: folder))

        let config = OwnerConfig(bundle: bundle)
        #expect(config.appDisplayName == "Test Atrium")
        #expect(config.ownerDisplayName == "Sam")
        #expect(config.syncURL?.host() == "sync.example.com")
    }
}
