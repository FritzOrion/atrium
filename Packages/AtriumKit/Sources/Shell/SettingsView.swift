import Core
import DesignSystem
import Encryption
import ModuleKit
import SwiftUI
import Sync

#if os(macOS)
/// A tab of the Settings window.
enum SettingsTab: Hashable {
    case appearance, privacy, encryption, sync, about
}
#else
/// A page that Settings opens over its first one. Sync has pages of its own (`SyncPage`).
enum SettingsPage: Hashable {
    case privacy, encryption
}
#endif

/// Settings: appearance, privacy & data, encryption, sync, and about.
///
/// On the Mac it's the Settings window, shared by every window. On iOS it's a sheet in one window, which
/// `window` names.
public struct SettingsView: View {
    @Bindable private var app: AppModel
    private let window: WindowModel?
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    public init(app: AppModel, window: WindowModel? = nil) {
        self.app = app
        self.window = window
    }

    public var body: some View {
        #if os(macOS)
        TabView(selection: $app.settingsTab) {
            Tab("Appearance", systemImage: "paintpalette", value: SettingsTab.appearance) {
                Form { AppearanceSection(app: app) }.formStyle(.grouped)
            }
            Tab("Privacy & Data", systemImage: "hand.raised", value: SettingsTab.privacy) {
                PrivacyDataView()
            }
            if let encryption = app.encryption {
                Tab("Encryption", systemImage: "lock", value: SettingsTab.encryption) {
                    EncryptionSettingsView(model: encryption)
                }
            }
            if let sync = app.sync {
                Tab("Sync", systemImage: "arrow.triangle.2.circlepath", value: SettingsTab.sync) {
                    SyncSettingsView(model: sync) { app.settingsTab = .encryption }
                }
            }
            Tab("About", systemImage: "info.circle", value: SettingsTab.about) {
                Form { AboutSection(app: app, window: window) }.formStyle(.grouped)
            }
        }
        .frame(width: 620, height: 560)
        .atriumDesignRoot(phase: app.phase, forcing: app.forcedAccessibility)
        #else
        NavigationStack(path: path) {
            Form {
                AppearanceSection(app: app)
                Section {
                    if let sync = app.sync {
                        NavigationLink(value: SyncPage.sync) {
                            LabeledContent {
                                SyncStatusLabel(model: sync)
                            } label: {
                                Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                    }
                    NavigationLink(value: SettingsPage.privacy) {
                        Label("Privacy & data", systemImage: "hand.raised")
                    }
                } footer: {
                    Text("No analytics, ads or tracking. See every place your data can go.")
                }
                AboutSection(app: app, window: window)
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .privacy: PrivacyDataView(encryption: app.encryption)
                case .encryption: if let encryption = app.encryption { EncryptionSettingsView(model: encryption) }
                }
            }
            .navigationDestination(for: SyncPage.self) { page in
                if let sync = app.sync {
                    SyncPageView(page, model: sync) { window?.settingsPath.append(SettingsPage.encryption) }
                }
            }
        }
        .atriumDesignRoot(phase: app.phase, forcing: app.forcedAccessibility)
        #endif
    }

    #if os(iOS)
    private var path: Binding<NavigationPath> {
        Binding {
            window?.settingsPath ?? NavigationPath()
        } set: {
            window?.settingsPath = $0
        }
    }
    #endif
}

private struct AppearanceSection: View {
    let app: AppModel

    var body: some View {
        Section {
            // One theme so far (ADR 0012); this becomes a picker when there are more.
            LabeledContent("Theme", value: Theme.glassAndDepth.name)
            Picker("Time of day", selection: timeOfDay) {
                Text("Follow the clock").tag(DayPhase?.none)
                ForEach(DayPhase.allCases) { phase in
                    Text(phase.title).tag(DayPhase?.some(phase))
                }
            }
        } header: {
            Text("Appearance")
        } footer: {
            Text("Atrium follows your system's Increase Contrast, Reduce Transparency and Reduce Motion settings.")
        }
    }

    /// Choosing the clock's own time of day is the same as following the clock.
    private var timeOfDay: Binding<DayPhase?> {
        Binding(get: { app.phaseOverride }, set: { app.previewDayPhase($0) })
    }
}

private struct AboutSection: View {
    let app: AppModel
    let window: WindowModel?
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        Section {
            LabeledContent("Version", value: Self.version)
            LabeledContent("Analytics", value: "None")
            Button(action: openGallery) {
                Label("Open the design gallery", systemImage: "swatchpalette")
            }
            .disabled(app.registry.module(.gallery) == nil)
        } header: {
            Text("About \(app.owner.appDisplayName)")
        } footer: {
            Text("A personal command center, built for one owner.")
        }
    }

    private func openGallery() {
        #if os(macOS)
        WindowRevealer(app: app, openWindow: openWindow).reveal(.gallery)
        #else
        window?.isSettingsPresented = false
        window?.select(.gallery)
        #endif
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "–"
        let build = info["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }
}

/// Every place Atrium's data can go, with who can read it and how long it's kept (ADR 0013). On iOS it leads to
/// Encryption; the Mac's Settings window has a tab for it.
struct PrivacyDataView: View {
    var encryption: EncryptionModel?

    var body: some View {
        Form {
            Section {
                Label("No analytics, ads or tracking", systemImage: "eye.slash")
                Label("Every account Atrium uses is yours", systemImage: "person.badge.key")
                Label("Personal content is encrypted on your devices before it syncs", systemImage: "lock")
            } footer: {
                Text("Atrium doesn't store any of your data yet. Each feature adds its entry below before it ships.")
            }
            #if os(iOS)
            if let encryption {
                Section {
                    NavigationLink(value: SettingsPage.encryption) {
                        LabeledContent {
                            EncryptionStatusLabel(model: encryption)
                        } label: {
                            Label("Encryption", systemImage: "lock.shield")
                        }
                    }
                }
            }
            #endif
            ForEach(PrivacyCatalog.sections) { section in
                Section {
                    ForEach(section.places) { place in
                        DataPlaceRow(place: place)
                    }
                } header: {
                    Text(section.title)
                } footer: {
                    if let footer = section.footer {
                        Text(footer)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Privacy & data")
    }
}

private struct DataPlaceRow: View {
    let place: DataPlace
    @Environment(\.atriumStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xSmall) {
            // The status sits beside the name when both fit, and under it otherwise.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: style.theme.spacing.small) {
                    name
                    Spacer(minLength: style.theme.spacing.small)
                    status
                }
                VStack(alignment: .leading, spacing: style.theme.spacing.xSmall) {
                    name
                    status
                }
            }
            detail("Holds", place.holds)
            detail("Who can read it", place.whoCanRead)
            detail("Kept for", place.keptFor)
        }
        .padding(.vertical, style.theme.spacing.xSmall)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Label(place.name, systemImage: place.systemImage)
            .font(.atrium(.body).weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var status: some View {
        switch place.status {
        case .inUse: AtriumStatusLabel("In use", kind: .success)
        case .arrives(let phase): AtriumChip("Arrives in \(phase)")
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        Text("\(Text("\(title):").foregroundStyle(style.textSecondary)) \(value)")
            .font(.atrium(.callout))
            .fixedSize(horizontal: false, vertical: true)
    }
}
