import SwiftUI

/// The frame of a screen that asks the owner for one thing, such as signing in: a way back, a glyph, the title and a
/// sentence, the screen's own content, and its actions at the bottom, over the canvas.
///
/// At accessibility text sizes the actions would cover much of the screen, so they scroll with the content,
/// after it, instead.
public struct AtriumScreenLayout<Content: View, Actions: View>: View {
    private let back: AtriumBackAction?
    private let glyph: String?
    private let title: String
    private let message: String
    private let content: Content
    private let actions: Actions
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(
        back: AtriumBackAction? = nil, glyph: String? = nil, title: String, message: String,
        @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions
    ) {
        self.back = back
        self.glyph = glyph
        self.title = title
        self.message = message
        self.content = content()
        self.actions = actions()
    }

    public var body: some View {
        let spacing = style.theme.spacing
        let inset = spacing.contentInset(compact: isCompact)
        let pinsActions = !typeSize.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: spacing.large) {
                if let back {
                    Button(action: back.action) {
                        if let systemImage = back.systemImage {
                            Label(back.title, systemImage: systemImage)
                        } else {
                            Text(back.title)
                        }
                    }
                    .buttonStyle(.atriumLink())
                }
                header
                content
                if !pinsActions {
                    actionStack
                }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, spacing.large)
            .frame(maxWidth: style.theme.metrics.readableMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // The bar stays, empty when the actions scroll, so the content keeps its identity when the text size
        // changes.
        .safeAreaBar(edge: .bottom) {
            if pinsActions {
                actionStack
                    .padding(.horizontal, inset)
                    .padding(.vertical, spacing.medium)
                    .frame(maxWidth: style.theme.metrics.readableMaxWidth)
                    .frame(maxWidth: .infinity)
            }
        }
        .background { AtriumCanvasBackground() }
    }

    private var actionStack: some View {
        VStack(spacing: style.theme.spacing.small) {
            actions
        }
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        let spacing = style.theme.spacing
        return VStack(alignment: .leading, spacing: spacing.small) {
            if let glyph {
                AtriumModuleGlyph(systemImage: glyph, accent: .today)
                    .padding(.bottom, spacing.xSmall)
            }
            Text(title)
                .font(.atrium(.title1))
                .foregroundStyle(style.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.atrium(.body))
                .foregroundStyle(style.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The way back from a screen, at its top.
public struct AtriumBackAction {
    let title: String
    let systemImage: String?
    let action: () -> Void

    /// Back to the step before.
    public static func back(_ action: @escaping () -> Void) -> AtriumBackAction {
        AtriumBackAction(title: "Back", systemImage: "chevron.left", action: action)
    }

    /// Stops what the screen is for.
    public static func cancel(_ action: @escaping () -> Void) -> AtriumBackAction {
        AtriumBackAction(title: "Cancel", systemImage: nil, action: action)
    }
}

/// A button's title, with a spinner beside it while its step is under way.
public struct AtriumWorkingLabel: View {
    private let title: String
    private let isWorking: Bool
    @Environment(\.atriumStyle) private var style

    public init(_ title: String, isWorking: Bool) {
        self.title = title
        self.isWorking = isWorking
    }

    public var body: some View {
        HStack(spacing: style.theme.spacing.small) {
            if isWorking {
                ProgressView()
                    .controlSize(.small)
            }
            Text(title)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A full-width title for a button at the bottom of a screen.
public struct AtriumWideLabel: View {
    private let title: String
    private let systemImage: String?

    public init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
