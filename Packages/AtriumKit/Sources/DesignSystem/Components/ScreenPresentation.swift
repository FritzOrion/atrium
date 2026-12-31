import Core
import SwiftUI

/// Shows one step at a time of something with several, such as setting up encryption. Each step crossfades into the next, so
/// nothing slides, with or without Reduce Motion.
///
/// It keeps showing the last step while it closes, so a closing sheet never goes blank.
public struct AtriumSteps<Step: Equatable, ID: Hashable, Content: View>: View {
    private let step: Step?
    private let id: (Step) -> ID
    private let content: (Step) -> Content
    @State private var lastStep: Step?
    @Environment(\.atriumStyle) private var style

    /// - Parameter id: Which step it is, apart from what it shows, so a step's own state survives updates.
    public init(_ step: Step?, id: @escaping (Step) -> ID, @ViewBuilder content: @escaping (Step) -> Content) {
        self.step = step
        self.id = id
        self.content = content
    }

    public var body: some View {
        ZStack {
            if let shown = step ?? lastStep {
                content(shown)
                    .id(id(shown))
                    .transition(.opacity)
            }
        }
        .animation(style.animation(.standard), value: step.map(id))
        .onChange(of: step, initial: true) { _, step in
            if let step { lastStep = step }
        }
    }
}

extension View {
    /// Shows `screens` over this view: full screen on iPhone, and in a centered window on iPad and the Mac.
    ///
    /// - Parameters:
    ///   - canClose: Whether swiping the screen away, or pressing Escape, may close it.
    ///   - close: What that does.
    public func atriumScreens(
        isPresented: Bool, canClose: Bool, close: @escaping () -> Void, @ViewBuilder screens: () -> some View
    ) -> some View {
        modifier(ScreenPresentation(isPresented: isPresented, canClose: canClose, close: close, screens: screens()))
    }
}

private struct ScreenPresentation<Screens: View>: ViewModifier {
    let isPresented: Bool
    let canClose: Bool
    let close: () -> Void
    let screens: Screens
    @Environment(\.atriumTheme) private var theme
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumForcedAccessibility) private var forced
    @Environment(\.atriumIsCompact) private var isCompact

    /// The window's size on the Mac.
    private static var macSize: (minWidth: Double, idealWidth: Double, minHeight: Double, idealHeight: Double) {
        (440, 520, 480, 640)
    }

    func body(content: Content) -> some View {
        // Both presentations stay attached, so the window's content keeps its identity when its width changes.
        #if os(iOS)
        content
            .fullScreenCover(isPresented: isPresented(when: isCompact)) { presented }
            .sheet(isPresented: isPresented(when: !isCompact)) {
                presented.presentationSizing(.form)
            }
        #else
        content
            .sheet(isPresented: isPresented(when: true)) {
                presented.frame(
                    minWidth: Self.macSize.minWidth,
                    idealWidth: Self.macSize.idealWidth,
                    minHeight: Self.macSize.minHeight,
                    idealHeight: Self.macSize.idealHeight
                )
            }
        #endif
    }

    private var presented: some View {
        screens
            .interactiveDismissDisabled(!canClose)
            // A presented view may not inherit Atrium's design settings everywhere, so it gets them again.
            .atriumDesignRoot(theme: theme, phase: phase, forcing: forced)
    }

    private func isPresented(when layoutMatches: Bool) -> Binding<Bool> {
        Binding(
            get: { layoutMatches && isPresented },
            set: { if !$0 { close() } }
        )
    }
}
