import DesignSystem
import SwiftUI

/// Where the encryption screens show: over the app's windows, or over Settings, for a new code made there.
public enum EncryptionScreenPlace: Sendable {
    case window
    case settings
}

/// The step of setting up or recovering that the model asks for in `place`.
public struct EncryptionScreenView: View {
    private let model: EncryptionModel
    private let place: EncryptionScreenPlace

    public init(model: EncryptionModel, place: EncryptionScreenPlace) {
        self.model = model
        self.place = place
    }

    public var body: some View {
        AtriumSteps(model.screen(in: place), id: Step.init) { screen in
            switch screen {
            case .ask: AskScreen(model: model)
            case .code(let newCode): RecoveryCodeScreen(model: model, newCode: newCode)
            case .check(let newCode): CodeCheckScreen(model: model, newCode: newCode)
            case .waiting: WaitingScreen(model: model)
            case .recover: RecoverScreen(model: model)
            }
        }
    }

    private enum Step: Hashable {
        case ask, code, check, waiting, recover

        init(_ screen: EncryptionModel.Screen) {
            switch screen {
            case .ask: self = .ask
            case .code: self = .code
            case .check: self = .check
            case .waiting: self = .waiting
            case .recover: self = .recover
            }
        }
    }
}

extension EncryptionModel {
    /// The screen the model asks for in `place`, if any.
    public func screen(in place: EncryptionScreenPlace) -> Screen? {
        switch place {
        case .window: screen
        case .settings: settingsScreen
        }
    }

    /// Whether the owner may put the screen in `place` aside, by swiping it away or pressing Escape.
    public func canClose(in place: EncryptionScreenPlace) -> Bool {
        switch screen(in: place) {
        case .waiting: true
        case .code(let newCode), .check(let newCode): newCode.canCancel
        case .ask, .recover, nil: false
        }
    }

    /// Puts the screen in `place` aside, if it may be.
    public func close(in place: EncryptionScreenPlace) {
        switch screen(in: place) {
        case .waiting: hideWaitingScreen()
        case .code, .check: cancelNewCode()
        case .ask, .recover, nil: break
        }
    }
}

extension View {
    /// Shows a new code that was asked for in Settings over this view.
    func encryptionScreensInSettings(_ model: EncryptionModel) -> some View {
        atriumScreens(
            isPresented: model.screen(in: .settings) != nil, canClose: model.canClose(in: .settings),
            close: { model.close(in: .settings) }
        ) {
            EncryptionScreenView(model: model, place: .settings)
        }
    }
}
