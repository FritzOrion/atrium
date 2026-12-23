import SwiftUI

/// Text roles from `tokens.md` §5. iOS uses text styles so Dynamic Type works; the Mac uses fixed sizes.
/// Big numbers aren't a role here: `AtriumMetric` draws them.
public enum AtriumTextRole: CaseIterable, Sendable {
    /// Hero greeting and time.
    case display
    case title1
    case title2
    case cardTitle
    case body
    case callout
    case footnote
    case caption
    /// Journal entries and reflection prompts (New York).
    case journal
    case code
    /// Codes the owner copies by hand, such as the recovery code.
    case codeDisplay
}

extension Font {
    /// The font for an Atrium text role.
    public static func atrium(_ role: AtriumTextRole) -> Font {
        #if os(macOS)
        switch role {
        case .display: .system(size: 34, weight: .semibold)
        case .title1: .system(size: 22, weight: .bold)
        case .title2: .system(size: 17, weight: .bold)
        case .cardTitle: .system(size: 15, weight: .semibold)
        case .body: .system(size: 14)
        case .callout: .system(size: 12)
        case .footnote: .system(size: 11)
        case .caption: .system(size: 11, weight: .medium)
        case .journal: .system(size: 15, design: .serif)
        case .code: .system(size: 12, design: .monospaced)
        case .codeDisplay: .system(size: 20, weight: .semibold, design: .monospaced)
        }
        #else
        switch role {
        case .display: .largeTitle.bold()
        case .title1: .title.bold()
        case .title2: .title2.bold()
        case .cardTitle: .headline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption
        case .journal: .system(.body, design: .serif)
        case .code: .system(.subheadline, design: .monospaced)
        case .codeDisplay: .system(.title2, design: .monospaced).weight(.semibold)
        }
        #endif
    }
}
