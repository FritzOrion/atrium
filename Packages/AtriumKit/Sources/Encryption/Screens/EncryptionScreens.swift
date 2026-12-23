import Core
import DesignSystem
import SwiftUI

/// Where the encryption screens show: over the app's windows, or over Settings, for a new code made there.
public enum EncryptionScreenPlace: Sendable {
    case window
    case settings
}

/// The step of setting up or recovering that the model asks for in `place`.
///
/// It keeps showing the last step while it closes, so a closing sheet never goes blank.
struct EncryptionScreenView: View {
    let model: EncryptionModel
    let place: EncryptionScreenPlace
    @State private var lastScreen: EncryptionModel.Screen?
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let current = model.screen(in: place)
        ZStack {
            if let screen = current ?? lastScreen {
                view(for: screen)
                    // Each step crossfades into the next, so nothing slides, with or without Reduce Motion.
                    .id(Step(screen))
                    .transition(.opacity)
            }
        }
        .animation(style.animation(.standard), value: current.map(Step.init))
        .onChange(of: current, initial: true) { _, screen in
            if let screen { lastScreen = screen }
        }
    }

    @ViewBuilder
    private func view(for screen: EncryptionModel.Screen) -> some View {
        switch screen {
        case .ask: AskScreen(model: model)
        case .code(let newCode): RecoveryCodeScreen(model: model, newCode: newCode)
        case .check(let newCode): CodeCheckScreen(model: model, newCode: newCode)
        case .waiting: WaitingScreen(model: model)
        case .recover: RecoverScreen(model: model)
        }
    }

    /// Which step a screen is, apart from the code it shows, so a step's own state survives updates.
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
}

extension View {
    /// Shows the encryption screens over this view whenever `model` asks for them in `place`: full screen on
    /// iPhone, and in a centered window on iPad and the Mac.
    public func encryptionScreens(_ model: EncryptionModel?, in place: EncryptionScreenPlace) -> some View {
        modifier(EncryptionScreensPresentation(model: model, place: place))
    }
}

private struct EncryptionScreensPresentation: ViewModifier {
    let model: EncryptionModel?
    let place: EncryptionScreenPlace
    @Environment(\.atriumTheme) private var theme
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumForcedAccessibility) private var forced
    @Environment(\.atriumIsCompact) private var isCompact

    /// The window's size on the Mac.
    private static let macSize = (minWidth: 440.0, idealWidth: 520.0, minHeight: 480.0, idealHeight: 640.0)

    func body(content: Content) -> some View {
        // Both presentations stay attached, so the window's content keeps its identity when its width changes.
        #if os(iOS)
        content
            .fullScreenCover(isPresented: isPresented(when: isCompact)) { screens }
            .sheet(isPresented: isPresented(when: !isCompact)) {
                screens.presentationSizing(.form)
            }
        #else
        content
            .sheet(isPresented: isPresented(when: true)) {
                screens.frame(
                    minWidth: Self.macSize.minWidth,
                    idealWidth: Self.macSize.idealWidth,
                    minHeight: Self.macSize.minHeight,
                    idealHeight: Self.macSize.idealHeight
                )
            }
        #endif
    }

    @ViewBuilder
    private var screens: some View {
        if let model {
            EncryptionScreenView(model: model, place: place)
                .interactiveDismissDisabled(!canClose(model))
                // A presented view may not inherit Atrium's design settings everywhere, so it gets them again.
                .atriumDesignRoot(theme: theme, phase: phase, forcing: forced)
        }
    }

    private func isPresented(when layoutMatches: Bool) -> Binding<Bool> {
        Binding(
            get: { layoutMatches && model?.screen(in: place) != nil },
            set: { isPresented in
                guard !isPresented, let model else { return }
                close(model)
            }
        )
    }

    /// Whether swiping the screen away, or pressing Escape, may close it.
    private func canClose(_ model: EncryptionModel) -> Bool {
        switch model.screen(in: place) {
        case .waiting: true
        case .code(let newCode), .check(let newCode): newCode.canCancel
        case .ask, .recover, nil: false
        }
    }

    private func close(_ model: EncryptionModel) {
        switch model.screen(in: place) {
        case .waiting: model.hideWaitingScreen()
        case .code, .check: model.cancelNewCode()
        case .ask, .recover, nil: break
        }
    }
}
