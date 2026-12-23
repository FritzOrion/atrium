import DesignSystem

/// Something Atrium needs the owner to know, such as "Waiting for your key".
///
/// The shell makes notices from Atrium's own state and hands them to modules in `ModuleContext.notices`. Today
/// shows each one at the top until it no longer applies.
@MainActor
public struct AtriumNotice: Identifiable {
    /// Stays the same while the notice applies, such as `encryption.waiting-for-key`.
    public let id: String
    public var title: String
    /// One sentence about what it means for the owner.
    public var message: String
    public var systemImage: String
    /// What it means, which sets its color. The words say it too.
    public var kind: AtriumStatusKind
    public var actionTitle: String
    public var action: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        message: String,
        systemImage: String,
        kind: AtriumStatusKind,
        actionTitle: String,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.kind = kind
        self.actionTitle = actionTitle
        self.action = action
    }
}
