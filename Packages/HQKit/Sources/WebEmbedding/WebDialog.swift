import Foundation

/// An alert or a question from a page, such as "Delete this chat?", which waits for the owner's answer.
@MainActor
public final class WebDialog: Identifiable {
    public enum Kind: Sendable {
        /// A message with OK.
        case alert
        /// A question with OK and Cancel.
        case confirm
    }

    public let id = UUID()
    public let kind: Kind
    public let message: String
    /// The host of the page that asked, so the owner knows who's asking.
    public let host: String?

    private var reply: (@MainActor (Bool) -> Void)?

    init(kind: Kind, message: String, host: String?, reply: @escaping @MainActor (Bool) -> Void) {
        self.kind = kind
        self.message = message
        self.host = host
        self.reply = reply
    }

    /// Answers the page: OK is `true`, Cancel `false`. Only the first answer counts.
    public func answer(_ ok: Bool) {
        guard let reply else { return }
        self.reply = nil
        reply(ok)
    }

    // WebKit stops the app if a page's dialog is never answered, so one that goes away unanswered, such as
    // with its tab, answers Cancel.
    isolated deinit {
        reply?(false)
    }
}
