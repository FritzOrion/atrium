#if os(iOS)
import Core
import DesignSystem
import SnapshotTesting
import SwiftUI
import Testing
import UIKit

/// The accessibility settings a snapshot forces on.
enum SnapshotVariant: String, CaseIterable, Sendable {
    case standard
    case increaseContrast
    case reduceTransparency

    var accessibility: AtriumAccessibility {
        switch self {
        case .standard: .standard
        case .increaseContrast: AtriumAccessibility(increaseContrast: true)
        case .reduceTransparency: AtriumAccessibility(reduceTransparency: true)
        }
    }
}

/// How much of the screen a snapshot shows.
enum SnapshotSize: Equatable {
    /// A component this wide, as tall as it needs to be, with a margin around it.
    case width(CGFloat)
    /// The whole screen of an iPhone 18 Pro, with its safe areas.
    case phone
    /// An iPhone 18 Pro's width, tall enough to show all of a screen that scrolls.
    case tallPhone

    /// The iPhone 18 Pro's screen, and the safe areas of its Dynamic Island and home indicator, in points.
    static let phoneScreen = CGSize(width: 402, height: 874)
    static let tallPhoneScreen = CGSize(width: 402, height: 1800)
    static let phoneSafeArea = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
}

/// What every snapshot pins, so its image never depends on the machine, the clock or the simulator's settings.
@MainActor
enum SnapshotSettings {
    static let theme = Theme.glassAndDepth
    static let locale = Locale(identifier: "en_US")
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// Contrast and text weight are pinned too, so the simulator's own settings (such as
    /// `simctl ui … increase_contrast enabled`) can't leak into the images.
    static func traits(textSize: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceStyle = .dark
            traits.preferredContentSizeCategory = UIContentSizeCategory(textSize)
            traits.horizontalSizeClass = .compact
            traits.displayScale = 2
            traits.accessibilityContrast = .normal
            traits.legibilityWeight = .regular
        }
    }
}

/// Checks `view` against its reference image, in dark mode, on the canvas of `phase`, with `variant`'s settings
/// forced on, in English and UTC.
///
/// A missing reference is recorded, and the test fails once; run it again to pass. The canvas behind is the
/// palette's base color, since the mesh is drawn with Metal and doesn't render here. Neither does Liquid Glass.
@MainActor
func assertAtriumSnapshot(
    _ view: some View,
    phase: DayPhase = .morning,
    variant: SnapshotVariant = .standard,
    named name: String,
    size: SnapshotSize = .width(390),
    textSize: DynamicTypeSize = .large,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    let canvas = SnapshotSettings.theme.canvas.palette(for: phase).base
    let traits = SnapshotSettings.traits(textSize: textSize)
    let placed: AnyView
    let layout: SwiftUISnapshotLayout
    switch size {
    case .width(let width):
        placed = AnyView(
            view
                .padding(16)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
        )
        layout = .sizeThatFits
    case .phone, .tallPhone:
        placed = AnyView(view)
        layout = .device(
            config: ViewImageConfig(
                safeArea: SnapshotSize.phoneSafeArea,
                size: size == .phone ? SnapshotSize.phoneScreen : SnapshotSize.tallPhoneScreen,
                traits: traits
            )
        )
    }
    let framed =
        placed
        .background(canvas.color)
        .atriumDesignRoot(theme: SnapshotSettings.theme, phase: phase, forcing: variant.accessibility)
        // Set in SwiftUI too: the trait alone applies after the image is measured, which clips large text.
        .dynamicTypeSize(textSize)
        .environment(\.locale, SnapshotSettings.locale)
        .environment(\.calendar, SnapshotSettings.calendar)
        .environment(\.timeZone, SnapshotSettings.calendar.timeZone)
    assertSnapshot(
        of: framed,
        as: .image(precision: 0.995, perceptualPrecision: 0.98, layout: layout, traits: traits),
        named: name,
        fileID: fileID,
        file: filePath,
        testName: testName,
        line: line,
        column: column
    )
}
#endif
