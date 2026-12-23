import Core
import DesignSystem
import EmbeddedSites
import ModuleKit
import SwiftUI
import WebEmbedding

/// The Assistant's screen: a switch between the sites at the top, and the chosen site's page below it.
///
/// Each window has its own tabs. Their sign-ins are shared, so a site signed in in one window is signed in
/// everywhere. The look is plain until its design is mocked up in Phase 1B.
struct AssistantView: View {
    let sites: [EmbeddedSite]
    let log: SignInLog
    let request: RouteRequest?

    @State private var tabs: [WebTab]
    /// The site showing, kept for each window.
    @SceneStorage("assistant.site") private var selectedID = ChatSites.chatGPT.id
    /// The owner's question from ⌘K, waiting to be copied into a chat.
    @State private var question: String?
    @State private var isShowingSignInTest = false
    @State private var isConfirmingForget = false

    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact
    // Presented views get Atrium's design settings again (CLAUDE.md, "Presented sheets").
    @Environment(\.atriumTheme) private var theme
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumForcedAccessibility) private var forced

    init(sites: [EmbeddedSite], log: SignInLog, request: RouteRequest?) {
        self.sites = sites
        self.log = log
        self.request = request
        _tabs = State(initialValue: sites.map { WebTab(site: $0, log: log) })
    }

    /// The tab showing. An unknown ID, as from an older version, shows the first site.
    private var tab: WebTab {
        tabs.first { $0.site.id == selectedID } ?? tabs[0]
    }

    var body: some View {
        let tab = tab
        VStack(spacing: 0) {
            AssistantNotices(tab: tab, question: $question)
            WebViewHost(tab.webView)
                .overlay {
                    if tab.page == nil && tab.problem == nil {
                        ProgressView()
                            .accessibilityLabel("Loading \(tab.site.name)")
                    }
                }
        }
        // Each site's page loads the first time it's shown.
        .task(id: tab.site.id) { tab.start() }
        .task(id: request?.id) { follow(request) }
        .navigationTitle("Assistant")
        .modifier(InlineTitle())
        .toolbar { toolbar(for: tab) }
        .sheet(item: popup(of: tab)) { popup in
            PopupSheet(popup: popup, siteName: tab.site.name) { tab.closePopup() }
                .atriumDesignRoot(theme: theme, phase: phase, forcing: forced)
        }
        .sheet(isPresented: $isShowingSignInTest) {
            SignInTestView(sites: sites, log: log)
                .atriumDesignRoot(theme: theme, phase: phase, forcing: forced)
        }
        .alert(refusalTitle(tab.refusal), isPresented: refusalShowing(tab), presenting: tab.refusal) { refusal in
            if refusal == .download {
                Button("Open in Browser") { tab.openInBrowser() }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { refusal in
            Text(refusalMessage(refusal, site: tab.site))
        }
        .alert(tab.dialog?.host ?? tab.site.name, isPresented: dialogShowing(tab), presenting: tab.dialog) { dialog in
            switch dialog.kind {
            case .alert:
                Button("OK") { dialog.answer(true) }
            case .confirm:
                Button("OK") { dialog.answer(true) }
                Button("Cancel", role: .cancel) { dialog.answer(false) }
            }
        } message: { dialog in
            Text(dialog.message)
        }
        .confirmationDialog(
            "Forget your \(tab.site.name) sign-in?",
            isPresented: $isConfirmingForget,
            titleVisibility: .visible
        ) {
            Button("Forget Sign-in", role: .destructive) {
                Task { await tab.forgetSignIn() }
            }
        } message: {
            Text(
                "Atrium deletes what keeps you signed in to \(tab.site.name) here, and its sign-in record. "
                    + "Your \(tab.site.name) account and chats aren't affected."
            )
        }
    }

    // MARK: Requests

    /// Shows the site a link asks for, and the owner's question from ⌘K.
    private func follow(_ request: RouteRequest?) {
        if let site = AssistantModule.site(in: request, among: sites) {
            selectedID = site.id
        }
        if let asked = AssistantModule.question(in: request) {
            question = asked
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(for tab: WebTab) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Site", selection: $selectedID) {
                ForEach(sites) { site in
                    Text(site.name).tag(site.id)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        if !isCompact {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.backward") { tab.goBack() }
                    .disabled(!tab.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                Button("Forward", systemImage: "chevron.forward") { tab.goForward() }
                    .disabled(!tab.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis.circle") {
                if isCompact {
                    // iPhone has no room for these in the bar. Swiping from the edge goes back and forward too.
                    Button("Back", systemImage: "chevron.backward") { tab.goBack() }
                        .disabled(!tab.canGoBack)
                    Button("Forward", systemImage: "chevron.forward") { tab.goForward() }
                        .disabled(!tab.canGoForward)
                    Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }
                }
                Button("Open in Browser", systemImage: "arrow.up.forward.app") { tab.openInBrowser() }
                Divider()
                Button("Sign-in Test", systemImage: "checklist") { isShowingSignInTest = true }
                Button("Forget Sign-in…", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                    isConfirmingForget = true
                }
            }
        }
    }

    // MARK: Presentations

    private func popup(of tab: WebTab) -> Binding<WebPopup?> {
        Binding(
            get: { tab.popup },
            set: { popup in
                if popup == nil { tab.closePopup() }
            }
        )
    }

    private func refusalShowing(_ tab: WebTab) -> Binding<Bool> {
        Binding(
            get: { tab.refusal != nil },
            set: { isShowing in
                if !isShowing { tab.refusal = nil }
            }
        )
    }

    /// Dismissing a page's dialog without an answer, as with Escape, answers Cancel.
    private func dialogShowing(_ tab: WebTab) -> Binding<Bool> {
        Binding(
            get: { tab.dialog != nil },
            set: { isShowing in
                if !isShowing { tab.dialog?.answer(false) }
            }
        )
    }

    private func refusalTitle(_ refusal: WebTab.Refusal?) -> String {
        switch refusal {
        case .googleSignIn: "Google sign-in doesn't work here"
        case .download: "Downloads don't work here yet"
        case nil: ""
        }
    }

    private func refusalMessage(_ refusal: WebTab.Refusal, site: EmbeddedSite) -> String {
        switch refusal {
        case .googleSignIn:
            "Google doesn't allow signing in inside apps. Sign in to \(site.name) with your email address "
                + "instead, the same one you use with Google, or with Apple if it's offered."
        case .download:
            "To save this file, open the page in your browser."
        }
    }
}

/// On iPhone and iPad the title stays small, so the switch between sites has the bar to itself.
private struct InlineTitle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbarTitleDisplayMode(.inline)
        #else
        content
        #endif
    }
}
