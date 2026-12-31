import DesignSystem
import Sealing
import SwiftUI

#if os(iOS)
import UIKit
#endif

/// The new recovery code, in 7 numbered groups, with how to keep it. Atrium shows a code only while it's new.
struct RecoveryCodeScreen: View {
    let model: EncryptionModel
    let newCode: NewCode
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumScreenLayout(
            back: newCode.canCancel ? .cancel(model.cancelNewCode) : nil,
            title: "Your recovery code",
            message: message
        ) {
            CodeGroupsCard(code: newCode.code)
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                CodeNote(
                    isAdvice: true,
                    lead: "Write it down or print it,",
                    rest: "and keep the paper somewhere safe."
                )
                CodeNote(
                    isAdvice: false,
                    lead: "Not in Notes, Photos or Passwords.",
                    rest: "They sync through iCloud, so you could lose them along with your key."
                )
            }
        } actions: {
            Button {
                RecoveryCodePrinter.print(newCode.code)
            } label: {
                AtriumWideLabel("Print", systemImage: "printer")
            }
            .buttonStyle(.atriumSecondary)
            Button {
                model.codeWrittenDown()
            } label: {
                AtriumWideLabel("I've written it down")
            }
            .buttonStyle(.atriumPrimary(.today))
        }
        .modifier(ScreenshotWarning())
    }

    var message: String {
        let message =
            "If you ever lose iCloud Keychain, this code is the only way to open your data on a new device. "
            + "Atrium shows it only now."
        return switch model.oldCode {
        case nil: message
        case .stops: message + " Your old code stops working when you finish."
        case .mayOpenMissingKey:
            message + " Keep your older codes too. One of them may open a key that's missing here."
        case .neededUntilSynced: message + " Keep your old code until this device has synced."
        }
    }
}

/// The code's 7 groups, numbered, on a card. They hide while Atrium isn't in front, so the app switcher's picture
/// of it never holds the code, and on iPhone and iPad while the screen is recorded or shared.
struct CodeGroupsCard: View {
    let code: RecoveryCode
    @Environment(\.atriumStyle) private var style
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.isSceneCaptured) private var isCaptured
    #else
    private let isCaptured = false
    #endif

    var body: some View {
        AtriumCard {
            if isCaptured {
                hidden("Hidden while your screen is recorded or shared.")
            } else if scenePhase != .active {
                hidden("Hidden while Atrium isn't in front.")
            } else {
                groups
            }
        }
    }

    /// Two columns, or one at accessibility text sizes, read across: 1 and 2, then 3 and 4.
    private var groups: some View {
        let spacing = style.theme.spacing
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        let rows = stride(from: 0, to: RecoveryCode.groupCount, by: columns).map { start in
            Array(start..<min(start + columns, RecoveryCode.groupCount))
        }
        return Grid(alignment: .leading, horizontalSpacing: spacing.xLarge, verticalSpacing: spacing.medium) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { index in
                        CodeGroup(number: index + 1, characters: code.groups[index])
                    }
                }
            }
        }
    }

    private func hidden(_ reason: String) -> some View {
        Label(reason, systemImage: "eye.slash")
            .font(.atrium(.body))
            .foregroundStyle(style.textSecondary)
            .frame(maxWidth: .infinity, minHeight: style.theme.metrics.minimumHitTarget * 3)
    }
}

/// One numbered group of a code. VoiceOver spells it out.
struct CodeGroup: View {
    let number: Int
    let characters: String
    @Environment(\.atriumStyle) private var style

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: style.theme.spacing.small) {
            Text(number, format: .number)
                .font(.atrium(.caption))
                .monospacedDigit()
                .foregroundStyle(style.textSecondary)
            Text(characters)
                .font(.atrium(.codeDisplay))
                .foregroundStyle(style.textPrimary)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Group \(number)")
        .accessibilityValue(Text(characters).speechSpellsOutCharacters())
    }
}

/// What to do, or not do, with the code. The words say which, so the mark's color is never the only signal.
struct CodeNote: View {
    let isAdvice: Bool
    let lead: String
    let rest: String
    @Environment(\.atriumStyle) private var style

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: style.theme.spacing.small) {
            Image(systemName: isAdvice ? "checkmark" : "xmark")
                .font(.atrium(.callout).weight(.bold))
                .foregroundStyle(style.status(isAdvice ? .success : .danger))
                .accessibilityHidden(true)
            Text("\(Text(lead).fontWeight(.semibold).foregroundStyle(style.textPrimary)) \(rest)")
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// On iPhone and iPad, a screenshot of the code goes to Photos, which syncs through iCloud, so Atrium asks for it
/// to be deleted.
struct ScreenshotWarning: ViewModifier {
    @State private var tookScreenshot = false

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .onReceive(Self.screenshots) { _ in tookScreenshot = true }
            .alert("Delete that screenshot", isPresented: $tookScreenshot) {
                Button("OK") {}
            } message: {
                Text(Self.advice)
            }
        #else
        content
        #endif
    }

    #if os(iOS)
    private static var screenshots: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)
    }

    private static let advice =
        "Screenshots go to Photos, which syncs through iCloud, so you could lose it along with your key. "
        + "Keep the code on paper."
    #endif
}
