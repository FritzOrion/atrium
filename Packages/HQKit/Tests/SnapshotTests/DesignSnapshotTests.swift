#if os(iOS)
import Core
import DesignSystem
import ModuleKit
import SnapshotTesting
import SwiftUI
import Testing
import UIKit

@testable import Dashboard
@testable import DesignGallery

/// Reference images of the design system: dark mode, Increase Contrast and Reduce Transparency.
///
/// Run with `make snapshots` (iPhone 18 Pro simulator). A missing reference is recorded and the test fails
/// once; run again to pass. To re-record everything, run `make snapshots RECORD=all`.
/// The images use made-up data only. Review every one before committing it (CLAUDE.md).
///
/// Liquid Glass doesn't render outside a window, so these cover the smoked surfaces and components,
/// not chrome. The screenshot script (`make shots`) covers the whole app.
// No `.snapshots(record:)` trait: it would override `SNAPSHOT_TESTING_RECORD`, which `make snapshots RECORD=…` sets.
@MainActor
@Suite
struct DesignSnapshotTests {
    enum Variant: String, CaseIterable {
        case standard
        case increaseContrast
        case reduceTransparency

        var accessibility: HQAccessibility {
            switch self {
            case .standard: .standard
            case .increaseContrast: HQAccessibility(increaseContrast: true)
            case .reduceTransparency: HQAccessibility(reduceTransparency: true)
            }
        }
    }

    /// Contrast and text weight are pinned too, so the simulator's own settings (such as
    /// `simctl ui … increase_contrast enabled`) can't leak into the images.
    private static func traits(textSize: DynamicTypeSize) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceStyle = .dark
            traits.preferredContentSizeCategory = UIContentSizeCategory(textSize)
            traits.horizontalSizeClass = .compact
            traits.displayScale = 2
            traits.accessibilityContrast = .normal
            traits.legibilityWeight = .regular
        }
    }

    private static let theme = Theme.glassAndDepth

    /// A fixed time and time zone for the hero, so its words never depend on when or where the tests run.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 13))!

    private func hero(_ phase: DayPhase) -> some View {
        TodayHero(phase: phase, now: Self.now, context: .inert, isCompact: true)
            .environment(\.calendar, Self.calendar)
            .environment(\.timeZone, Self.calendar.timeZone)
    }

    /// The view on the canvas at phone width. The canvas is the palette's base color, since the mesh is drawn
    /// with Metal and doesn't render here.
    private func snapshot(
        _ view: some View,
        phase: DayPhase = .morning,
        variant: Variant = .standard,
        named name: String,
        width: CGFloat = 390,
        textSize: DynamicTypeSize = .large,
        fileID: StaticString = #fileID,
        filePath: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line,
        column: UInt = #column
    ) {
        let canvas = Self.theme.canvas.palette(for: phase).base
        let framed =
            view
            .padding(16)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background(canvas.color)
            .hqDesignRoot(theme: Self.theme, phase: phase, forcing: variant.accessibility)
            // Set in SwiftUI too: the trait alone applies after the image is measured, which clips large text.
            .dynamicTypeSize(textSize)
        assertSnapshot(
            of: framed,
            as: .image(precision: 0.995, perceptualPrecision: 0.98, traits: Self.traits(textSize: textSize)),
            named: name,
            fileID: fileID,
            file: filePath,
            testName: testName,
            line: line,
            column: column
        )
    }

    @Test("The Today hero in each phase", arguments: DayPhase.allCases)
    func hero(phase: DayPhase) {
        snapshot(hero(phase), phase: phase, named: phase.rawValue)
    }

    @Test(
        "The Today hero under each accessibility setting", arguments: [Variant.increaseContrast, .reduceTransparency])
    func heroAccessibility(variant: Variant) {
        snapshot(hero(.morning), variant: variant, named: variant.rawValue)
    }

    @Test("The mockup's sample cards", arguments: Variant.allCases)
    func sampleCards(variant: Variant) {
        snapshot(SampleCards(isCompact: true), variant: variant, named: variant.rawValue)
    }

    @Test("Buttons, indicators and status labels", arguments: Variant.allCases)
    func components(variant: Variant) {
        snapshot(ComponentSheet(), variant: variant, named: variant.rawValue)
    }

    /// Nothing may make the screen wider than the phone: rows wrap, words stay whole.
    @Test("The hero and components at a large accessibility text size")
    func largeText() {
        snapshot(hero(.morning), named: "hero", textSize: .accessibility3)
        snapshot(ComponentSheet(), named: "components", textSize: .accessibility3)
    }

    @Test("Module accents on a card", arguments: [Variant.standard, .increaseContrast])
    func accents(variant: Variant) {
        snapshot(AccentSamples(isCompact: true), variant: variant, named: variant.rawValue)
    }

    /// Wide shows every title, phone width only the selected one, narrow only icons. Under Reduce
    /// Transparency, since the glass behind it doesn't render here.
    @Test("The time-of-day switch as it narrows", arguments: [700, 390, 240] as [CGFloat])
    func phaseSwitch(width: CGFloat) {
        snapshot(
            HQPhaseSwitch(selection: .constant(.evening)),
            variant: .reduceTransparency,
            named: "\(Int(width))",
            width: width
        )
    }
}

/// The non-glass components on one card.
private struct ComponentSheet: View {
    var body: some View {
        HQCard {
            VStack(alignment: .leading, spacing: 16) {
                HQCardHeader("Components", systemImage: "square.grid.2x2", accent: .neutral)
                FlowStack(spacing: 10) {
                    Button {
                    } label: {
                        Label("Plan my day", systemImage: "play.fill")
                    }
                    .buttonStyle(.hqPrimary(.today))
                    Button("Join") {}.buttonStyle(.hqMini())
                    Button("Write") {}.buttonStyle(.hqMini(.journal))
                }
                Button("Not yet") {}.buttonStyle(.hqPrimary(.planner)).disabled(true)
                FlowStack(spacing: 14) {
                    HQProgressRing(progress: 0.38, label: "Habits", accent: .planner)
                    HQProgressRing(progress: 1, label: "Water", accent: .planner)
                    HQMetric("72", label: "Readiness", accent: .workouts)
                    HQBadge(3, label: "overdue")
                    HQChip("Tech")
                    HQChip("New", accent: .news)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HQStatusLabel("Synced", kind: .success)
                    HQStatusLabel("Over-planned by 40 minutes", kind: .warning)
                    HQStatusLabel("Couldn't reach the server", kind: .danger)
                    HQStatusLabel("Arrives in Phase 1", kind: .info)
                }
                HQFinishLine(detail: "Updated 07:42")
            }
        }
    }
}
#endif
