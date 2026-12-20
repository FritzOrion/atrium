import EmbeddedSites

/// The chat sites the Assistant shows, each signed in with the owner's own account (spike C1).
///
/// Each one's `dataStoreID` names its saved sign-in, so it never changes: a new one would start signed out.
enum ChatSites {
    static let chatGPT = EmbeddedSite(
        id: "chatgpt",
        name: "ChatGPT",
        home: "https://chatgpt.com/",
        domains: ["chatgpt.com"],
        signInPages: [
            // OpenAI's sign-in pages, and the page on chatgpt.com that leads to them.
            PageMatch(host: "auth.openai.com"),
            PageMatch(host: "chatgpt.com", pathPrefixes: ["/auth"]),
        ],
        dataStoreID: "41FFAF52-24BC-4CC2-9561-9A80084AB81C"
    )

    static let claude = EmbeddedSite(
        id: "claude",
        name: "Claude",
        home: "https://claude.ai/",
        domains: ["claude.ai"],
        signInPages: [
            // The sign-in page, and the page an emailed sign-in link opens.
            PageMatch(host: "claude.ai", pathPrefixes: ["/login", "/magic-link"])
        ],
        dataStoreID: "D050011F-C6B0-4941-A505-FDEBE8CBF783"
    )

    /// In the order the Assistant shows them.
    static let all = [chatGPT, claude]
}
