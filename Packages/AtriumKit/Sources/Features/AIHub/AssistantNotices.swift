import DesignSystem
import EmbeddedSites
import SwiftUI
import WebEmbedding

/// What the Assistant tells the owner above the page: their question from ⌘K, a page that couldn't load, and
/// whose page it is when it's another website's.
struct AssistantNotices: View {
    let tab: WebTab
    @Binding var question: String?
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact

    var body: some View {
        let spacing = style.theme.spacing
        let banners = question != nil || tab.problem != nil
        VStack(spacing: 0) {
            if banners {
                VStack(spacing: spacing.small) {
                    if let question {
                        questionBanner(question)
                    }
                    if let problem = tab.problem {
                        problemBanner(problem)
                    }
                }
                .frame(maxWidth: style.theme.metrics.readableMaxWidth)
                .padding(.horizontal, spacing.contentInset(compact: isCompact))
                .padding(.vertical, spacing.small)
            }
            if let host = tab.page?.foreignHost {
                AddressBar(host: host)
            }
        }
    }

    private func questionBanner(_ question: String) -> some View {
        AtriumBanner(
            "Your question",
            message:
                "Atrium can't type into \(tab.site.name), so copy your question and paste it into the chat: “\(question)”",
            systemImage: "text.bubble",
            kind: .info,
            actionTitle: "Copy",
            action: {
                Pasteboard.copy(question)
                self.question = nil
            },
            dismiss: { self.question = nil }
        )
    }

    private func problemBanner(_ problem: WebTab.Problem) -> some View {
        switch problem {
        case .couldNotLoad(let reason):
            AtriumBanner(
                "\(tab.site.name) couldn't load",
                message: reason,
                systemImage: "wifi.exclamationmark",
                kind: .warning,
                actionTitle: "Try Again"
            ) { tab.reload() }
        case .stoppedWorking:
            AtriumBanner(
                "\(tab.site.name) stopped working",
                message: "The page stopped twice in a short time, so Atrium waits for you before loading it again.",
                systemImage: "exclamationmark.triangle",
                kind: .warning,
                actionTitle: "Reload"
            ) { tab.reload() }
        }
    }
}

/// Whose page the tab shows when it's another website's, such as Apple's sign-in, so the owner always knows
/// where they're typing.
struct AddressBar: View {
    let host: String
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        HStack(spacing: spacing.xSmall) {
            Image(systemName: "globe")
                .accessibilityHidden(true)
            Text(host)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.atrium(.callout))
        .foregroundStyle(style.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, spacing.xSmall)
        .padding(.horizontal, spacing.medium)
        .background(style.chipFill)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Page from \(host)")
    }
}

/// Copies text for the owner to paste.
enum Pasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
