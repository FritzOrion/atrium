import DesignSystem
import SwiftUI

#if os(iOS)
import UIKit
#endif

/// The frame of every encryption screen: a way back, a glyph, the title and a sentence, the screen's own
/// content, and its actions at the bottom, over the canvas.
///
/// At accessibility text sizes the actions would cover much of the screen, so they scroll with the content,
/// after it, instead.
struct ScreenLayout<Content: View, Actions: View>: View {
    var back: BackAction?
    var glyph: String?
    let title: String
    let message: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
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
struct BackAction {
    let title: String
    let systemImage: String?
    let action: () -> Void

    /// Back to the step before.
    static func back(_ action: @escaping () -> Void) -> BackAction {
        BackAction(title: "Back", systemImage: "chevron.left", action: action)
    }

    /// Stops what the screen is for.
    static func cancel(_ action: @escaping () -> Void) -> BackAction {
        BackAction(title: "Cancel", systemImage: nil, action: action)
    }
}

/// A button's title, with a spinner beside it while its step is under way.
struct WorkingLabel: View {
    let title: String
    let isWorking: Bool
    @Environment(\.atriumStyle) private var style

    init(_ title: String, isWorking: Bool) {
        self.title = title
        self.isWorking = isWorking
    }

    var body: some View {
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
struct WideLabel: View {
    let title: String
    var systemImage: String?

    init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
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

/// The kind of device Atrium runs on, for words such as "on this iPhone".
enum DeviceName {
    @MainActor static var current: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}
