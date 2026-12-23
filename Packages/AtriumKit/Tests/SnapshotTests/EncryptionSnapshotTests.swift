#if os(iOS)
import DesignSystem
import SnapshotTesting
import SwiftUI
import Testing
import UIKit

@testable import Encryption

/// Reference images of the encryption screens (ADR 0018), in the demos' made-up states, with the demo's
/// made-up code. See `DesignSnapshotTests` for how to run and record them.
///
/// Each screen fills an iPhone's screen. Glass doesn't render here, so the second action on glass shows only
/// its label, except under Reduce Transparency, which gives it an opaque fill.
@MainActor
@Suite
struct EncryptionSnapshotTests {
    typealias Variant = SnapshotVariant

    /// A demo's model, once it has reached its state. The owner's check is a stand-in, so the words never depend
    /// on the simulator's Face ID.
    private func model(_ demo: EncryptionDemo) async -> EncryptionModel {
        let model = EncryptionModel.demo(demo, ownerCheck: FaceIDCheck())
        await model.start()
        return model
    }

    /// The step the model asks for, as Atrium shows it over a window.
    private func steps(of model: EncryptionModel) -> some View {
        EncryptionScreenView(model: model, place: .window)
            .whileInFront()
    }

    @Test(
        "Each step of setting up and recovering",
        arguments: [EncryptionDemo.setup, .code, .check, .waiting, .recover]
    )
    func step(demo: EncryptionDemo) async {
        let model = await model(demo)
        #expect(model.screen != nil)
        assertAtriumSnapshot(steps(of: model), named: demo.rawValue, size: .phone)
    }

    @Test("The new code under each accessibility setting", arguments: [Variant.increaseContrast, .reduceTransparency])
    func codeAccessibility(variant: Variant) async {
        let model = await model(.code)
        assertAtriumSnapshot(steps(of: model), variant: variant, named: variant.rawValue, size: .phone)
    }

    /// One column of groups, and the actions after the content instead of over it. Tall, to show all of it.
    @Test("The question and the new code at a large accessibility text size", arguments: [EncryptionDemo.setup, .code])
    func largeText(demo: EncryptionDemo) async {
        let model = await model(demo)
        assertAtriumSnapshot(steps(of: model), named: demo.rawValue, size: .tallPhone, textSize: .accessibility3)
    }

    /// The field outlines the wrong group, and the words say which, so color is never the only signal.
    @Test("A check with one group wrong", arguments: [Variant.standard, .increaseContrast])
    func wrongGroup(variant: Variant) async throws {
        let model = await model(.check)
        let newCode = try #require(model.newCode)
        let screen = CodeCheckScreen(
            model: model,
            newCode: newCode,
            typed: ["9PHF", "C8JW"],
            error: .groupsDontMatch([5])
        )
        assertAtriumSnapshot(screen.whileInFront(), variant: variant, named: variant.rawValue, size: .phone)
    }

    @Test("A recovery code with a typo")
    func typo() async {
        let model = await model(.recover)
        let screen = RecoverScreen(
            model: model,
            text: "7KQ4-M2XD-9PHF-W3RT-6YBN-C8JV-4TYQ",
            error: .notACode(.typo)
        )
        assertAtriumSnapshot(screen.whileInFront(), named: "typo", size: .phone)
    }

    /// The app switcher's picture of Atrium never holds the code.
    @Test("The code hides while Atrium isn't in front")
    func hiddenCode() {
        let card = CodeGroupsCard(code: EncryptionDemo.sampleCode)
            .environment(\.scenePhase, .inactive)
        assertAtriumSnapshot(card, named: "inactive")
    }

    @Test("Settings › Encryption", arguments: [EncryptionDemo.ready, .banner, .unavailable])
    func settings(demo: EncryptionDemo) async {
        let model = await model(demo)
        let settings = NavigationStack {
            EncryptionSettingsView(model: model)
        }
        assertAtriumSnapshot(settings, named: demo.rawValue, size: .phone)
    }

    @Test("Today's notices", arguments: [Variant.standard, .increaseContrast])
    func notices(variant: Variant) {
        assertAtriumSnapshot(NoticeSheet(), variant: variant, named: variant.rawValue)
    }

    /// The longest title, and the one that's a danger. The others are laid out the same way.
    @Test("Today's notices at a large accessibility text size")
    func noticesLargeText() {
        let notices = NoticeSheet(notices: [.newRecoveryCodeNeeded, .databaseFailed])
        assertAtriumSnapshot(notices, named: "notices", textSize: .accessibility3)
    }

    /// Paper is light, whatever the screen's settings: black text on a white page, US Letter.
    @Test("The printed page")
    func printedPage() {
        let page = RecoveryCodePage(code: EncryptionDemo.sampleCode, printedAt: EncryptionDemo.sampleDate)
            .frame(width: 612, height: 792)
            .background(Color.white)
            .environment(\.locale, SnapshotSettings.locale)
            .environment(\.calendar, SnapshotSettings.calendar)
            .environment(\.timeZone, SnapshotSettings.calendar.timeZone)
        let traits = UITraitCollection { traits in
            traits.userInterfaceStyle = .light
            traits.displayScale = 1
        }
        assertSnapshot(
            of: page, as: .image(precision: 0.995, perceptualPrecision: 0.98, traits: traits), named: "letter")
    }
}

/// Notices Today can show, one under another: all of them, unless it's told which.
private struct NoticeSheet: View {
    var notices = EncryptionModel.Notice.allCases

    var body: some View {
        VStack(spacing: 12) {
            ForEach(notices, id: \.self) { notice in
                AtriumBanner(
                    notice.title,
                    message: notice.message,
                    systemImage: notice.systemImage,
                    kind: notice.kind,
                    actionTitle: notice.actionTitle
                ) {}
            }
        }
    }
}

/// A stand-in for Face ID that always passes.
private struct FaceIDCheck: OwnerCheck {
    var method: String { "Face ID" }

    func confirm(reason: String) async -> Bool { true }
}

extension View {
    /// Atrium shows a code only while it's in front. Views outside a scene see it in the background.
    fileprivate func whileInFront() -> some View {
        environment(\.scenePhase, .active)
    }
}
#endif
