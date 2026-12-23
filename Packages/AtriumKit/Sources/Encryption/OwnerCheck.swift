import Foundation
import LocalAuthentication

/// Makes sure the device's owner is there before Atrium shows a new recovery code.
public protocol OwnerCheck: Sendable {
    /// What the check asks for, as the owner knows it, such as "Face ID".
    @MainActor var method: String { get }

    /// Whether the owner passed. Cancelling doesn't pass.
    @MainActor func confirm(reason: String) async -> Bool
}

/// The device's own check: Face ID, Touch ID, Optic ID or the passcode.
public struct DeviceOwnerCheck: OwnerCheck {
    public init() {}

    public var method: String {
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

    public func confirm(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Without a passcode nothing protects the device, so there's nothing to check.
            return error?.domain == LAErrorDomain && error?.code == LAError.Code.passcodeNotSet.rawValue
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
