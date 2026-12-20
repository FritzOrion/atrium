import DesignSystem
import SwiftUI

/// "Have you used HQ on another device?" A device with no key asks once, so that two separate keys don't split
/// the owner's data.
struct AskScreen: View {
    let model: EncryptionModel
    @State private var error: EncryptionError?
    @Environment(\.hqStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        ScreenLayout(
            glyph: "lock",
            title: "Set up encryption",
            message: "HQ locks your journal, tasks, notes and the rest on this \(DeviceName.current) before anything "
                + "goes to iCloud. Only your devices hold the key."
        ) {
            HQCard {
                VStack(alignment: .leading, spacing: spacing.xSmall) {
                    Text("Have you used HQ on another device?")
                        .font(.hq(.cardTitle))
                        .foregroundStyle(style.textPrimary)
                    Text("If you have, HQ waits for the key you already have instead of making a new one.")
                        .font(.hq(.callout))
                        .foregroundStyle(style.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                HQStatusLabel(error.message, kind: .warning)
            }
        } actions: {
            Button {
                Task { await setUp() }
            } label: {
                WorkingLabel("No, this is my first", isWorking: model.isWorking)
            }
            .buttonStyle(.hqPrimary(.today))
            Button {
                model.waitForKey()
            } label: {
                WideLabel("Yes, I have")
            }
            .buttonStyle(.hqSecondary)
            Text("Not sure? Choose “Yes, I have”. Waiting is always safe.")
                .font(.hq(.footnote))
                .foregroundStyle(style.textSecondary)
                .multilineTextAlignment(.center)
        }
        .disabled(model.isWorking)
    }

    private func setUp() async {
        do throws(EncryptionError) {
            try await model.setUpFirstDevice()
            error = nil
        } catch {
            self.error = error
        }
    }
}
