import DesignSystem
import ModuleKit
import SwiftUI

/// A stand-in module. Tests build registries from these, so they never depend on the real features.
@MainActor
struct TestModule: AtriumModule {
    let descriptor: ModuleDescriptor

    init(
        _ id: ModuleID,
        group: SidebarGroup = .plan,
        order: Int = 0,
        placement: PhonePlacement = .library,
        visibility: ModuleVisibility = .sidebar
    ) {
        descriptor = ModuleDescriptor(
            id: id,
            title: id.rawValue.capitalized,
            systemImage: "square",
            accent: .neutral,
            group: group,
            order: order,
            phonePlacement: placement,
            visibility: visibility,
            summary: "A test module."
        )
    }

    func rootView(context: ModuleContext) -> AnyView { AnyView(Text(descriptor.title)) }
}
