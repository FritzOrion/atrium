import Core
import DesignSystem
import EmbeddedSites
import ModuleKit
import SwiftUI

/// The Assistant: ChatGPT and Claude in tabs, each signed in with the owner's own account (spike C1). The
/// assistant that knows Atrium arrives in Phase 2.
///
/// Links:
/// - `atrium://assistant/chatgpt` and `atrium://assistant/claude` show a site.
/// - `atrium://assistant?q=…` shows a question the owner asked from ⌘K, to copy into a chat: Atrium never types into
///   the sites.
public struct AssistantModule: AtriumModule {
    public let descriptor = ModuleDescriptor(
        id: .assistant,
        title: "Assistant",
        accent: .assistant,
        group: .main,
        order: 1,
        phonePlacement: .assistant,
        summary: "Your ChatGPT and Claude accounts, plus an assistant that knows what's in Atrium."
    )

    let sites: [EmbeddedSite]
    /// The record of the tabs' sign-ins. Every window's tabs share it.
    let log: SignInLog

    /// `log` is for tests and screenshots: the app keeps the record on the device. Making the module reads
    /// nothing; the log reads its file once a tab needs it.
    public init(log: SignInLog = SignInLog(.device)) {
        self.init(sites: ChatSites.all, log: log)
    }

    init(sites: [EmbeddedSite], log: SignInLog) {
        precondition(!sites.isEmpty, "The Assistant needs a site to show")
        self.sites = sites
        self.log = log
    }

    public func rootView(context: ModuleContext) -> AnyView {
        AnyView(AssistantView(sites: sites, log: log, request: context.request))
    }

    /// "Open ChatGPT" and "Open Claude".
    public func paletteCommands(context: ModuleContext) -> [PaletteCommand] {
        sites.map { site in
            PaletteCommand(
                id: "open.\(site.id)",
                title: "Open \(site.name)",
                systemImage: descriptor.systemImage,
                accent: descriptor.accent,
                section: .goTo,
                keywords: ["assistant", "chat", "AI"]
            ) { context.navigate(Route(descriptor.id, path: [site.id])) }
        }
    }

    /// The site a link asks for, by its ID. Showing a site is safe whoever asks, so a link from outside Atrium
    /// may choose one too.
    static func site(in request: RouteRequest?, among sites: [EmbeddedSite]) -> EmbeddedSite? {
        guard let id = request?.route.path.first?.lowercased() else { return nil }
        return sites.first { $0.id == id }
    }

    /// The question the owner asked from ⌘K (`?q=` in the link), if any. A question in a link from outside
    /// Atrium isn't the owner's own, so it isn't shown as theirs (CLAUDE.md, rule 5).
    static func question(in request: RouteRequest?) -> String? {
        guard let request, request.origin == .inApp else { return nil }
        let question = request.route.query["q"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return question.isEmpty ? nil : question
    }
}
