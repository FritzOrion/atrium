import Core
import DesignSystem
import ModuleKit
import SwiftUI

/// Today, the home dashboard (PLAN.md §4.3). Phase 0 ships its frame: the hero for each time of day and
/// the card grid. Cards fill in from Phase 1 as their modules arrive.
public struct TodayModule: AtriumModule {
    public init() {}

    public var descriptor: ModuleDescriptor {
        ModuleDescriptor(
            id: .today,
            title: "Today",
            systemImage: "sun.horizon",
            accent: .today,
            group: .main,
            order: 0,
            phonePlacement: .tab,
            summary: "Your day at a glance. It ends when you're done."
        )
    }

    public func rootView(context: ModuleContext) -> AnyView {
        AnyView(TodayView(context: context))
    }
}
