import DesignSystem
import SwiftUI

/// Waiting for the key to come from another device through iCloud Keychain. HQ looks for it every few seconds,
/// and this screen closes when it arrives.
struct WaitingScreen: View {
    let model: EncryptionModel
    @Environment(\.hqStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        ScreenLayout(
            back: .back(model.backToQuestion),
            glyph: "key.horizontal",
            title: "Waiting for your key",
            message: "Your key comes to this \(DeviceName.current) through iCloud Keychain. It usually takes a minute "
                + "or two."
        ) {
            HQCard(padding: 0) {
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
                Text("HQ keeps checking")
                    .font(.hq(.callout))
                    .foregroundStyle(style.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } actions: {
            Button(action: model.showRecovery) {
                WideLabel("Use my recovery code")
            }
            .buttonStyle(.hqSecondary)
            Button("Look around meanwhile", action: model.hideWaitingScreen)
                .buttonStyle(.hqLink())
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

/// Something the owner can check while HQ waits. HQ can't see these for itself yet, so each has an empty
/// circle.
private struct ThingToCheck: View {
    let title: String
    let detail: String?
    @Environment(\.hqStyle) private var style

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        let spacing = style.theme.spacing
        HStack(alignment: .firstTextBaseline, spacing: spacing.small) {
            Image(systemName: "circle")
                .font(.hq(.body))
                .foregroundStyle(style.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.xxSmall) {
                Text(title)
                    .font(.hq(.body))
                    .foregroundStyle(style.textPrimary)
                if let detail {
                    Text(detail)
                        .font(.hq(.footnote))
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
