import DesignSystem
import SwiftUI

/// The devices that are signed in to sync, in Settings › Sync. On iPhone and iPad each leads to a page of its own. The Mac has
/// all of it here.
struct DevicesSection: View {
    let model: SyncModel
    let signIn: SignInModel
    let words: SyncWords
    @Environment(\.atriumStyle) private var style

    var body: some View {
        Section {
            if let devices = signIn.devices {
                ForEach(devices.inOrder) { device in
                    #if os(macOS)
                    DeviceRow(device: device, model: model, signIn: signIn, words: words)
                    #else
                    NavigationLink(value: SyncPage.device(device.id)) {
                        LabeledContent {
                            Text(device.isThis ? device.name : words.seen(device, isShort: true))
                        } label: {
                            Label(device.kind.name, systemImage: device.kind.systemImage)
                        }
                    }
                    #endif
                }
            } else {
                Text(signIn.areDevicesOutdated ? "Atrium can't get the list right now." : "Getting the list")
                    .foregroundStyle(style.textSecondary)
            }
            if signIn.devices != nil, signIn.areDevicesOutdated {
                AtriumStatusLabel("Atrium can't check for other devices right now.", kind: .info)
            }
        } header: {
            Text("Devices")
        } footer: {
            #if os(macOS)
            Text("A removed device stops syncing at once. What's already on it stays there.")
            #endif
        }
        .task { await signIn.openDevices() }
        .marksSeen(signIn.devices ?? [], in: signIn)
    }
}

#if os(macOS)
private struct DeviceRow: View {
    let device: SignedInDevice
    let model: SyncModel
    let signIn: SignInModel
    let words: SyncWords
    @State private var isAsking = false
    @Environment(\.atriumStyle) private var style

    var body: some View {
        HStack(spacing: style.theme.spacing.small) {
            Label {
                VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                    Text(device.name)
                    Text(
                        device.isThis
                            ? "Signed in \(words.date(device.signedInAt, isInSentence: true))" : words.seen(device)
                    )
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
                }
            } icon: {
                Image(systemName: device.kind.systemImage)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: style.theme.spacing.small)
            Button(device.removal.action, role: device.isThis ? nil : .destructive) { isAsking = true }
                .foregroundStyle(device.isThis ? style.textPrimary : style.dangerText)
                .buttonStyle(.bordered)
                .accessibilityLabel("\(device.removal.action) \(device.name)")
                .removes(device, from: signIn, model: model, words: words, isAsking: $isAsking) {}
        }
    }
}
#else
/// One device, on iPhone and iPad: when it was here, and the way to remove it.
struct DeviceView: View {
    let model: SyncModel
    let id: SignedInDevice.ID

    var body: some View {
        UpToTheMinute(clock: model.clock) { words in
            if let signIn = model.signIn {
                DeviceForm(model: model, signIn: signIn, device: signIn.devices?.first { $0.id == id }, words: words)
            }
        }
        .task { await model.signIn?.openDevices() }
    }
}

private struct DeviceForm: View {
    let model: SyncModel
    let signIn: SignInModel
    let device: SignedInDevice?
    let words: SyncWords
    @State private var isAsking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atriumStyle) private var style

    var body: some View {
        Form {
            if let device {
                Section {
                    LabeledContent("Signed in", value: words.date(device.signedInAt))
                    if !device.isThis {
                        LabeledContent("Last seen", value: words.lastSeen(device))
                    }
                }
                Section {
                    Button(buttonTitle(for: device), role: .destructive) { isAsking = true }
                        .foregroundStyle(style.dangerText)
                        .removes(device, from: signIn, model: model, words: words, isAsking: $isAsking) { dismiss() }
                } footer: {
                    Text(footer(for: device))
                }
                .marksSeen([device], in: signIn)
            } else {
                Section {
                    Text(signIn.devices == nil ? "Getting this device" : "This device was removed.")
                        .foregroundStyle(style.textSecondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(device?.name ?? "Device")
    }

    private func buttonTitle(for device: SignedInDevice) -> String {
        device.isThis ? "Sign out" : "Remove this \(device.kind.name)"
    }

    private func footer(for device: SignedInDevice) -> String {
        device.isThis
            ? "This \(device.kind.name) stops syncing until you sign in again. Everything on it stays here."
            : "It stops syncing at once, and has to sign in to sync again. What's already on it stays there. If you've lost "
                + "it, erase it with Find My too."
    }
}
#endif

extension [SignedInDevice] {
    /// This one first, then the others, the last seen first.
    var inOrder: [SignedInDevice] {
        sorted { ($0.isThis ? 1 : 0, $0.seenAt, $0.id) > ($1.isThis ? 1 : 0, $1.seenAt, $1.id) }
    }
}

extension View {
    /// Notes that the owner has these devices in front of them, so Today stops telling them of a new one.
    fileprivate func marksSeen(_ devices: [SignedInDevice], in model: SignInModel) -> some View {
        modifier(MarksSeen(devices: devices, model: model))
    }

    /// Asks before it removes a device, or signs this one out, and says so if it couldn't.
    fileprivate func removes(
        _ device: SignedInDevice, from signIn: SignInModel, model: SyncModel, words: SyncWords, isAsking: Binding<Bool>,
        whenDone: @escaping () -> Void
    ) -> some View {
        modifier(
            RemovesDevice(
                device: device, signIn: signIn, unsent: model.unsentCount, words: words, isAsking: isAsking,
                whenDone: whenDone))
    }
}

private struct MarksSeen: ViewModifier {
    let devices: [SignedInDevice]
    let model: SignInModel
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.onChange(of: appearsActive ? model.newDevices.map(\.id) : [], initial: true) {
            if appearsActive { model.saw(devices) }
        }
    }
}

private struct RemovesDevice: ViewModifier {
    let device: SignedInDevice
    let signIn: SignInModel
    let unsent: Int
    let words: SyncWords
    @Binding var isAsking: Bool
    let whenDone: () -> Void
    @State private var problem: SyncProblem?

    func body(content: Content) -> some View {
        let removal = device.removal
        content
            .alert(removal.title, isPresented: $isAsking) {
                Button("Cancel", role: .cancel) {}
                Button(removal.action, role: .destructive) {
                    Task { await remove() }
                }
            } message: {
                Text(removal.message(unsent: unsent, words: words))
            }
            .alert(
                removal.failureTitle,
                isPresented: Binding {
                    problem != nil
                } set: {
                    if !$0 { problem = nil }
                },
                presenting: problem
            ) { _ in
            } message: {
                Text(removal.failure($0, on: DeviceName.current))
            }
    }

    private func remove() async {
        do throws(SyncProblem) {
            if device.isThis { try await signIn.signOut() } else { try await signIn.remove(device) }
            whenDone()
        } catch {
            problem = error
        }
    }
}
