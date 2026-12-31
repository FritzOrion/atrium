import DesignSystem
import SwiftUI

/// Typing the recovery code, to get the key back when it doesn't arrive through iCloud Keychain.
struct RecoverScreen: View {
    let model: EncryptionModel
    @State private var text: String
    @State private var error: EncryptionError?

    /// - Parameters:
    ///   - text: What the field starts with. Snapshot tests pass some.
    ///   - error: What's wrong with it, for snapshot tests.
    init(model: EncryptionModel, text: String = "", error: EncryptionError? = nil) {
        self.model = model
        _text = State(initialValue: text)
        _error = State(initialValue: error)
    }

    var body: some View {
        AtriumScreenLayout(
            back: .back(model.backToWaiting),
            title: "Enter your recovery code",
            message: "The 28 characters from your paper. Capitals, spaces and dashes don't matter."
        ) {
            RecoveryCodeField(text: $text, error: error)
        } actions: {
            Button {
                Task { await unlock() }
            } label: {
                AtriumWorkingLabel("Unlock", isWorking: model.isWorking)
            }
            .buttonStyle(.atriumPrimary(.today))
            .disabled(text.isEmpty)
        }
        .disabled(model.isWorking)
        .onChange(of: text) { error = nil }
    }

    private func unlock() async {
        do throws(EncryptionError) {
            try await model.recover(typed: text)
        } catch {
            self.error = error
        }
    }
}

/// A card with a field for the 28 characters of a recovery code, and what's wrong under it.
struct RecoveryCodeField: View {
    @Binding var text: String
    let error: EncryptionError?
    @FocusState private var isFocused: Bool
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                AtriumCodeField(
                    "Recovery code",
                    text: $text,
                    isFocused: isFocused,
                    isWrong: error != nil,
                    allowsLines: true
                )
                .focused($isFocused)
                if let error {
                    AtriumStatusLabel(error.message, kind: .warning)
                }
            }
        }
        .onAppear { isFocused = true }
        .onChange(of: error) {
            // The field lost the keyboard while Atrium tried the code, and the owner types it again.
            if error != nil { isFocused = true }
        }
    }
}
