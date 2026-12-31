import DesignSystem
import SwiftUI

/// "Have you used Atrium on another device?" A device with no key asks once, so that two separate keys don't split
/// the owner's data.
struct AskScreen: View {
    let model: EncryptionModel
    @State private var error: EncryptionError?
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        AtriumScreenLayout(
            glyph: "lock",
            title: "Set up encryption",
            message:
                "Atrium locks your journal, tasks, notes and the rest on this \(DeviceName.current) before anything "
                + "leaves it. Only your devices hold the key."
        ) {
            AtriumCard {
                VStack(alignment: .leading, spacing: spacing.xSmall) {
                    Text("Have you used Atrium on another device?")
                        .font(.atrium(.cardTitle))
                        .foregroundStyle(style.textPrimary)
                    Text("If you have, Atrium waits for the key you already have instead of making a new one.")
                        .font(.atrium(.callout))
                        .foregroundStyle(style.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                AtriumStatusLabel(error.message, kind: .warning)
            }
        } actions: {
            Button {
                Task { await setUp() }
            } label: {
                AtriumWorkingLabel("No, this is my first", isWorking: model.isWorking)
            }
            .buttonStyle(.atriumPrimary(.today))
            Button {
                model.waitForKey()
            } label: {
                AtriumWideLabel("Yes, I have")
            }
            .buttonStyle(.atriumSecondary)
            Text("Not sure? Choose “Yes, I have”. Waiting is always safe.")
                .font(.atrium(.footnote))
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
