import Core
import DesignSystem
import SwiftUI

/// The name of a note or a list, or what to call it without one.
struct ItemName: View {
    private let name: String
    private let otherwise: String
    @Environment(\.atriumStyle) private var style

    init(_ name: String, otherwise: String) {
        self.name = name
        self.otherwise = otherwise
    }

    var body: some View {
        Text(name.isEmpty ? otherwise : name)
            .font(.atrium(.body).weight(.semibold))
            .foregroundStyle(name.isEmpty ? style.textSecondary : style.textPrimary)
            .lineLimit(1)
    }
}

/// Text under a name, or in place of a list's rows.
struct Secondary: ViewModifier {
    @Environment(\.atriumStyle) private var style

    func body(content: Content) -> some View {
        content
            .font(.atrium(.callout))
            .foregroundStyle(style.textSecondary)
    }
}

extension View {
    /// The surface behind the rows of a list, as in the shell's own lists.
    func atriumRow() -> some View {
        modifier(RowSurface())
    }

    /// Lets the owner swipe a row to the trash.
    func trashAction(_ move: @escaping @MainActor () -> Void) -> some View {
        swipeActions {
            Button("Trash", systemImage: "trash", role: .destructive, action: move)
        }
    }
}

private struct RowSurface: ViewModifier {
    @Environment(\.atriumStyle) private var style

    func body(content: Content) -> some View {
        let surface = style.theme.surface
        content.listRowBackground(style.accessibility.reduceTransparency ? surface.opaque.color : surface.cardTop.color)
    }
}
