import Core
import EmbeddedSites
import Foundation
import WebKit

/// Where a site's tab keeps its cookies and other website data, which hold its sign-in.
///
/// Each site has a store of its own (`EmbeddedSite.dataStoreID`), kept on the device. On iPhone and iPad,
/// WebKit's folder stays out of device backups: a saved sign-in opens the owner's account, so it must never
/// reach iCloud Backup. A restored device signs in again.
@MainActor
enum WebsiteData {
    /// The settings for a site's tab, which keeps its data in `store`. The windows it opens get theirs from
    /// WebKit, which copies these.
    static func configuration(store: WKWebsiteDataStore) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        #if os(iOS)
        // Sound and video play inside the page, not full screen.
        configuration.allowsInlineMediaPlayback = true
        #endif
        return configuration
    }

    /// The site's own store, which keeps its data between launches.
    static func store(for site: EmbeddedSite) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: site.dataStoreID)
    }

    /// Deletes everything in a store: cookies, storage and caches.
    static func removeAll(from store: WKWebsiteDataStore) async {
        await store.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        )
    }

    /// The folder where WebKit keeps the stores' data, sign-ins included. Its caches are in Caches, which
    /// backups skip anyway.
    static var folder: URL {
        URL.libraryDirectory.appending(path: "WebKit", directoryHint: .isDirectory)
    }

    /// On iPhone and iPad, keeps WebKit's folder out of device backups. Each tab does this before it loads
    /// anything.
    static func keepOutOfBackups() {
        #if os(iOS)
        do {
            try DeviceFolder.prepare(folder)
        } catch {
            Log.web.error("Couldn't keep website data out of backups: \((error as NSError).code, privacy: .public)")
        }
        #endif
    }
}
