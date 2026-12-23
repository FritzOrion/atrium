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
    typealias Variant = SnapshotVariant

    /// A fixed time for the hero, so its words never depend on when the tests run. The snapshots are in UTC.
    private static let now = SnapshotSettings.calendar.date(
        from: DateComponents(year: 2026, month: 6, day: 10, hour: 13))!

    private func hero(_ phase: DayPhase) -> some View {
        TodayHero(phase: phase, now: Self.now, context: .inert, isCompact: true)
    }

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
        assertAtriumSnapshot(
            view,
            phase: phase,
            variant: variant,
            named: name,
            size: .width(width),
            textSize: textSize,
            fileID: fileID,
            filePath: filePath,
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

    /// The second action is glass, which doesn't render here: Reduce Transparency shows its opaque fill.
    @Test("A screen's actions and a notice, on the canvas", arguments: Variant.allCases)
    func screenActions(variant: Variant) {
        snapshot(ScreenActionSheet(), variant: variant, named: variant.rawValue)
    }

    /// Nothing may make the screen wider than the phone: rows wrap, words stay whole.
    @Test("The hero and components at a large accessibility text size")
    func largeText() {
        snapshot(hero(.morning), named: "hero", textSize: .accessibility3)
        snapshot(ComponentSheet(), named: "components", textSize: .accessibility3)
        snapshot(ScreenActionSheet(), named: "screenActions", textSize: .accessibility3)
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
            AtriumPhaseSwitch(selection: .constant(.evening)),
            variant: .reduceTransparency,
            named: "\(Int(width))",
            width: width
        )
    }
}

/// The gallery's notice and a screen's actions, as they sit on the canvas.
private struct ScreenActionSheet: View {
    var body: some View {
        VStack(spacing: 24) {
            NoticeSample()
            ScreenActionSamples()
        }
    }
}

/// The non-glass components on one card.
private struct ComponentSheet: View {
    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: 16) {
                AtriumCardHeader("Components", systemImage: "square.grid.2x2", accent: .neutral)
                FlowStack(spacing: 10) {
                    Button {
                    } label: {
                        Label("Plan my day", systemImage: "play.fill")
                    }
                    .buttonStyle(.atriumPrimary(.today))
                    Button("Join") {}.buttonStyle(.atriumMini())
                    Button("Write") {}.buttonStyle(.atriumMini(.journal))
                }
                Button("Not yet") {}.buttonStyle(.atriumPrimary(.planner)).disabled(true)
                FlowStack(spacing: 14) {
                    AtriumProgressRing(progress: 0.38, label: "Habits", accent: .planner)
                    AtriumProgressRing(progress: 1, label: "Water", accent: .planner)
                    AtriumMetric("72", label: "Readiness", accent: .workouts)
                    AtriumBadge(3, label: "overdue")
                    AtriumChip("Tech")
                    AtriumChip("New", accent: .news)
                }
                VStack(alignment: .leading, spacing: 6) {
                    AtriumStatusLabel("Synced", kind: .success)
                    AtriumStatusLabel("Over-planned by 40 minutes", kind: .warning)
                    AtriumStatusLabel("Couldn't reach the server", kind: .danger)
                    AtriumStatusLabel("Arrives in Phase 1", kind: .info)
                }
                AtriumFinishLine(detail: "Updated 07:42")
            }
        }
    }
}
#endif
