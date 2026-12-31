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
///
/// On a device that's signed in to sync, the sync service holds a locked copy of the keys too (`KeyCopyService`). It brings
/// the recovery code's copy to a new device, and knows whether another device came first, so Atrium needn't ask the owner.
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
    /// What the sync service's answer means for the owner's older codes, since the new one shows. It's `nil` until then.
    private var olderCodes: OldCode?
    /// Whether the owner said they've used Atrium on another device, so this one waits for that key instead of
    /// making one. Atrium remembers it on this device.
    public private(set) var expectsExistingKey: Bool
    /// Whether the owner is typing the recovery code.
    public private(set) var isRecovering = false
    /// Whether the owner chose "Look around meanwhile". Today then shows a notice instead.
    public private(set) var isWaitingScreenHidden = false
    /// Whether a step is under way, such as saving the new code. Screens disable their actions meanwhile.
    public private(set) var isWorking = false
    /// Whether the sync service is being asked if Atrium was set up before. The question waits for its answer.
    private(set) var isAskingService = false

    @ObservationIgnored private let open: @Sendable () async throws -> KeyManager
    @ObservationIgnored private let memory: SetupMemory
    @ObservationIgnored private let ownerCheck: any OwnerCheck
    @ObservationIgnored private let makeCode: @Sendable () -> RecoveryCode
    @ObservationIgnored private let pickGroups: @Sendable () -> [Int]
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let keyCopies: KeyCopyService?
    @ObservationIgnored private let uptime: @Sendable () -> ContinuousClock.Instant
    @ObservationIgnored private var manager: KeyManager?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var watchingLogin: Task<Void, Never>?
    /// Asks the service the question. `isAskingService` says whether it's under way.
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private(set) var isSignedIn = false
    /// Whether the service was asked the question since Atrium started or the device signed in, or the owner went back to it.
    @ObservationIgnored private var isAnswered = false
    /// Whether the owner went back to the question from waiting. Then their answer counts, whatever the service says.
    @ObservationIgnored private var isOwnersToAnswer = false
    /// Before this, a sync that ends doesn't make Atrium look at the service's locked copy. `nil` means that the next one does.
    @ObservationIgnored private var nextLook: ContinuousClock.Instant?
    /// What else to do once the owner has tried again after a failure. The app sets it (`AppModel`).
    @ObservationIgnored public var afterRetry: (@MainActor () async -> Void)?
    /// What a demo does once the model has started (`demo(_:)`).
    @ObservationIgnored var demoSteps: (@MainActor (EncryptionModel) async -> Void)?

    /// - Parameters:
    ///   - open: Opens Atrium's database and returns the key manager for it. It runs once, off the main thread.
    ///   - memory: Where this device's answer to "Have you used Atrium on another device?" is kept.
    ///   - ownerCheck: Face ID, Touch ID or the passcode, before a new code shows after setup.
    ///   - makeCode: Makes new codes. Tests pass fixed ones.
    ///   - pickGroups: Picks the two groups the check asks for, from 0 to 6. Tests pass fixed ones.
    ///   - pollInterval: How often Atrium looks for the key while it waits.
    ///   - keyCopies: The sync service's locked copy, or `nil` in a build that has no service.
    ///   - uptime: A clock that only goes forward, which tests set.
    public init(
        open: @escaping @Sendable () async throws -> KeyManager,
        memory: SetupMemory,
        ownerCheck: any OwnerCheck,
        makeCode: @escaping @Sendable () -> RecoveryCode = { RecoveryCode.generate() },
        pickGroups: @escaping @Sendable () -> [Int] = { NewCode.randomGroups() },
        pollInterval: Duration = .seconds(5),
        keyCopies: KeyCopyService? = nil,
        uptime: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.open = open
        self.memory = memory
        self.ownerCheck = ownerCheck
        self.makeCode = makeCode
        self.pickGroups = pickGroups
        self.pollInterval = pollInterval
        self.keyCopies = keyCopies
        self.uptime = uptime
        self.expectsExistingKey = memory.load()
    }

    isolated deinit {
        watchingLogin?.cancel()
    }

    // MARK: - What to show

    /// The screen Atrium shows over its windows, if any.
    public var screen: Screen? {
        if let newCode, newCode.reason != .replace {
            return isChecking ? .check(newCode) : .code(newCode)
        }
        if isKeyMissing { return isRecovering ? .recover : nil }
        guard status == .noKey else { return nil }
        if isRecovering { return .recover }
        if expectsExistingKey { return isWaitingScreenHidden ? nil : .waiting }
        return isAskingService ? nil : .ask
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
            case .missingKey: return isRecovering ? nil : .keyMissing
            case .complete, .unreadable: return nil
            }
        }
    }

    /// Whether a recovery code opens a key that isn't on this device, while another key is.
    var isKeyMissing: Bool {
        if case .ready(_, .missingKey) = status { true } else { false }
    }

    /// Whether a recovery code was made, whether or not it covers every key.
    public var hasRecoveryCode: Bool {
        guard case .ready(_, let code) = status else { return false }
        if case .none = code { return false }
        return true
    }

    /// What becomes of the owner's older codes when they finish the new one.
    enum OldCode: Equatable {
        /// They stop working.
        case stops
        /// One of them may open a key that's missing here. The owner may have several papers, and Atrium can't say which.
        case mayOpenMissingKey
        /// The sync service couldn't be asked. So one may be the only way to a key that this device doesn't know of.
        case neededUntilSynced
    }

    /// What the new code's screen says about the older ones: nothing if there's none, or if Atrium is still asking.
    var oldCode: OldCode? {
        guard case .ready(_, let code) = status else { return nil }
        switch code {
        case .missingKey: return .mayOpenMissingKey
        case .complete, .incomplete: return olderCodes
        case .none, .unreadable: return olderCodes == .mayOpenMissingKey ? olderCodes : nil
        }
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
        await afterRetry?()
    }

    // MARK: - Setting up

    /// "No, this is my first": makes the key, then shows a new recovery code. If the service knows that another device came
    /// first, this one waits for that key instead.
    ///
    /// No owner check is needed here: there's no data yet. If a key arrived meanwhile, Atrium keeps it instead, and
    /// shows a code for it unless one already covers it.
    public func setUpFirstDevice() async throws(EncryptionError) {
        let manager = try requireManager()
        var isFirst = true
        try await work { () throws(EncryptionError) in
            isFirst = try await isStillFirst()
            guard isFirst else { return }
            do throws(KeyManagerError) {
                apply(try await manager.makeFirstKey())
            } catch {
                throw .keys(error)
            }
        }
        guard isFirst else { return waitForKey() }
        guard case .ready(_, let code) = status else { return }
        if case .complete = code { return }
        showNewCode(.setup)
    }

    /// What the service says just before a key is made. It may have been out of reach when the question came up, or another
    /// device may have made a key since.
    private func isStillFirst() async throws(EncryptionError) -> Bool {
        guard isSignedIn, !isOwnersToAnswer else { return true }
        do throws(KeyCopyProblem) {
            return try await look()?.isFirst ?? true
        } catch {
            throw .cantAskIfFirst(error)
        }
    }

    /// "Yes, I have": waits for the key from another device.
    public func waitForKey() {
        rememberExpectsExistingKey(true)
        isWaitingScreenHidden = false
        isRecovering = false
        updatePolling()
    }

    /// Back from waiting to the question, for an owner who hasn't used Atrium anywhere else after all. Atrium doesn't answer
    /// it again, or the owner could never get here.
    public func backToQuestion() {
        rememberExpectsExistingKey(false)
        isRecovering = false
        isAnswered = true
        isOwnersToAnswer = true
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

    /// "Unlock": gets the keys back with the code the owner typed, and stores them in iCloud Keychain. The code can open
    /// the locked copy on this device or one on the sync service.
    public func recover(typed text: String) async throws(EncryptionError) {
        let manager = try requireManager()
        let code = try Self.read(text)
        try await work { () throws(EncryptionError) in
            let wasKeyMissing = isKeyMissing
            let (there, problem) = await askForCopies()
            do throws(KeyManagerError) {
                apply(try await manager.recover(with: code, orFrom: there))
            } catch {
                throw EncryptionError(error, notAsked: problem)
            }
            if wasKeyMissing, isKeyMissing { throw .keyStillMissing }
            isRecovering = false
        }
    }

    /// The locked copies that the sync service holds, or why it couldn't be asked. A build without a service has neither.
    private func askForCopies() async -> ([SignedKeyCopy], KeyCopyProblem?) {
        do throws(KeyCopyProblem) {
            return (try await look()?.copies ?? [], nil)
        } catch {
            return ([], error)
        }
    }

    /// Settings' "Check my recovery code": whether the code the owner typed opens a locked copy. If another device made a new
    /// one, this device gets it first. Without a connection, those that are here have to do.
    ///
    /// The service can also hold one that this device can't check, because it's of a key that isn't here. If the code opens
    /// that, it brings the key.
    public func check(typed text: String) async throws(EncryptionError) {
        let manager = try requireManager()
        let code = try Self.read(text)
        try await work { () throws(EncryptionError) in
            let (there, problem) = await askForCopies()
            await refresh()
            do throws(KeyManagerError) {
                do throws(KeyManagerError) {
                    try await manager.check(code)
                } catch .noBackup, .lockedKeys {
                    apply(try await manager.recover(with: code, orFrom: there))
                }
            } catch {
                throw EncryptionError(error, notAsked: problem)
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

    /// Asks the sync service which codes the owner has, while the new one shows. One from another device may open a key that's
    /// missing here.
    private func askAboutOlderCodes() {
        olderCodes = keyCopies == nil ? .stops : nil
        guard keyCopies != nil, let manager, let asking = newCode else { return }
        Task {
            let (_, problem) = await askForCopies()
            await refresh()
            let isNeeded = try? await manager.mayNeedOlderCode()
            guard newCode == asking else { return }
            olderCodes = isNeeded == true ? .mayOpenMissingKey : problem == nil ? .stops : .neededUntilSynced
        }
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
            // Another device may have made one since this one last looked. The new code replaces those that this device knows.
            await lookAndShow()
            do throws(KeyManagerError) {
                apply(try await manager.saveRecoveryCode(pending.code))
            } catch {
                throw .keys(error)
            }
        }
        // The sync service has yet to hear of it.
        nextLook = nil
        if newCode == pending {
            newCode = nil
            isChecking = false
        }
    }

    // MARK: - The sync service's locked copy

    /// A sync has ended well, so the service is there. Atrium looks at its locked copy if it hasn't since it opened, or since
    /// this device got a key or a new code, or for an hour. If that fails, the sync was still a good one.
    public func syncEnded() async {
        if let nextLook, uptime() < nextLook { return }
        await lookAndShow()
    }

    /// Looks, and shows what came of it, such as a code that another device made.
    private func lookAndShow() async {
        guard keyCopies != nil else { return }
        _ = try? await look()
        await refresh()
    }

    /// Asks what the service holds, and settles that with this device's locked copy.
    ///
    /// - Returns: `nil` in a build that has no service.
    private func look() async throws(KeyCopyProblem) -> KeyCopyReply? {
        guard let keyCopies, let manager else { return nil }
        // If it fails, the next try is a minute away, because a sync ends every few seconds.
        let nextTry = uptime() + .seconds(60)
        nextLook = nextTry
        let reply = try await keyCopies.look(manager)
        // It's `nil` again if there's something new meanwhile.
        if nextLook == nextTry { nextLook = uptime() + .seconds(3600) }
        return reply
    }

    /// Answers "Have you used Atrium on another device?" for the owner, if this device or the service can tell that they have.
    /// Then it waits for the key.
    ///
    /// Otherwise the question shows. Atrium may have been used before there was a service, and a second key means making a new
    /// recovery code. So only the owner says that this is their first device.
    ///
    /// - Parameter isUsed: Whether there's a locked copy here, of a key that this device had.
    private func answerQuestion(isUsed: Bool = false) {
        guard status == .noKey, !expectsExistingKey, !isAnswered else { return }
        if isUsed { return waitForKey() }
        guard isSignedIn else { return }
        isAnswered = true
        isAskingService = true
        asking = Task {
            defer { isAskingService = false }
            guard let reply = try? await look(), status == .noKey, !reply.isFirst else { return }
            waitForKey()
        }
    }

    /// Follows whether the device is signed in to sync. The first answer is there when this returns.
    private func watchLogin() async {
        guard let login = keyCopies?.login, watchingLogin == nil else { return }
        await Self.read(login)
        isSignedIn = login.signedOut == nil
        watchingLogin = Task { [weak self] in
            for await isSignedIn in Observations({ login.signedOut == nil }) {
                self?.note(isSignedIn: isSignedIn)
            }
        }
    }

    /// Reads the login off the main thread. If that fails, the service can't be asked either.
    @concurrent private static func read(_ login: DeviceLogin) async {
        _ = try? login.read()
    }

    /// The owner has just signed in. It returns once the service has said whether another device came first, so the next screen
    /// follows the last one.
    public func signedIn() async {
        guard let login = keyCopies?.login else { return }
        note(isSignedIn: login.signedOut == nil)
        await asking?.value
    }

    /// The device signed in or out. Signing in answers the question that's on the screen.
    private func note(isSignedIn: Bool) {
        guard isSignedIn != self.isSignedIn else { return }
        self.isSignedIn = isSignedIn
        isAnswered = false
        isOwnersToAnswer = false
        nextLook = nil
        answerQuestion()
    }

    // MARK: - Notices

    /// Does what a notice's button offers.
    public func act(on notice: Notice) async {
        switch notice {
        case .waitingForKey: showWaitingScreen()
        case .keyMissing: showRecovery()
        case .finishRecoveryCode, .newRecoveryCodeNeeded: await makeNewCode()
        case .keyUnreachable, .databaseFailed: await retry()
        }
    }

    // MARK: - Helpers

    private func load() async {
        do {
            manager = try await open()
            await watchLogin()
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
            answerQuestion(isUsed: state.backup != .none)
        case .present(let keys):
            // With another key, this device can check, open and sign more than when it last looked.
            if case .ready(keys, _) = status {} else { nextLook = nil }
            status = .ready(keys: keys, code: state.backup)
            // Unless one is still missing, nothing waits any more. The screen for the code stays then, also when storing the
            // keys has just stopped halfway.
            if !isKeyMissing { isRecovering = false }
            isWaitingScreenHidden = false
        }
        updatePolling()
    }

    private func showNewCode(_ reason: NewCode.Reason) {
        newCode = NewCode(code: makeCode(), reason: reason, checkedGroups: pickGroups())
        isChecking = false
        askAboutOlderCodes()
    }

    private func rememberExpectsExistingKey(_ value: Bool) {
        expectsExistingKey = value
        memory.save(value)
    }

    /// While Atrium waits for a key, it looks for it every few seconds.
    private func updatePolling() {
        let waits =
            switch status {
            case .noKey: expectsExistingKey
            case .ready(_, .missingKey): true
            default: false
            }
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
