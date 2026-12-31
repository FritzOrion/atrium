#if os(iOS)
import DesignSystem
import Foundation
import SnapshotTesting
import SwiftUI
import Testing

@testable import Persistence
@testable import Sync

/// Reference images of Settings › Sync, the kept texts and Today's notices about sync (ADR 0024), in the demos' made-up
/// states. See `DesignSnapshotTests` for how to run and record them.
@MainActor
@Suite
struct SyncSnapshotTests {
    typealias Variant = SnapshotVariant

    /// A demo's model, once it has reached its state.
    private func model(_ demo: SyncDemo) async -> SyncModel {
        let model = SyncModel.demo(demo, timeZone: .gmt)
        await model.start()
        return model
    }

    /// One of its pages in Settings.
    private func page(_ page: SyncPage, of model: SyncModel) -> some View {
        NavigationStack {
            SyncPageView(page, model: model) {}
        }
    }

    @Test(
        "Settings › Sync in each state",
        arguments: [SyncDemo.ready, .sending, .offline, .paused, .refused, .waiting, .failed]
    )
    func state(demo: SyncDemo) async {
        assertAtriumSnapshot(page(.sync, of: await model(demo)), named: demo.rawValue, size: .phone)
    }

    /// Before Atrium has heard from the service, and before it has read the kept texts.
    @Test("Settings › Sync while Atrium starts")
    func starting() {
        let model = SyncModel { throw CancellationError() }
        assertAtriumSnapshot(page(.sync, of: model), named: "starting", size: .phone)
    }

    @Test("The list of kept texts")
    func list() async {
        assertAtriumSnapshot(page(.keptTexts, of: await model(.kept)), named: "list", size: .phone)
    }

    @Test(
        "The list when nothing is kept, also without a connection, and without the key",
        arguments: [SyncDemo.refused, .offline, .waiting])
    func emptyList(demo: SyncDemo) async {
        let model = await model(demo)
        await model.openKept()
        assertAtriumSnapshot(page(.keptTexts, of: model), named: demo.rawValue, size: .phone)
    }

    @Test("A kept text beside what its item holds now", arguments: Ending.allCases)
    func text(ending: Ending) async {
        assertAtriumSnapshot(ending.screen(of: await model(.ready)), named: ending.rawValue, size: .phone)
    }

    @Test(
        "Sync's screens under Increase Contrast",
        arguments: [SyncDemo.ready, .refused, .failed, .kept, .text]
    )
    func increaseContrast(demo: SyncDemo) async {
        assertAtriumSnapshot(
            await screen(of: demo), variant: .increaseContrast, named: demo.rawValue, size: .phone)
    }

    /// Tall, to show all of it.
    @Test(
        "Sync's screens at a large accessibility text size",
        arguments: [SyncDemo.ready, .paused, .refused, .kept, .text]
    )
    func largeText(demo: SyncDemo) async {
        assertAtriumSnapshot(
            await screen(of: demo), named: demo.rawValue, size: .tallPhone, textSize: .accessibility3)
    }

    @Test("Today's notices about sync", arguments: [Variant.standard, .increaseContrast])
    func notices(variant: Variant) {
        assertAtriumSnapshot(SyncNoticeSheet(), variant: variant, named: variant.rawValue)
    }

    @Test("Today's notices about sync at a large accessibility text size")
    func noticesLargeText() {
        assertAtriumSnapshot(SyncNoticeSheet(), named: "notices", textSize: .accessibility3)
    }

    /// The page on top in the demo.
    private func screen(of demo: SyncDemo) async -> some View {
        let model = await model(demo)
        return page(demo == .text ? .keptText(model.kept?.first?.id ?? .cabin) : demo.pages?.last ?? .sync, of: model)
    }
}

/// What an item can hold beside its kept text.
enum Ending: String, CaseIterable {
    case changed, trash, waiting, erased, unnamed, long, removed

    @MainActor
    func screen(of model: SyncModel) -> some View {
        NavigationStack {
            KeptTextForm(model: model, entry: entry, words: .snapshots)
        }
    }

    @MainActor private var entry: KeptEntry? {
        let edited = SyncWords.snapshots.now - 13 * 3600
        let packing = "Bring the blue lantern and firewood. Leave by nine to miss the traffic."
        switch self {
        case .changed:
            return KeptEntry("Cabin weekend", state: .here(text: packing, editedAt: edited, isInTrash: false))
        case .trash:
            return KeptEntry("Cabin weekend", state: .here(text: packing, editedAt: edited, isInTrash: true))
        case .waiting: return KeptEntry(nil, state: .waiting)
        case .erased: return KeptEntry(nil, state: .erased)
        case .unnamed: return KeptEntry("", state: .here(text: "", editedAt: edited, isInTrash: false))
        case .long:
            let line = "Bring the blue lantern, two sleeping bags and the board game with the missing dice."
            return KeptEntry(
                "Everything to remember for the cabin weekend, room by room and shelf by shelf",
                text: Array(repeating: line, count: 8).joined(separator: "\n"),
                state: .here(text: packing, editedAt: edited, isInTrash: false))
        case .removed: return nil
        }
    }
}

/// Every notice about sync that Today can show, also when there's more than one of a kind.
private struct SyncNoticeSheet: View {
    private let notices: [SyncModel.Notice] = {
        let here = ItemNow.State.here(text: "Leave by nine.", editedAt: nil, isInTrash: false)
        let cabin = KeptEntry("Cabin weekend", state: here)
        let fern = KeptEntry("Water the fern", key: .fern, state: here)
        let ipad = SignedInDevice(
            id: "1", kind: .ipad, signedInAt: SyncWords.snapshots.now - 180, seenAt: SyncWords.snapshots.now,
            isThis: false)
        return [
            .signIn(on: "iPhone"),
            .removed("iPhone"),
            .paused(clockWrongBy: 14 * 60, on: "iPhone", words: .snapshots),
            .refused(1, words: .snapshots),
            .refused(3, words: .snapshots),
            .signedIn([ipad], words: .snapshots),
            .kept([cabin]),
            .kept([cabin, fern]),
        ].compactMap(\.self)
    }()

    var body: some View {
        VStack(spacing: 12) {
            ForEach(notices.indices, id: \.self) { index in
                let notice = notices[index]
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

extension SyncWords {
    /// The words at 9:41 on Wednesday, March 3, 2027, as in the demos.
    @MainActor fileprivate static let snapshots = SyncWords(
        now: Date(timeIntervalSince1970: 1_804_066_860), locale: SnapshotSettings.locale,
        calendar: SnapshotSettings.calendar, timeZone: .gmt)
}

extension KeptKey {
    fileprivate static let cabin = KeptKey(
        address: ItemAddress(table: "sealedNotes", id: UUID(uuidString: "C4B1A000-0000-4000-8000-000000000001")!),
        column: "body", time: "1")
    fileprivate static let fern = KeptKey(
        address: ItemAddress(table: "sealedNotes", id: UUID(uuidString: "FE480000-0000-4000-8000-000000000002")!),
        column: "body", time: "2")
}

extension KeptEntry {
    fileprivate init(
        _ name: String?, key: KeptKey = .cabin,
        text: String = "Bring the blue lantern, two sleeping bags and the board game with the missing dice.",
        state: ItemNow.State
    ) {
        self.init(
            text: KeptText(
                item: SyncedItem("notes", key.address.id), itemWord: "note", label: "Note",
                writtenAt: Date(timeIntervalSince1970: 1_804_066_860 - (15 * 60 + 26) * 60), text: text, key: key),
            item: ItemNow(name: name, state: state))
    }
}
#endif
