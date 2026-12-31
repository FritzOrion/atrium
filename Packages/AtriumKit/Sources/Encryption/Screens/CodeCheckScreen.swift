import DesignSystem
import SwiftUI

/// Typing two groups of the new code back. Only after this does Atrium save the copy of the keys the code locks.
struct CodeCheckScreen: View {
    let model: EncryptionModel
    let newCode: NewCode
    @State private var typed: [String]
    @State private var error: EncryptionError?
    @FocusState private var focused: Int?
    @Environment(\.atriumStyle) private var style

    /// - Parameters:
    ///   - typed: What the fields start with. Snapshot tests pass some.
    ///   - error: What's wrong with it, for snapshot tests.
    init(model: EncryptionModel, newCode: NewCode, typed: [String]? = nil, error: EncryptionError? = nil) {
        self.model = model
        self.newCode = newCode
        _typed = State(initialValue: typed ?? newCode.checkedGroups.map { _ in "" })
        _error = State(initialValue: error)
    }

    var body: some View {
        let spacing = style.theme.spacing
        AtriumScreenLayout(
            back: newCode.canCancel ? .cancel(model.cancelNewCode) : nil,
            title: "Check your code",
            message: "Type two groups from your paper, to make sure it's written down right."
        ) {
            AtriumCard {
                VStack(alignment: .leading, spacing: spacing.medium) {
                    ForEach(newCode.checkedGroups.indices, id: \.self) { position in
                        field(position)
                    }
                }
            }
            if let error {
                AtriumStatusLabel(error.message, kind: .warning)
            }
        } actions: {
            Button {
                Task { await finish() }
            } label: {
                AtriumWorkingLabel("Finish", isWorking: model.isWorking)
            }
            .buttonStyle(.atriumPrimary(.today))
            .disabled(typed.contains(where: \.isEmpty))
            Button("Show the code again", action: model.showCodeAgain)
                .buttonStyle(.atriumLink())
        }
        .disabled(model.isWorking)
        .onAppear { focused = 0 }
        .onChange(of: wrongGroups) {
            // The fields lost the keyboard while Atrium checked, and the owner types the wrong ones again.
            if let wrong = newCode.checkedGroups.firstIndex(where: wrongGroups.contains) { focused = wrong }
        }
        .onChange(of: typed) { error = nil }
    }

    private func field(_ position: Int) -> some View {
        let title = "Group \(newCode.checkedGroups[position] + 1)"
        return VStack(alignment: .leading, spacing: style.theme.spacing.xSmall) {
            Text(title)
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
                .accessibilityHidden(true)
            AtriumCodeField(
                title,
                text: $typed[position],
                isFocused: focused == position,
                isWrong: wrongGroups.contains(newCode.checkedGroups[position])
            )
            .focused($focused, equals: position)
            .submitLabel(position == typed.count - 1 ? .done : .next)
            .onSubmit {
                if position < typed.count - 1 {
                    focused = position + 1
                } else {
                    Task { await finish() }
                }
            }
        }
    }

    /// The groups the last try got wrong, which the fields outline. The message under them names them too.
    private var wrongGroups: [Int] {
        guard case .groupsDontMatch(let groups) = error else { return [] }
        return groups
    }

    private func finish() async {
        guard !typed.contains(where: \.isEmpty) else { return }
        do throws(EncryptionError) {
            try await model.finishNewCode(typedGroups: typed)
        } catch {
            self.error = error
        }
    }
}
