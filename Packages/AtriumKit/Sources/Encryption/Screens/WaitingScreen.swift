import DesignSystem
import SwiftUI

/// Waiting for the key to come from another device through iCloud Keychain. Atrium looks for it every few seconds,
/// and this screen closes when it arrives.
struct WaitingScreen: View {
    let model: EncryptionModel
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        AtriumScreenLayout(
            back: .back(model.backToQuestion),
            glyph: "key.horizontal",
            title: "Waiting for your key",
            message: "Your key comes to this \(DeviceName.current) through iCloud Keychain. It usually takes a minute "
                + "or two."
        ) {
            AtriumCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ThingToCheck("Signed in to iCloud")
                    divider
                    ThingToCheck("iCloud Keychain is on", detail: Self.keychainSetting)
                    divider
                    ThingToCheck("Your other device is unlocked and online")
                }
            }
            HStack(spacing: spacing.small) {
                ProgressView()
                    .controlSize(.small)
                Text("Atrium keeps checking")
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } actions: {
            Button(action: model.showRecovery) {
                AtriumWideLabel("Use my recovery code")
            }
            .buttonStyle(.atriumSecondary)
            Button("Look around meanwhile", action: model.hideWaitingScreen)
                .buttonStyle(.atriumLink())
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(style.separator)
            .frame(height: 1)
            .padding(.leading, style.theme.spacing.cardPadding)
    }

    /// Where the owner turns iCloud Keychain on.
    private static var keychainSetting: String {
        #if os(macOS)
        "System Settings › your name › iCloud › Passwords"
        #else
        "Settings › your name › iCloud › Passwords"
        #endif
    }
}

/// Something the owner can check while Atrium waits. Atrium can't see these for itself yet, so each has an empty
/// circle.
private struct ThingToCheck: View {
    let title: String
    let detail: String?
    @Environment(\.atriumStyle) private var style

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        let spacing = style.theme.spacing
        HStack(alignment: .firstTextBaseline, spacing: spacing.small) {
            Image(systemName: "circle")
                .font(.atrium(.body))
                .foregroundStyle(style.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.xxSmall) {
                Text(title)
                    .font(.atrium(.body))
                    .foregroundStyle(style.textPrimary)
                if let detail {
                    Text(detail)
                        .font(.atrium(.footnote))
                        .foregroundStyle(style.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, spacing.cardPadding)
        .padding(.vertical, spacing.small)
        .accessibilityElement(children: .combine)
    }
}
