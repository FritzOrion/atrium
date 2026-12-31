import DesignSystem
import Persistence
import SwiftUI

/// Settings › Sync: how sync stands, and what the owner can do about it. On the Mac the kept texts are on the same page.
public struct SyncSettingsView: View {
    private let model: SyncModel
    private let openEncryption: @MainActor () -> Void

    /// - Parameter openEncryption: Shows Settings › Encryption, for a device that waits for its key.
    public init(model: SyncModel, openEncryption: @escaping @MainActor () -> Void) {
        self.model = model
        self.openEncryption = openEncryption
    }

    public var body: some View {
        UpToTheMinute(clock: model.clock) { words in
            SyncForm(model: model, openEncryption: openEncryption, words: words)
        }
        .navigationTitle("Sync")
        .task { await model.openKept() }
        .signInScreensInSettings(model.signIn)
    }
}

#if os(iOS)
/// One of the pages about sync, for the navigation stack of Settings on iPhone and iPad.
public struct SyncPageView: View {
    private let page: SyncPage
    private let model: SyncModel
    private let openEncryption: @MainActor () -> Void

    public init(_ page: SyncPage, model: SyncModel, openEncryption: @escaping @MainActor () -> Void) {
        self.page = page
        self.model = model
        self.openEncryption = openEncryption
    }

    public var body: some View {
        switch page {
        case .sync: SyncSettingsView(model: model, openEncryption: openEncryption)
        case .device(let id): DeviceView(model: model, id: id)
        case .keptTexts: KeptTextsView(model: model)
        case .keptText(let id): KeptTextView(model: model, id: id)
        }
    }
}
#endif

/// How sync stands, in a word or two with its icon, such as "Up to date".
public struct SyncStatusLabel: View {
    private let model: SyncModel

    public init(model: SyncModel) {
        self.model = model
    }

    public var body: some View {
        UpToTheMinute(clock: model.clock) { words in
            let card = SyncCard(model.status, refused: model.refused, on: DeviceName.current, words: words)
            AtriumStatusLabel(card.status, kind: card.kind)
        }
    }
}

/// Writes its dates again every minute, so "Just now" doesn't stay, and "Today" ends at midnight.
struct UpToTheMinute<Content: View>: View {
    let clock: SyncClock
    @ViewBuilder let content: (SyncWords) -> Content
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        TimelineView(.everyMinute) { _ in
            content(SyncWords(now: clock.now(), locale: locale, calendar: calendar, timeZone: timeZone))
        }
    }
}

private struct SyncForm: View {
    let model: SyncModel
    let openEncryption: @MainActor () -> Void
    let words: SyncWords
    @Environment(\.atriumStyle) private var style

    var body: some View {
        Form {
            Section {
                summary
            }
            if let refused = model.refused {
                Section {
                    LabeledContent(
                        "Refused",
                        value: "\(words.changes(refused.count)), \(words.date(refused.last, isInSentence: true))")
                    lastSynced
                    Button("OK, I've seen it") {
                        Task { await model.acknowledgeRefused() }
                    }
                    .foregroundStyle(style.accent(.today))
                } footer: {
                    Text(
                        "Someone may have got into your Cloudflare account. Change its password, and check who can sign in "
                            + "to it. They can't read what you wrote.")
                }
            } else {
                Section {
                    lastSynced
                    LabeledContent(
                        "Waiting to be sent",
                        value: model.unsentCount == 0 ? "Nothing" : words.changes(model.unsentCount))
                    if isSignedOut, let signIn = model.signIn {
                        Button("Sign in") { signIn.open(in: .settings) }
                            .foregroundStyle(style.accent(.today))
                    } else {
                        Button(buttonTitle) { model.syncNow() }
                            .foregroundStyle(style.accent(.today))
                            .disabled(model.status == .waitingForKey)
                    }
                } footer: {
                    if case .clockWrong = model.status { Text(Self.clockAdvice(on: DeviceName.current)) }
                    if case .signedOut(let reason) = model.status {
                        Text(Self.signedOutNote(reason, on: DeviceName.current))
                    }
                }
            }
            if let signIn = model.signIn, !isSignedOut {
                DevicesSection(model: model, signIn: signIn, words: words)
            }
            if showsKept {
                #if os(macOS)
                KeptTextsSection(model: model, words: words)
                #else
                Section {
                    keptRow
                } footer: {
                    Text(KeptEntry.explanation)
                }
                #endif
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var summary: some View {
        let card = SyncCard(model.status, refused: model.refused, on: DeviceName.current, words: words)
        let status = AtriumStatusLabel(card.status, kind: card.kind)
        let isWaiting = model.status == .waitingForKey && model.refused == nil
        let message = isWaiting ? Text("\(card.message) \(Self.encryptionLink)") : Text(card.message)
        AtriumSummary("Sync", systemImage: "arrow.triangle.2.circlepath", status: status, message: message)
            .environment(
                \.openURL,
                OpenURLAction { _ in
                    openEncryption()
                    return .handled
                }
            )
            .accessibilityActions {
                // The card reads as one phrase, so its link is an action of the whole card.
                if isWaiting { Button("Open Encryption", action: openEncryption) }
            }
    }

    private static let encryptionLink: AttributedString = {
        var link = AttributedString("Open Encryption")
        // Any address will do: the card opens Encryption whatever it says.
        link.link = URL(string: "atrium://settings")
        return link
    }()

    private var lastSynced: some View {
        LabeledContent("Last synced", value: model.lastSynced.map { words.date($0) } ?? "Not yet")
    }

    private var buttonTitle: String {
        switch model.status {
        case .cantConnect, .failed: "Try now"
        case .clockWrong: "Check the clock again"
        case .checking, .signedOut, .upToDate, .sending, .waitingForKey: "Sync now"
        }
    }

    private var isSignedOut: Bool {
        if case .signedOut = model.status { true } else { false }
    }

    private static func signedOutNote(_ reason: SignedOut, on device: String) -> String {
        "Your changes stay on this \(device). They go to your other devices once you sign in"
            + (reason == .neverSignedIn ? "." : " again.")
    }

    private static func clockAdvice(on device: String) -> String {
        #if os(macOS)
        let place = "In System Settings, go to General › Date & Time and turn on “Set time and date automatically”."
        #else
        let place = "In the Settings app, go to General › Date & Time and turn on Set Automatically."
        #endif
        return "\(place) Sync starts again by itself. Your changes stay on this \(device) until then."
    }

    /// While something needs the owner, the kept texts show only if there are any.
    private var showsKept: Bool {
        switch model.status {
        case .clockWrong, .signedOut: model.kept?.isEmpty == false
        default: model.refused == nil || model.kept?.isEmpty == false
        }
    }

    #if os(iOS)
    @ViewBuilder private var keptRow: some View {
        if let kept = model.kept, kept.isEmpty {
            LabeledContent("Kept text", value: "None")
        } else {
            NavigationLink(value: SyncPage.keptTexts) {
                LabeledContent("Kept text") {
                    if let kept = model.kept { Text(kept.count, format: .number) }
                }
            }
        }
    }
    #endif
}
