import DesignSystem
import Foundation
import Persistence
import Sealing
import Testing

@testable import Encryption

/// The made-up states that screenshots and snapshot tests show.
@MainActor
@Suite("Demo states")
struct DemoTests {
    @Test("The demo's code is a real one, whose groups 3 and 6 the check asks for")
    func sampleCode() {
        #expect(EncryptionDemo.sampleCode.formatted == "7KQ4-M2XD-9PHF-W3RT-6YBN-C8JV-4TYP")
        #expect(EncryptionDemo.sampleGroups == [2, 5])
    }

    @Test("A launch argument picks a demo, and one Atrium doesn't know shows the ready state")
    func launchValue() {
        #expect(EncryptionDemo(launchValue: nil) == nil)
        #expect(EncryptionDemo(launchValue: "code") == .code)
        #expect(EncryptionDemo(launchValue: "WAITING") == .waiting)
        #expect(EncryptionDemo(launchValue: "nonsense") == .ready)
        #expect(EncryptionDemo(launchValue: "") == .ready)
    }

    @Test("Each demo reaches its state", arguments: EncryptionDemo.allCases)
    func reachesItsState(demo: EncryptionDemo) async throws {
        let model = EncryptionModel.demo(demo, ownerCheck: StubOwnerCheck())
        await model.start()
        let sampleCode = NewCode(code: EncryptionDemo.sampleCode, reason: .setup, checkedGroups: [2, 5])
        switch demo {
        case .ready:
            let key = try #require(KeyID(rawValue: "9170e41f"))
            #expect(model.status == .ready(keys: [key], code: .complete(madeAt: EncryptionDemo.sampleDate)))
            #expect(model.screen == nil)
            #expect(model.notice == nil)
            try await model.check(typed: EncryptionDemo.sampleCode.formatted)
        case .setup:
            #expect(model.screen == .ask)
        case .code:
            #expect(model.screen == .code(sampleCode))
        case .check:
            #expect(model.screen == .check(sampleCode))
        case .waiting:
            #expect(model.screen == .waiting)
        case .recover:
            #expect(model.screen == .recover)
        case .banner:
            #expect(model.screen == nil)
            #expect(model.notice == .waitingForKey)
        case .finish:
            #expect(model.screen == nil)
            #expect(model.notice == .finishRecoveryCode)
        case .unavailable:
            #expect(model.status == .unavailable)
            #expect(model.screen == nil)
        }
    }
}

@MainActor
@Suite("What Atrium remembers, and the check's groups")
struct SetupMemoryTests {
    @Test("The answer to “Have you used Atrium on another device?” is kept in the defaults")
    func stored() async throws {
        let name = "SetupMemoryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let memory = SetupMemory.stored(in: defaults)
        #expect(memory.load() == false)
        memory.save(true)
        #expect(memory.load())
        #expect(SetupMemory.stored(in: defaults).load())
    }

    @Test("The check asks for two different groups, in order, and any group can come up")
    func randomGroups() {
        var seen = Set<Int>()
        for _ in 0..<500 {
            let groups = NewCode.randomGroups()
            #expect(groups.count == 2)
            #expect(groups == groups.sorted())
            #expect(Set(groups).count == 2)
            #expect(groups.allSatisfy { (0..<RecoveryCode.groupCount).contains($0) })
            seen.formUnion(groups)
        }
        #expect(seen == Set(0..<RecoveryCode.groupCount))
    }
}

@Suite("What the owner reads when a step fails")
struct ErrorMessageTests {
    @Test(
        "Each error says what to do",
        arguments: [
            (EncryptionError.notACode(.typo), "This code has a typo. Check each group against your paper."),
            (.notACode(.invalidCharacter), "Codes never have a U. Check whether it's a V."),
            (.notACode(.wrongLength(0)), "Type the 28 characters from your paper."),
            (.notACode(.wrongLength(27)), "That's 27 letters and digits. A code has 28."),
            (.groupsDontMatch([5]), "Group 6 doesn't match. Check against your paper, or show the code again."),
            (
                .groupsDontMatch([2, 5]),
                "Groups 3 and 6 don't match. Check against your paper, or show the code again."
            ),
            (
                .keys(.lockedKeys(.wrongCode)),
                "This code doesn't open your key. If you've made a new code since, use that one."
            ),
            (
                .keys(.lockedKeys(.unsupportedVersion("hqr2"))),
                "A newer version of Atrium locked your key. Update Atrium on this device, then try again."
            ),
            (.keys(.keyStore(.locked)), "The keychain is locked. Unlock this device, then try again."),
        ]
    )
    func message(error: EncryptionError, expected: String) {
        #expect(error.message == expected)
    }

    /// Errors never hold what the owner typed, so no message can show it.
    @Test("Every error has a whole sentence to show")
    func allMessages() {
        let errors: [EncryptionError] = [
            .notACode(.typo), .notACode(.invalidCharacter), .notACode(.wrongLength(3)), .groupsDontMatch([0]),
            .keys(.noBackup), .keys(.lockedKeys(.malformed)), .keys(.lockedKeys(.invalidKeyCount(0))),
            .keys(.keyStore(.unavailable)), .keys(.keyStore(.failed(-25300))), .keys(.database), .keys(.noKeys),
            .keys(.tooManyKeys(17)), .keyStillMissing, .notReady, .busy,
        ]
        for error in errors {
            #expect(!error.message.isEmpty)
            #expect(error.message.hasSuffix("."))
        }
    }
}

@MainActor
@Suite("What Settings says about encryption")
struct SettingsTextTests {
    @Test(
        "The status beside “Encryption” says how it stands in words, not only in color",
        arguments: [
            (EncryptionModel.Status.loading, false, "Checking", AtriumStatusKind.info),
            (.unavailable, false, "Not available in this build", .info),
            (.failed(.database), false, "Can't open the database", .danger),
            (.failed(.keychain), false, "Can't reach the key", .warning),
            (.failed(.keychainLocked), false, "Can't reach the key", .warning),
            (.noKey, false, "Not set up", .info),
            (.noKey, true, "Waiting for your key", .warning),
            (.ready(keys: [], code: .none), false, "On", .success),
        ]
    )
    func status(status: EncryptionModel.Status, expectsExistingKey: Bool, text: String, kind: AtriumStatusKind) {
        let (shown, shownKind) = EncryptionSettingsView.status(status, expectsExistingKey: expectsExistingKey)
        #expect(shown == text)
        #expect(shownKind == kind)
    }

    @Test("How the recovery code stands, with its date in the view's locale and time zone")
    func describe() {
        let date = EncryptionDemo.sampleDate  // 2027-03-03 12:00 UTC
        let english = Date.FormatStyle(
            date: .abbreviated,
            time: .omitted,
            locale: Locale(identifier: "en_US"),
            calendar: Calendar(identifier: .gregorian),
            timeZone: .gmt
        )
        #expect(EncryptionSettingsView.describe(.none, dates: english) == "Not made yet")
        #expect(EncryptionSettingsView.describe(.complete(madeAt: date), dates: english) == "Made Mar 3, 2027")
        #expect(EncryptionSettingsView.describe(.incomplete(madeAt: date), dates: english) == "Doesn't cover every key")
        #expect(
            EncryptionSettingsView.describe(.unreadable(madeAt: date), dates: english) == "Can't be read on this device"
        )

        // Noon in UTC is already the next day in Kiribati.
        var kiribati = english
        kiribati.timeZone = TimeZone(identifier: "Pacific/Kiritimati") ?? .gmt
        #expect(EncryptionSettingsView.describe(.complete(madeAt: date), dates: kiribati) == "Made Mar 4, 2027")
    }

    @Test("Only a code whose locked copy this device can read can be checked")
    func canCheck() {
        let date = EncryptionDemo.sampleDate
        #expect(EncryptionSettingsView.canCheck(.complete(madeAt: date)))
        #expect(EncryptionSettingsView.canCheck(.incomplete(madeAt: date)))
        #expect(!EncryptionSettingsView.canCheck(.none))
        #expect(!EncryptionSettingsView.canCheck(.unreadable(madeAt: date)))
    }
}
