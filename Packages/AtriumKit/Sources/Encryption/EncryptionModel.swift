import Core
import Foundation
import Observation
import Persistence
import Sealing

/// The state behind Atrium's encryption screens (ADR 0018): setting up the key, waiting for it, the recovery code,
/// and what Settings and Today show about them.
///
/// It works through `KeyManager`, which looks after the keys. Making a model has no side effects: `start()`
/// opens Atrium's database, off the main thread.
@Observable
@MainActor
public final class EncryptionModel {
    /// How the keys stand on this device.
    public enum Status: Equatable, Sendable {
        /// Atrium hasn't read the keys yet.
        case loading
        /// This build of Atrium can't use iCloud Keychain. That needs an app signed through the Apple Developer
        /// Program.
        case unavailable
        /// The keychain or Atrium's database failed.
        case failed(Failure)
        /// No key has reached this device yet.
        case noKey
        /// The keys on this device, the one that seals new values first, and how the recovery code stands.
        case ready(keys: [KeyID], code: KeyState.Backup)
    }

    public enum Failure: Equatable, Sendable {
        /// The keychain stays locked until the device is first unlocked after it starts.
        case keychainLocked
        case keychain
        case database
    }

    /// A step of setting up or recovering, shown over the app.
    public enum Screen: Equatable, Sendable {
        /// "Have you used Atrium on another device?"
        case ask
        /// A new recovery code.
        case code(NewCode)
        /// Typing two groups of the new code, to check that it's written down.
        case check(NewCode)
        /// Waiting for the key to come from another device.
        case waiting
        /// Typing the recovery code, to get the key back.
        case recover
    }

    public private(set) var status: Status = .loading
    /// The code being made, until it's saved or the owner stops.
    public private(set) var newCode: NewCode?
    /// Whether the check shows instead of the new code.
    public private(set) var isChecking = false
    /// Whether the owner said they've used Atrium on another device, so this one waits for that key instead of
    /// making one. Atrium remembers it on this device.
    public private(set) var expectsExistingKey: Bool
    /// Whether the owner is typing the recovery code.
    public private(set) var isRecovering = false
    /// Whether the owner chose "Look around meanwhile". Today then shows a notice instead.
    public private(set) var isWaitingScreenHidden = false
    /// Whether a step is under way, such as saving the new code. Screens disable their actions meanwhile.
    public private(set) var isWorking = false

    @ObservationIgnored private let open: @Sendable () async throws -> KeyManager
    @ObservationIgnored private let memory: SetupMemory
    @ObservationIgnored private let ownerCheck: any OwnerCheck
    @ObservationIgnored private let makeCode: @Sendable () -> RecoveryCode
    @ObservationIgnored private let pickGroups: @Sendable () -> [Int]
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private var manager: KeyManager?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    /// What a demo does once the model has started (`demo(_:)`).
    @ObservationIgnored var demoSteps: (@MainActor (EncryptionModel) async -> Void)?

    /// - Parameters:
    ///   - open: Opens Atrium's database and returns the key manager for it. It runs once, off the main thread.
    ///   - memory: Where this device's answer to "Have you used Atrium on another device?" is kept.
    ///   - ownerCheck: Face ID, Touch ID or the passcode, before a new code shows after setup.
    ///   - makeCode: Makes new codes. Tests pass fixed ones.
    ///   - pickGroups: Picks the two groups the check asks for, from 0 to 6. Tests pass fixed ones.
    ///   - pollInterval: How often Atrium looks for the key while it waits.
    public init(
        open: @escaping @Sendable () async throws -> KeyManager,
        memory: SetupMemory,
        ownerCheck: any OwnerCheck,
        makeCode: @escaping @Sendable () -> RecoveryCode = { RecoveryCode.generate() },
        pickGroups: @escaping @Sendable () -> [Int] = { NewCode.randomGroups() },
        pollInterval: Duration = .seconds(5)
    ) {
        self.open = open
        self.memory = memory
        self.ownerCheck = ownerCheck
        self.makeCode = makeCode
        self.pickGroups = pickGroups
        self.pollInterval = pollInterval
        self.expectsExistingKey = memory.load()
    }

    // MARK: - What to show

    /// The screen Atrium shows over its windows, if any.
    public var screen: Screen? {
        if let newCode, newCode.reason != .replace {
            return isChecking ? .check(newCode) : .code(newCode)
        }
        guard status == .noKey else { return nil }
        if isRecovering { return .recover }
        if expectsExistingKey { return isWaitingScreenHidden ? nil : .waiting }
        return .ask
    }

    /// The screen Settings shows over itself: a new code made from there.
    public var settingsScreen: Screen? {
        guard let newCode, newCode.reason == .replace else { return nil }
        return isChecking ? .check(newCode) : .code(newCode)
    }

    /// What Today tells the owner, if anything.
    public var notice: Notice? {
        guard newCode == nil else { return nil }
        switch status {
        case .loading, .unavailable:
            return nil
        case .failed(let failure):
            return failure == .database ? .databaseFailed : .keyUnreachable
        case .noKey:
            return expectsExistingKey && isWaitingScreenHidden && !isRecovering ? .waitingForKey : nil
        case .ready(_, let code):
            switch code {
            // Only the device that made the key asks: on one that waited for it, the code came from elsewhere.
            case .none: return expectsExistingKey ? nil : .finishRecoveryCode
            case .incomplete: return .newRecoveryCodeNeeded
            case .complete, .unreadable: return nil
            }
        }
    }

    /// Whether a recovery code was made, whether or not it covers every key.
    public var hasRecoveryCode: Bool {
        guard case .ready(_, let code) = status else { return false }
        if case .none = code { return false }
        return true
    }

    /// What the owner's check asks for, such as "Face ID", for words such as "Atrium asks for Face ID first".
    public var ownerCheckMethod: String { ownerCheck.method }

    // MARK: - Starting

    /// Opens Atrium's database and reads the keys. Only the first call opens it; later ones wait for it. After a
    /// failure, the next call tries again.
    public func start() async {
        if loading == nil {
            loading = Task { await load() }
        }
        await loading?.value
    }

    /// Reads the keys again. Atrium calls it when the app becomes active, and every few seconds while it waits for
    /// the key.
    public func refresh() async {
        guard let manager else { return }
        do {
            apply(try await manager.refresh())
        } catch {
            status = .failed(.database)
            updatePolling()
        }
    }

    /// Tries again after a failure: opens the database if it didn't open, and reads the keys.
    public func retry() async {
        if manager == nil {
            await start()
        } else {
            await refresh()
        }
    }

    // MARK: - Setting up

    /// "No, this is my first": makes the key, then shows a new recovery code.
    ///
    /// No owner check is needed here: there's no data yet. If a key arrived meanwhile, Atrium keeps it instead, and
    /// shows a code for it unless one already covers it.
    public func setUpFirstDevice() async throws(EncryptionError) {
        let manager = try requireManager()
        try await work { () throws(EncryptionError) in
            do throws(KeyManagerError) {
                apply(try await manager.makeFirstKey())
            } catch {
                throw .keys(error)
            }
        }
        guard case .ready(_, let code) = status else { return }
        if case .complete = code { return }
        showNewCode(.setup)
    }

    /// "Yes, I have": waits for the key from another device.
    public func waitForKey() {
        rememberExpectsExistingKey(true)
        isWaitingScreenHidden = false
        isRecovering = false
        updatePolling()
    }

    /// Back from waiting to the question, for an owner who hasn't used Atrium anywhere else after all.
    public func backToQuestion() {
        rememberExpectsExistingKey(false)
        isRecovering = false
        updatePolling()
    }

    /// "Look around meanwhile": closes the waiting screen. Today shows a notice until the key arrives.
    public func hideWaitingScreen() {
        isWaitingScreenHidden = true
    }

    /// Today's "Details": shows the waiting screen again.
    public func showWaitingScreen() {
        isWaitingScreenHidden = false
        isRecovering = false
    }

    // MARK: - Recovering

    /// "Use my recovery code".
    public func showRecovery() {
        isRecovering = true
        isWaitingScreenHidden = false
    }

    /// Back from typing the code to waiting.
    public func backToWaiting() {
        isRecovering = false
    }

    /// "Unlock": gets the keys back with the code the owner typed, and stores them in iCloud Keychain.
    public func recover(typed text: String) async throws(EncryptionError) {
        let manager = try requireManager()
        let code = try Self.read(text)
        try await work { () throws(EncryptionError) in
            do throws(KeyManagerError) {
                apply(try await manager.recover(with: code))
            } catch {
                throw .keys(error)
            }
        }
    }

    /// Settings' "Check my recovery code": whether the code the owner typed opens the locked copy. It changes
    /// nothing.
    public func check(typed text: String) async throws(EncryptionError) {
        let manager = try requireManager()
        let code = try Self.read(text)
        try await work { () throws(EncryptionError) in
            do throws(KeyManagerError) {
                try await manager.check(code)
            } catch {
                throw .keys(error)
            }
        }
    }

    // MARK: - A new recovery code

    /// Shows a new recovery code, once the owner passes Face ID, Touch ID or the passcode. Today's notices and
    /// Settings use it.
    ///
    /// - Parameter fromSettings: Whether Settings asked, so the code shows over Settings.
    /// - Returns: Whether the code shows: not if the owner didn't pass the check.
    @discardableResult
    public func makeNewCode(fromSettings: Bool = false) async -> Bool {
        guard case .ready = status, newCode == nil, !isWorking else { return false }
        isWorking = true
        let passed = await ownerCheck.confirm(reason: "Show a new recovery code")
        isWorking = false
        guard passed else { return false }
        showNewCode(fromSettings ? .replace : .finish)
        return true
    }

    /// "I've written it down": shows the check.
    public func codeWrittenDown() {
        guard newCode != nil else { return }
        isChecking = true
    }

    /// "Show the code again".
    public func showCodeAgain() {
        isChecking = false
    }

    /// Stops making a new code, unless it's the first setup's. Nothing was saved, so the old code still works.
    public func cancelNewCode() {
        guard let newCode, newCode.canCancel, !isWorking else { return }
        self.newCode = nil
        isChecking = false
    }

    /// "Finish": checks the two groups the owner typed, then locks a copy of the keys with the code and saves it
    /// in place of the old one.
    ///
    /// - Parameter typedGroups: What the owner typed for each of the code's `checkedGroups`, in order.
    public func finishNewCode(typedGroups: [String]) async throws(EncryptionError) {
        let manager = try requireManager()
        guard let pending = newCode else { return }
        let wrong = pending.checkedGroups.indices
            .filter { index in
                index >= typedGroups.count
                    || !pending.code.group(pending.checkedGroups[index], matches: typedGroups[index])
            }
            .map { pending.checkedGroups[$0] }
        guard wrong.isEmpty else { throw .groupsDontMatch(wrong) }
        try await work { () throws(EncryptionError) in
            do throws(KeyManagerError) {
                apply(try await manager.saveRecoveryCode(pending.code))
            } catch {
                throw .keys(error)
            }
        }
        if newCode == pending {
            newCode = nil
            isChecking = false
        }
    }

    // MARK: - Notices

    /// Does what a notice's button offers.
    public func act(on notice: Notice) async {
        switch notice {
        case .waitingForKey: showWaitingScreen()
        case .finishRecoveryCode, .newRecoveryCodeNeeded: await makeNewCode()
        case .keyUnreachable, .databaseFailed: await retry()
        }
    }

    // MARK: - Helpers

    private func load() async {
        do {
            manager = try await open()
            await refresh()
            if let demoSteps {
                self.demoSteps = nil
                await demoSteps(self)
            }
        } catch {
            Log.data.error("Opening Atrium's database failed: \(String(describing: error))")
            status = .failed(.database)
            // The next call to `start()` tries again.
            loading = nil
        }
    }

    private func apply(_ state: KeyState) {
        switch state.keys {
        case .unreadable(.unavailable):
            status = .unavailable
        case .unreadable(.locked):
            status = .failed(.keychainLocked)
        case .unreadable(.failed):
            status = .failed(.keychain)
        case .missing:
            status = .noKey
        case .present(let keys):
            status = .ready(keys: keys, code: state.backup)
            // The key is here, so nothing waits for it any more.
            isRecovering = false
            isWaitingScreenHidden = false
        }
        updatePolling()
    }

    private func showNewCode(_ reason: NewCode.Reason) {
        newCode = NewCode(code: makeCode(), reason: reason, checkedGroups: pickGroups())
        isChecking = false
    }

    private func rememberExpectsExistingKey(_ value: Bool) {
        expectsExistingKey = value
        memory.save(value)
    }

    /// While Atrium waits for the key, it looks for it every few seconds.
    private func updatePolling() {
        let waits = status == .noKey && expectsExistingKey
        if waits, polling == nil {
            polling = Task { [weak self, pollInterval] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: pollInterval)
                    guard let self, !Task.isCancelled else { return }
                    await self.refresh()
                }
            }
        } else if !waits {
            polling?.cancel()
            polling = nil
        }
    }

    /// Runs a step with `isWorking` set. One step runs at a time.
    private func work(_ step: () async throws(EncryptionError) -> Void) async throws(EncryptionError) {
        guard !isWorking else { throw .busy }
        isWorking = true
        defer { isWorking = false }
        try await step()
    }

    private func requireManager() throws(EncryptionError) -> KeyManager {
        guard let manager else { throw .notReady }
        return manager
    }

    private static func read(_ text: String) throws(EncryptionError) -> RecoveryCode {
        do {
            return try RecoveryCode(typed: text)
        } catch {
            throw .notACode(error)
        }
    }
}
