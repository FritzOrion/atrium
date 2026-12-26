import Core
import DesignSystem
import Persistence
import Sealing
import SwiftUI

/// Settings › Privacy & data › Encryption: whether Atrium encrypts, its key, and the recovery code, which the
/// owner can check or replace here.
public struct EncryptionSettingsView: View {
    private let model: EncryptionModel
    @State private var isCheckingCode = false
    @Environment(\.atriumStyle) private var style
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    public init(model: EncryptionModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                summary
                if case .failed = model.status {
                    Button("Try again") {
                        Task { await model.retry() }
                    }
                }
            }
            if case .ready(let keys, let code) = model.status {
                Section {
                    LabeledContent(keys.count == 1 ? "Key" : "Keys") {
                        Text(keys.map(\.rawValue).formatted(.list(type: .and)))
                            .font(.atrium(.code))
                    }
                    LabeledContent("Kept in", value: "iCloud Keychain")
                    LabeledContent("Recovery code", value: Self.describe(code, dates: dates))
                }
                Section {
                    if Self.canCheck(code) {
                        Button("Check my recovery code") { isCheckingCode = true }
                    }
                    Button(model.hasRecoveryCode ? "Make a new recovery code" : "Make a recovery code") {
                        Task { await model.makeNewCode(fromSettings: true) }
                    }
                    .disabled(model.isWorking)
                } footer: {
                    Text(footer)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Encryption")
        .sheet(isPresented: $isCheckingCode) {
            CheckCodeSheet(model: model)
        }
        .encryptionScreens(model, in: .settings)
    }

    /// Whether Atrium encrypts, in a sentence.
    private var summary: some View {
        let spacing = style.theme.spacing
        return HStack(alignment: .top, spacing: spacing.medium) {
            AtriumModuleGlyph(systemImage: "lock", accent: .today, size: 36)
            VStack(alignment: .leading, spacing: spacing.xSmall) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: spacing.small) {
                        title
                        status
                    }
                    VStack(alignment: .leading, spacing: spacing.xxSmall) {
                        title
                        status
                    }
                }
                Text(explanation)
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, spacing.xxSmall)
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text("Encryption")
            .font(.atrium(.cardTitle))
            .foregroundStyle(style.textPrimary)
    }

    private var status: some View {
        EncryptionStatusLabel(model: model)
    }

    private var explanation: String {
        switch model.status {
        case .loading:
            "Atrium is reading its key."
        case .unavailable:
            "This build of Atrium can't use iCloud Keychain, where your key lives. A build signed through the Apple "
                + "Developer Program can. Until then, Atrium can't save data that syncs."
        case .failed(.database):
            "Atrium couldn't open its database on this device, so it can't show or save your data."
        case .failed:
            "Atrium can't read its key from the keychain right now, so changes to your data can't be saved."
        case .noKey:
            model.expectsExistingKey
                ? "Your key comes to this \(DeviceName.current) through iCloud Keychain. Today shows what to check."
                : "Atrium shows how to set it up when it opens."
        case .ready:
            "Atrium locks your data on this device before it syncs. The sync service sees when things change, never "
                + "what they say."
        }
    }

    /// How a date shows, such as "Mar 3, 2027", in the view's locale, calendar and time zone.
    private var dates: Date.FormatStyle {
        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone)
    }

    private var footer: String {
        let check = "Atrium asks for \(model.ownerCheckMethod) first."
        return model.hasRecoveryCode ? "A new code replaces the old one, which stops working. \(check)" : check
    }

    /// The status beside "Encryption", and what kind it is.
    static func status(_ status: EncryptionModel.Status, expectsExistingKey: Bool) -> (String, AtriumStatusKind) {
        switch status {
        case .loading: ("Checking", .info)
        case .unavailable: ("Not available in this build", .info)
        case .failed(.database): ("Can't open the database", .danger)
        case .failed: ("Can't reach the key", .warning)
        case .noKey: expectsExistingKey ? ("Waiting for your key", .warning) : ("Not set up", .info)
        case .ready: ("On", .success)
        }
    }

    /// How the recovery code stands, in a few words, with its date in `dates`.
    static func describe(_ code: KeyState.Backup, dates: Date.FormatStyle) -> String {
        switch code {
        case .none: "Not made yet"
        case .complete(let madeAt): "Made \(madeAt.formatted(dates))"
        case .incomplete: "Doesn't cover every key"
        case .unreadable: "Can't be read on this device"
        }
    }

    /// Whether there's a code to check: one whose locked copy this device can read.
    static func canCheck(_ code: KeyState.Backup) -> Bool {
        switch code {
        case .complete, .incomplete: true
        case .none, .unreadable: false
        }
    }
}

/// "Check my recovery code": whether the paper's code opens the key. It changes nothing.
struct CheckCodeSheet: View {
    let model: EncryptionModel
    @State private var text = ""
    @State private var result: Result<Void, EncryptionError>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atriumTheme) private var theme
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumForcedAccessibility) private var forced

    var body: some View {
        ScreenLayout(
            back: .cancel { dismiss() },
            title: "Check your recovery code",
            message:
                "Type the 28 characters from your paper. Atrium checks that they open your key, and changes nothing."
        ) {
            RecoveryCodeField(text: $text, error: error)
            if case .success = result {
                AtriumStatusLabel("This code opens your key. Keep the paper safe.", kind: .success)
            }
        } actions: {
            if case .success = result {
                Button {
                    dismiss()
                } label: {
                    WideLabel("Done")
                }
                .buttonStyle(.atriumPrimary(.today))
            } else {
                Button {
                    Task { await check() }
                } label: {
                    WorkingLabel("Check", isWorking: model.isWorking)
                }
                .buttonStyle(.atriumPrimary(.today))
                .disabled(text.isEmpty || model.isWorking)
            }
        }
        .onChange(of: text) { result = nil }
        .atriumDesignRoot(theme: theme, phase: phase, forcing: forced)
    }

    private var error: EncryptionError? {
        guard case .failure(let error) = result else { return nil }
        return error
    }

    private func check() async {
        do throws(EncryptionError) {
            try await model.check(typed: text)
            result = .success(())
        } catch {
            result = .failure(error)
        }
    }
}

/// Whether Atrium encrypts, in a word or two with its icon, such as "On" or "Waiting for your key".
public struct EncryptionStatusLabel: View {
    private let model: EncryptionModel

    public init(model: EncryptionModel) {
        self.model = model
    }

    public var body: some View {
        let (text, kind) = EncryptionSettingsView.status(model.status, expectsExistingKey: model.expectsExistingKey)
        AtriumStatusLabel(text, kind: kind)
    }
}
