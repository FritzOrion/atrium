import SwiftUI

/// Motion roles from `tokens.md` §6.
public enum HQMotion: Sendable {
    /// Checks and toggles.
    case micro
    /// Expand, collapse and in-module navigation.
    case standard
    /// Hero swaps and entering edit mode.
    case emphasized
    /// Milestones only.
    case celebrate
    /// Time-of-day palette changes.
    case canvas
}

extension MotionTokens {
    /// The animation for `motion`. Under Reduce Motion every animation becomes a short ease
    /// (`reducedCrossfade`). That only times the change: a view that moves, slides or scales things must
    /// also swap that movement for a crossfade under Reduce Motion, as `HQPhaseSwitch` and the Today hero do.
    public func animation(_ motion: HQMotion, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: reducedCrossfade) }
        switch motion {
        case .micro: return .snappy(duration: micro)
        case .standard: return .smooth(duration: standard)
        case .emphasized: return .spring(duration: emphasized, bounce: emphasizedBounce)
        case .celebrate: return .bouncy(duration: celebrate)
        case .canvas: return .easeInOut(duration: canvas)
        }
    }
}

extension HQStyle {
    public func animation(_ motion: HQMotion) -> Animation {
        theme.motion.animation(motion, reduceMotion: accessibility.reduceMotion)
    }
}
