import Sealing

/// A recovery code Atrium has shown but not saved yet. Atrium saves the copy of the keys it locks only after the owner
/// types two of its groups back, so a code nobody wrote down never works.
public struct NewCode: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// Setting up the first device.
        case setup
        /// Finishing a setup that stopped halfway, or covering a key the old code doesn't, from Today.
        case finish
        /// Replacing the code, from Settings.
        case replace
    }

    public let code: RecoveryCode
    public let reason: Reason
    /// The two groups the check asks for, from 0 to 6, in order.
    public let checkedGroups: [Int]

    public init(code: RecoveryCode, reason: Reason, checkedGroups: [Int]) {
        self.code = code
        self.reason = reason
        self.checkedGroups = checkedGroups
    }

    /// Whether the owner can stop. Only the first setup's code can't be put off: if setup stops anyway, Today
    /// asks to finish it, with a new code.
    public var canCancel: Bool { reason != .setup }

    /// Two different groups, from 0 to 6, in order, picked at random.
    public static func randomGroups() -> [Int] {
        Array((0..<RecoveryCode.groupCount).shuffled().prefix(2)).sorted()
    }
}
