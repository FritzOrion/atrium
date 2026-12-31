import DesignSystem
import SwiftUI

/// The screen for getting in that the model asks for in `place`.
public struct SignInScreenView: View {
    private let model: SignInModel
    private let place: SignInModel.Place

    public init(model: SignInModel, place: SignInModel.Place) {
        self.model = model
        self.place = place
    }

    public var body: some View {
        AtriumSteps(model.screen(in: place), id: \.self) { screen in
            switch screen {
            case .signIn: SignInScreen(model: model)
            case .setUp: SetUpScreen(model: model)
            }
        }
    }
}

extension View {
    /// Shows the screens for getting in over Settings, for an owner who asked for them there.
    func signInScreensInSettings(_ model: SignInModel?) -> some View {
        atriumScreens(
            isPresented: model?.screen(in: .settings) != nil, canClose: model?.isWorking == false,
            close: { model?.putOff() }
        ) {
            if let model { SignInScreenView(model: model, place: .settings) }
        }
    }
}

/// Signing in with the passkey, on every device but the first.
private struct SignInScreen: View {
    let model: SignInModel
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumScreenLayout(
            glyph: "arrow.triangle.2.circlepath",
            title: "Sign in to sync",
            message: "Your notes, tasks and the rest come to this \(DeviceName.current) from your other devices."
        ) {
            AtriumCard {
                VStack(alignment: .leading, spacing: style.theme.spacing.xSmall) {
                    Text("You sign in once")
                        .font(.atrium(.cardTitle))
                        .foregroundStyle(style.textPrimary)
                    Text(
                        "\(unlockMethod) unlocks the passkey you already have in iCloud Keychain. There's no password."
                    )
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            ProblemLabel(model: model, screen: .signIn)
        } actions: {
            Button {
                Task { await model.signIn() }
            } label: {
                AtriumWorkingLabel("Sign in with passkey", isWorking: model.isWorking)
            }
            .buttonStyle(.atriumPrimary(.today))
            Button(action: model.putOff) {
                AtriumWideLabel("Not now")
            }
            .buttonStyle(.atriumSecondary)
            Button("This is my first device", action: model.startSettingUp)
                .buttonStyle(.atriumLink())
        }
        .disabled(model.isWorking)
    }

    /// At the start of a sentence, such as "Your passcode".
    private var unlockMethod: String {
        model.unlockMethod.prefix(1).uppercased() + model.unlockMethod.dropFirst()
    }
}

/// Making the passkey with a setup code, on the first device.
struct SetUpScreen: View {
    let model: SignInModel
    @State private var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameter text: What the field starts with. Snapshot tests pass some.
    init(model: SignInModel, text: String = "") {
        self.model = model
        _text = State(initialValue: text)
    }

    var body: some View {
        AtriumScreenLayout(
            title: "Set up sync",
            message: "You do this once, on your first device. It makes the passkey that signs in all the others."
        ) {
            AtriumCard {
                VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                    Text("Setup code")
                        .font(.atrium(.callout))
                        .foregroundStyle(style.textSecondary)
                        .accessibilityHidden(true)
                    // On one line, Return sends it. Large text needs more, or the start of the code scrolls away.
                    AtriumCodeField(
                        "Setup code", text: $text, isFocused: isFocused, isWrong: isWrong,
                        allowsLines: typeSize.isAccessibilitySize
                    )
                    .focused($isFocused)
                    .submitLabel(.go)
                    .onSubmit(setUp)
                    ProblemLabel(model: model, screen: .setUp)
                    if model.problem == nil {
                        Text(
                            """
                            To get a code, run \(Text("make sync-setup-code").font(.atrium(.code))) in Atrium's project \
                            folder. It works once, for an hour.
                            """
                        )
                        .font(.atrium(.footnote))
                        .foregroundStyle(style.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } actions: {
            Button(action: setUp) {
                AtriumWorkingLabel("Make my passkey", isWorking: model.isWorking)
            }
            .buttonStyle(.atriumPrimary(.today))
            .disabled(text.isEmpty)
            Button("Back", action: model.backToSignIn)
                .buttonStyle(.atriumLink())
        }
        .disabled(model.isWorking)
        .onAppear { isFocused = true }
        .onChange(of: isWrong) {
            // Return and being disabled both take the keyboard from the field, and the owner types the code again.
            if isWrong { isFocused = true }
        }
        .onChange(of: text) { model.clearProblem() }
    }

    private var isWrong: Bool {
        [.notACode, .signIn(.wrongCode)].contains(model.problem)
    }

    private func setUp() {
        guard !text.isEmpty else { return }
        Task { await model.setUp(typed: text) }
    }
}

/// Why the last try didn't work, if it's worth a word.
private struct ProblemLabel: View {
    let model: SignInModel
    let screen: SignInModel.Screen

    var body: some View {
        if let problem = model.problem, let message = problem.message(on: screen, device: DeviceName.current) {
            AtriumStatusLabel(message, kind: problem.kind)
        }
    }
}
