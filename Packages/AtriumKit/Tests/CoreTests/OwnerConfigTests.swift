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
        "Nothing syncs with anything but a bare host, spelled as the service spells it",
        arguments: [
            nil, "", " ", "$(ATRIUM_SYNC_HOST)", "https:", "https://sync.example.com", "sync.example.com/v1",
            "sync.example.com:443", "Sync.example.com", "owner@example.com", "sync.example.com.", "localhost",
        ])
    func noSyncHost(value: String?) {
        #expect(OwnerConfig(syncHost: value).syncHost == nil)
    }

    @Test("The sync service's host is read")
    func syncHost() {
        #expect(OwnerConfig(syncHost: " sync.example.com\n").syncHost == "sync.example.com")
    }

    @Test("The generic config has no owner name, and nothing syncs with it")
    func generic() {
        #expect(OwnerConfig.generic.syncHost == nil)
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
            "AtriumSyncHost": "sync.example.com",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: folder))

        let config = OwnerConfig(bundle: bundle)
        #expect(config.appDisplayName == "Test Atrium")
        #expect(config.ownerDisplayName == "Sam")
        #expect(config.syncHost == "sync.example.com")
    }
}
