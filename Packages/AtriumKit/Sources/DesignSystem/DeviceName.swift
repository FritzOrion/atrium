import LocalAuthentication

#if os(iOS)
import UIKit
#endif

/// What the owner calls the device Atrium runs on, for words such as "on this iPhone".
public enum DeviceName {
    @MainActor public static var current: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// How the owner shows the device that it's them, such as "Face ID" or "your passcode".
    @MainActor public static var unlockMethod: String {
        let context = LAContext()
        // The biometry type is known only after asking whether it can be used.
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default:
            #if os(macOS)
            return "your password"
            #else
            return "your passcode"
            #endif
        }
    }
}
