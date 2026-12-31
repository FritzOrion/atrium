import DesignSystem
import Foundation
import Persistence

// What the screens for signing in and the list of devices say, apart from what never changes on a screen.

extension SignInModel.Problem {
    /// What to say under the button, or `nil` if the owner just closed Apple's sheet.
    func message(on screen: SignInModel.Screen, device: String) -> String? {
        switch self {
        case .notACode:
            "A setup code has 16 letters and digits. Check what you typed."
        case .signIn(.cancelled):
            // The sheet also closes with nothing done if the passkey isn't there yet, and doesn't say so.
            screen == .signIn
                ? "If your passkey isn't on this \(device) yet, wait a few minutes. iCloud Keychain brings it." : nil
        case .signIn(.cantConnect):
            "Atrium can't connect to the sync service. Check your internet connection, then try again."
        case .signIn(.wrongCode):
            "This code doesn't work. Check what you typed. If that's right, it was used already or is over an hour old, so make "
                + "a new one."
        case .signIn(.wrongPasskey):
            "The sync service didn't take this passkey. You may have made a newer one. Try again in a few minutes, once "
                + "iCloud Keychain has brought it."
        case .signIn(.notSetUp):
            "Sync isn't set up yet. If this is your first device, choose “This is my first device”."
        case .signIn(.tookTooLong):
            "That took too long, so the sync service stopped waiting. Try again."
        case .signIn(.failed):
            "Something went wrong, and nothing has changed. Try again in a few minutes."
        }
    }

    /// Whether it's only a hint, because the owner closed the sheet themselves.
    var kind: AtriumStatusKind {
        self == .signIn(.cancelled) ? .info : .warning
    }
}

extension DeviceKind {
    /// Such as "iPhone".
    var name: String {
        switch self {
        case .mac: "Mac"
        case .iphone: "iPhone"
        case .ipad: "iPad"
        }
    }

    /// Such as "An iPhone".
    var nameWithArticle: String { self == .mac ? "A Mac" : "An \(name)" }

    var systemImage: String {
        switch self {
        case .mac: "laptopcomputer"
        case .iphone: "iphone"
        case .ipad: "ipad"
        }
    }
}

extension SignedInDevice {
    /// Such as "This iPhone", or "iPhone" for another one.
    var name: String { isThis ? "This \(kind.name)" : kind.name }

    /// Atrium's words for a sign-out or a removal, when it asks and when it's done.
    var removal: Removal { Removal(device: self) }

    struct Removal {
        let device: SignedInDevice

        var title: String { device.isThis ? "Sign out of sync?" : "Remove this \(device.kind.name)?" }

        var action: String { device.isThis ? "Sign out" : "Remove" }

        /// - Parameter unsent: How many changes on this device the service doesn't have.
        func message(unsent: Int, words: SyncWords) -> String {
            guard device.isThis else { return "It stops syncing at once. What's already on it stays there." }
            let stays = "This \(device.kind.name) stops syncing. Everything on it stays here."
            guard unsent > 0 else { return stays }
            return "\(stays) It still has \(words.changes(unsent)) to send. "
                + "\(unsent == 1 ? "It goes" : "They go") to your other devices once you sign in again."
        }

        var failureTitle: String { device.isThis ? "Couldn't sign out" : "Couldn't remove it" }

        /// - Parameter current: The kind of device that this is, such as "iPhone".
        func failure(_ problem: SyncProblem, on current: String) -> String {
            // The service may have removed the other device all the same, if only its answer was lost.
            let still = device.isThis ? "you're still signed in" : "the \(device.kind.name) may still sync"
            return switch problem {
            case .cantConnect: "Atrium can't connect right now, so \(still). Try again later."
            case .signedOut: "This \(current) isn't signed in to sync any more. Sign in, then try again."
            case .noKey, .clockWrong, .failed: "Something went wrong, so \(still). Try again later."
            }
        }
    }
}

extension SyncWords {
    /// When a device last asked for something: "Seen just now", "Seen today at 8:02 AM", "Seen yesterday at 9:20 PM".
    ///
    /// - Parameter isShort: Leaves out the time of another day, for a narrow list.
    func seen(_ device: SignedInDevice, isShort: Bool = false) -> String {
        if isHere(device) { return "Seen just now" }
        return "Seen \(isShort ? shortDay(device.seenAt) : date(device.seenAt, isInSentence: true))"
    }

    /// The same beside a title, such as "Yesterday at 9:20 PM".
    func lastSeen(_ device: SignedInDevice) -> String {
        isHere(device) ? "Just now" : date(device.seenAt)
    }

    /// The service notes when it saw a device only every ten minutes.
    private func isHere(_ device: SignedInDevice) -> Bool {
        abs(now.timeIntervalSince(device.seenAt)) < 11 * 60
    }
}

// MARK: - Today

extension SyncModel.Notice {
    static func signIn(on device: String) -> Self {
        Self(
            id: "sync.sign-in", title: "Sign in to sync", message: "This \(device) shows only what's already on it.",
            systemImage: "arrow.triangle.2.circlepath", kind: .info, actionTitle: "Sign in", action: .signIn)
    }

    static func removed(_ device: String) -> Self {
        Self(
            id: "sync.removed", title: "This \(device) was signed out",
            message: "It was removed from your devices. Everything on it is still here.",
            systemImage: "exclamationmark.triangle", kind: .warning, actionTitle: "Sign in", action: .signIn)
    }

    /// - Parameter devices: The latest first.
    /// - Returns: `nil` if `devices` is empty.
    static func signedIn(_ devices: [SignedInDevice], words: SyncWords) -> Self? {
        guard let latest = devices.first else { return nil }
        let isOne = devices.count == 1
        return Self(
            id: "sync.new-device",
            title: isOne ? "\(latest.kind.nameWithArticle) signed in" : "\(devices.count) devices signed in",
            message: "\(words.date(latest.signedInAt)). If that wasn't you, remove \(isOne ? "it" : "them").",
            systemImage: isOne ? latest.kind.systemImage : "laptopcomputer.and.iphone", kind: .info,
            actionTitle: "Details", action: .open(isOne ? [.sync, .device(latest.id)] : [.sync]))
    }
}
