import Foundation

/// What a sync came to.
public enum SyncOutcome: Equatable, Sendable {
    /// This device and the service have each other's changes, except those the owner made while it ran.
    case done
    case stopped(SyncProblem)
}

/// Why a sync stopped, or a request about kept texts failed. What arrived before that is saved, and the next sync goes on
/// from there.
public enum SyncProblem: Error, Equatable, Sendable {
    /// This device has no key yet, so it could check and open nothing. It didn't ask the service anything.
    case noKey
    /// This device is signed out of sync, so it asked the service nothing, or the service no longer knows it (`SignedOut`).
    case signedOut
    /// The service didn't answer, or it's down.
    case cantConnect
    /// This device's clock and the service's are over 10 minutes apart, or an edit has a date that far ahead. The latest
    /// edit wins, so a wrong clock could make an old one win. It's positive if this device is ahead.
    case clockWrong(by: TimeInterval)
    /// The service refused a request, or its reply broke the contract, or the database failed. That's a bug, or someone
    /// tampered with the service. The log says which.
    case failed
}
