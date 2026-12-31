import Foundation
import Observation
import Persistence

/// Signs this device in to sync and out again, and holds the list of the devices that are in, for their screens (ADR 0025).
/// `DeviceAccess` does the work.
@Observable
@MainActor
public final class SignInModel {
    /// Where the screens show: over the app's windows, or over Settings, for an owner who signs in from there.
    public enum Place: Sendable {
        case window, settings
    }

    /// A screen for getting in.
    public enum Screen: Equatable, Sendable {
        /// With the passkey, on every device but the first.
        case signIn
        /// With a setup code, which makes the passkey.
        case setUp
    }

    /// Why the last try didn't work.
    enum Problem: Equatable {
        /// What the owner typed can't be a setup code.
        case notACode
        case signIn(SignInProblem)
    }

    /// The screen that the owner asked for, or is using.
    private var opened: (screen: Screen, place: Place)?
    public private(set) var isWorking = false
    private(set) var problem: Problem?
    /// The devices that are in, or `nil` until Atrium has the list.
    private(set) var devices: [SignedInDevice]?
    /// Whether Atrium couldn't get the list just now, so `devices` may be old.
    private(set) var areDevicesOutdated = false
    private var memory: SignInMemory.State

    /// How the owner unlocks the passkey, such as "Face ID".
    let unlockMethod: String
    /// What else to do once this device is in, before the screen closes. The app sets it (`AppModel`).
    @ObservationIgnored public var whenIn: (@MainActor () async -> Void)?

    @ObservationIgnored private let access: DeviceAccess
    @ObservationIgnored private let storage: SignInMemory
    @ObservationIgnored private let uptime: @Sendable () -> ContinuousClock.Instant
    /// Before this, a sync that ends doesn't make Atrium ask for the list.
    @ObservationIgnored private var nextLook: ContinuousClock.Instant?
    /// How many devices were removed here, this one too. A list that was asked for before a removal would bring one back.
    @ObservationIgnored private var removals = 0

    init(
        access: DeviceAccess, memory: SignInMemory, unlockMethod: String,
        uptime: @escaping @Sendable () -> ContinuousClock.Instant
    ) {
        self.access = access
        self.storage = memory
        self.memory = memory.load()
        self.unlockMethod = unlockMethod
        self.uptime = uptime
    }

    // MARK: - What to show

    /// Why this device is signed out, or `nil` while it's in.
    var signedOut: SignedOut? { access.login.signedOut }

    /// The screen that shows in `place`, if any. A device that never signed in shows it by itself, until the owner puts it off.
    public func screen(in place: Place) -> Screen? {
        if let opened { return opened.place == place ? opened.screen : nil }
        return place == .window && signedOut == .neverSignedIn && !memory.isPutOff ? .signIn : nil
    }

    /// Whether Today still offers to sign in, because the owner put it off.
    var isPutOff: Bool { signedOut == .neverSignedIn && memory.isPutOff }

    /// The other devices that signed in since the owner last saw the list on this one, the latest first.
    var newDevices: [SignedInDevice] {
        guard signedOut == nil, let known = memory.known else { return [] }
        return (devices ?? []).filter { !$0.isThis && !known.contains($0.id) }.sorted { $0.signedInAt > $1.signedInAt }
    }

    // MARK: - Moving between the screens

    /// Shows the screen for signing in, because the owner asked for it.
    public func open(in place: Place) {
        guard !isWorking, signedOut != nil else { return }
        show(.signIn, in: place)
    }

    /// "Not now", and swiping the screen away. Atrium works as before, and Today keeps a notice.
    public func putOff() {
        guard !isWorking else { return }
        remember { $0.isPutOff = true }
        opened = nil
        problem = nil
    }

    /// "This is my first device".
    func startSettingUp() {
        show(.setUp, in: opened?.place ?? .window)
    }

    /// Back from setting up to signing in.
    func backToSignIn() {
        show(.signIn, in: opened?.place ?? .window)
    }

    /// The owner types the code again.
    func clearProblem() {
        problem = nil
    }

    private func show(_ screen: Screen, in place: Place) {
        opened = (screen, place)
        problem = nil
    }

    // MARK: - Getting in and out

    /// "Sign in with passkey".
    func signIn() async {
        await getIn(from: .signIn) { access async throws(SignInProblem) in try await access.signIn() }
    }

    /// "Make my passkey".
    func setUp(typed text: String) async {
        guard let code = SetupCode(typed: text) else {
            problem = .notACode
            return
        }
        await getIn(from: .setUp) { access async throws(SignInProblem) in try await access.setUp(with: code) }
    }

    private func getIn(from screen: Screen, _ try: (DeviceAccess) async throws(SignInProblem) -> Void) async {
        guard !isWorking else { return }
        // The screen stays until all of it is done, though the device is in a moment before that.
        show(screen, in: opened?.place ?? .window)
        isWorking = true
        defer { isWorking = false }
        do throws(SignInProblem) {
            try await `try`(access)
        } catch {
            problem = .signIn(error)
            return
        }
        // If this device signs out some day and forgets its login, such as on a new iPhone, it asks by itself again.
        remember { $0.isPutOff = false }
        nextLook = nil
        await whenIn?()
        opened = nil
    }

    /// Signs this device out. What's on it stays.
    func signOut() async throws(SyncProblem) {
        try await access.signOut()
        removals += 1
        devices = nil
    }

    // MARK: - The devices that are in

    /// Gets the list, because its screen opened.
    func openDevices() async {
        guard signedOut == nil else { return }
        let removalsBefore = removals
        do throws(SyncProblem) {
            let list = try await access.devices()
            if removals == removalsBefore { take(list) }
        } catch {
            areDevicesOutdated = true
        }
    }

    /// Removes another device. The service refuses it from then on, and what's on it stays there.
    func remove(_ device: SignedInDevice) async throws(SyncProblem) {
        let list = try await access.remove(device)
        removals += 1
        take(list)
    }

    /// A sync has ended well, so the service is there. Atrium looks for new devices if it hasn't for an hour.
    func syncEnded() async {
        if let nextLook, uptime() < nextLook { return }
        // If it fails, the next sync that ends well is soon enough only after a minute.
        nextLook = uptime() + .seconds(60)
        await openDevices()
        if !areDevicesOutdated { nextLook = uptime() + .seconds(3600) }
    }

    /// The owner has these devices in front of them.
    func saw(_ seen: [SignedInDevice]) {
        let new = Set(newDevices.map(\.id)).intersection(seen.map(\.id))
        guard !new.isEmpty else { return }
        remember { $0.known?.formUnion(new) }
    }

    private func take(_ list: [SignedInDevice]) {
        devices = list
        areDevicesOutdated = false
        guard memory.known == nil else { return }
        // The owner signed in here, and knows the devices that were in by then. The list can come much later, because a device
        // without a key doesn't sync.
        let signedInAt = list.first(where: \.isThis)?.signedInAt ?? .distantFuture
        remember { $0.known = Set(list.filter { $0.signedInAt <= signedInAt }.map(\.id)) }
    }

    private func remember(_ change: (inout SignInMemory.State) -> Void) {
        change(&memory)
        storage.save(memory)
    }
}
