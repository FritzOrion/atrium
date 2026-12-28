#if os(iOS)
import UIKit
#endif

/// The kind of device Atrium runs on, for words such as "on this iPhone".
public enum DeviceName {
    @MainActor public static var current: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}
