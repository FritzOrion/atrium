#if os(iOS)
import DesignSystem
import EmbeddedSites
import Foundation
import SnapshotTesting
import SwiftUI
import Testing
import UIKit

@testable import AIHub
@testable import WebEmbedding

/// Reference images of the Assistant's own screens (ADR 0020), with made-up sign-in records. See
/// `DesignSnapshotTests` for how to run and record them.
///
/// The tabs' pages are the vendors', so no image shows one. The notices use a tab whose web view never starts,
/// so nothing loads.
@MainActor
@Suite
struct AssistantSnapshotTests {
    typealias Variant = SnapshotVariant

    /// "Now" in every image. The snapshots are in UTC.
    private static let now = date(2027, 3, 31, hour: 15)

    /// A time in UTC, like the snapshots. The made-up records use it too, outside the main actor.
    private nonisolated static func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 9,
        minute: Int = 0
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: The sign-in test

    /// A made-up record for each stage of the 30-day test.
    enum Stage: String, CaseIterable {
        /// Neither tab used yet.
        case fresh
        /// ChatGPT used signed out, and Claude signed in today.
        case starting
        /// ChatGPT signed in for 12 days, and Claude signed out after 9.
        case underWay
        /// Both passed: ChatGPT still signed in after 39 days, and Claude signed out after 31, then in again.
        case passed

        var record: SignInRecord {
            switch self {
            case .fresh:
                SignInRecord()
            case .starting:
                SignInRecord(
                    events: [
                        used("chatgpt", on: date(2027, 3, 30)),
                        used("chatgpt", on: date(2027, 3, 31)),
                    ] + signIn("claude", at: date(2027, 3, 31)) + [used("claude", on: date(2027, 3, 31, minute: 5))]
                )
            case .underWay:
                SignInRecord(
                    events: signIn("chatgpt", at: date(2027, 3, 19)) + daily("chatgpt", from: 19, through: 31)
                        + signIn("claude", at: date(2027, 3, 1))
                        + [1, 3, 5, 8, 10].map { used("claude", on: date(2027, 3, $0, hour: 10)) }
                        + [signInNeeded("claude", at: date(2027, 3, 10, hour: 18))]
                )
            case .passed:
                SignInRecord(
                    events: signIn("chatgpt", at: date(2027, 2, 20))
                        + [used("chatgpt", on: date(2027, 2, 20, hour: 10))]
                        + daily("chatgpt", from: 1, through: 31)
                        + signIn("claude", at: date(2027, 2, 24))
                        + [used("claude", on: date(2027, 2, 24, hour: 10))]
                        + signIn("claude", at: date(2027, 3, 27))
                        + daily("claude", from: 27, through: 31)
                )
            }
        }

        private func used(_ site: String, on date: Date) -> SignInRecord.Event {
            SignInRecord.Event(site: site, kind: .used, date: date)
        }

        private func signInNeeded(_ site: String, at date: Date) -> SignInRecord.Event {
            SignInRecord.Event(site: site, kind: .signInNeeded, date: date)
        }

        /// A sign-in page, then the owner signing in two minutes later.
        private func signIn(_ site: String, at date: Date) -> [SignInRecord.Event] {
            [
                signInNeeded(site, at: date),
                SignInRecord.Event(site: site, kind: .signedIn, date: date.addingTimeInterval(120)),
            ]
        }

        /// The tab used every day of March 2027 from `first` through `last`.
        private func daily(_ site: String, from first: Int, through last: Int) -> [SignInRecord.Event] {
            (first...last).map { used(site, on: date(2027, 3, $0, hour: 10)) }
        }
    }

    private func signInTest(_ log: SignInLog) -> some View {
        SignInTestView(sites: ChatSites.all, log: log, now: Self.now)
    }

    @Test("The sign-in test at each stage", arguments: Stage.allCases)
    func signInTest(stage: Stage) {
        assertAtriumSnapshot(signInTest(SignInLog(.memory(stage.record))), named: stage.rawValue, size: .phone)
    }

    @Test(
        "The sign-in test under each accessibility setting",
        arguments: [Variant.increaseContrast, .reduceTransparency]
    )
    func signInTestAccessibility(variant: Variant) {
        let log = SignInLog(.memory(Stage.underWay.record))
        assertAtriumSnapshot(signInTest(log), variant: variant, named: variant.rawValue, size: .phone)
    }

    /// Each site's ring goes under its words, so neither squeezes the other. Tall, to show all of it.
    @Test("The sign-in test at a large accessibility text size")
    func signInTestLargeText() {
        let log = SignInLog(.memory(Stage.underWay.record))
        assertAtriumSnapshot(signInTest(log), named: "underWay", size: .tallPhone, textSize: .accessibility3)
    }

    /// A record Atrium couldn't read: it's set aside, and the test starts again with a warning.
    @Test("The sign-in test after a damaged record")
    func damagedRecord() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: SignInLog.fileName)
        try Data("not a record".utf8).write(to: file)

        let log = SignInLog(.file(file))
        log.loadIfNeeded()
        #expect(log.problem == .unreadable)
        assertAtriumSnapshot(signInTest(log), named: "damaged", size: .phone)
    }

    // MARK: The notices above a tab

    /// ChatGPT's tab, which never starts, so it loads nothing.
    private func tab() -> WebTab {
        WebTab(site: ChatSites.chatGPT, log: SignInLog(.memory(SignInRecord()))) { _ in }
    }

    private static let question = "What should I plan for Saturday morning?"

    /// An iPhone's width, plus the margin the snapshot adds on each side, so the notices are as wide as in the app.
    private static let phoneWidth = SnapshotSize.phoneScreen.width + 32

    /// The owner's question from ⌘K, then a page that couldn't load.
    private func questionAndProblem() -> some View {
        let tab = tab()
        tab.loadFailed(
            NSError(
                domain: NSURLErrorDomain,
                code: NSURLErrorNotConnectedToInternet,
                userInfo: [NSLocalizedDescriptionKey: "The Internet connection appears to be offline."]
            )
        )
        return AssistantNotices(tab: tab, question: .constant(Self.question))
    }

    @Test("A question and a page that couldn't load", arguments: [Variant.standard, .increaseContrast])
    func notices(variant: Variant) {
        assertAtriumSnapshot(
            questionAndProblem(), variant: variant, named: variant.rawValue, size: .width(Self.phoneWidth))
    }

    @Test("A question and a page that couldn't load, at a large accessibility text size")
    func noticesLargeText() {
        assertAtriumSnapshot(
            questionAndProblem(),
            named: "notices",
            size: .width(Self.phoneWidth),
            textSize: .accessibility3
        )
    }

    /// A page that stopped twice, while the tab shows Apple's sign-in page, whose address the bar names.
    @Test("A page that stopped working, on another website")
    func stoppedOnAnotherWebsite() {
        let tab = tab()
        tab.showPage(at: URL(string: "https://appleid.apple.com/auth/authorize"))
        tab.pageStopped(at: Self.now)
        tab.pageStopped(at: Self.now.addingTimeInterval(5))
        #expect(tab.problem == .stoppedWorking)
        #expect(tab.page?.foreignHost == "appleid.apple.com")
        assertAtriumSnapshot(
            AssistantNotices(tab: tab, question: .constant(nil)),
            named: "stopped",
            size: .width(Self.phoneWidth)
        )
    }
}
#endif
