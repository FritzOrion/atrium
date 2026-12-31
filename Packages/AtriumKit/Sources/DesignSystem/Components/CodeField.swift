import SwiftUI

/// A text field for a code or a group of one: monospaced capitals, with no corrections or suggestions, on an
/// inset well that the accent outlines while it has focus.
public struct AtriumCodeField: View {
    private let title: String
    @Binding private var text: String
    private let isFocused: Bool
    private let isWrong: Bool
    private let allowsLines: Bool
    @Environment(\.atriumStyle) private var style

    public init(
        _ title: String, text: Binding<String>, isFocused: Bool, isWrong: Bool = false, allowsLines: Bool = false
    ) {
        self.title = title
        _text = text
        self.isFocused = isFocused
        self.isWrong = isWrong
        self.allowsLines = allowsLines
    }

    public var body: some View {
        let radius = style.theme.radius.field
        // No placeholder: the field's name is beside it already.
        TextField(title, text: $text, prompt: Text(verbatim: ""), axis: allowsLines ? .vertical : .horizontal)
            .labelsHidden()
            .font(.atrium(.codeDisplay))
            .foregroundStyle(style.textPrimary)
            .lineLimit(allowsLines ? 2...4 : 1...1)
            .autocorrectionDisabled()
            .modifier(CodeKeyboard())
            .privacySensitive()
            .textFieldStyle(.plain)
            .padding(style.theme.spacing.small)
            .background { AtriumSurface(.inset) }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(outline, lineWidth: 1.5)
            }
            .accessibilityLabel(title)
    }

    private var outline: Color {
        if isWrong { return style.status(.warning) }
        return isFocused ? style.accent(.today) : .clear
    }
}

/// Capitals and an ASCII keyboard on iPhone and iPad, where a code is typed on screen.
private struct CodeKeyboard: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .textInputAutocapitalization(.characters)
            .keyboardType(.asciiCapable)
        #else
        content
        #endif
    }
}
