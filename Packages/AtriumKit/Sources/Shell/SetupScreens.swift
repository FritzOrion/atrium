import DesignSystem
import Encryption
import SwiftUI
import Sync

/// Which screens get this device ready to use, over Atrium's windows.
enum SetupScreens: Hashable {
    /// Signing in to sync. It comes first, because the sync service can then answer what encryption would ask the owner.
    case signIn
    /// The key and the recovery code.
    case encryption
}

extension AppModel {
    /// The screens that show over Atrium's windows, if any.
    var setupScreens: SetupScreens? {
        if sync?.signIn?.screen(in: .window) != nil { return .signIn }
        // Signing in may answer the question about another device, so it waits while Settings has that screen.
        let isSigningIn = sync?.signIn?.screen(in: .settings) != nil
        guard let screen = encryption?.screen(in: .window), !(isSigningIn && screen == .ask) else { return nil }
        return .encryption
    }

    /// Whether the owner may put them aside, by swiping them away or pressing Escape.
    var canCloseSetupScreens: Bool {
        switch setupScreens {
        case .signIn: sync?.signIn?.isWorking == false
        case .encryption: encryption?.canClose(in: .window) == true
        case nil: false
        }
    }

    /// Puts them aside, if they may be.
    func closeSetupScreens() {
        switch setupScreens {
        case .signIn: sync?.signIn?.putOff()
        case .encryption: encryption?.close(in: .window)
        case nil: break
        }
    }
}

extension View {
    /// Shows the screens that get this device ready over a window. They share one sheet, so one follows the other without it
    /// closing in between.
    func setupScreens(of app: AppModel) -> some View {
        atriumScreens(
            isPresented: app.setupScreens != nil, canClose: app.canCloseSetupScreens, close: app.closeSetupScreens
        ) {
            AtriumSteps(app.setupScreens, id: \.self) { screens in
                switch screens {
                case .signIn:
                    if let signIn = app.sync?.signIn { SignInScreenView(model: signIn, place: .window) }
                case .encryption:
                    if let encryption = app.encryption { EncryptionScreenView(model: encryption, place: .window) }
                }
            }
        }
    }
}
