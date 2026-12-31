/// A place Atrium's data can go, shown in Settings → Privacy & data.
struct DataPlace: Identifiable, Sendable {
    enum Status: Sendable, Equatable {
        case inUse
        /// The roadmap phase that starts using it, such as "Phase 3".
        case arrives(String)
    }

    /// The same ID as the place's row in `docs/privacy/data-map.md`.
    let id: String
    let name: String
    let systemImage: String
    let holds: String
    let whoCanRead: String
    let keptFor: String
    let status: Status
}

/// Every place Atrium's data can go.
///
/// This mirrors `docs/privacy/data-map.md`, row for row by ID, and a test checks that they match. A change
/// that adds an integration updates both in the same commit (ADR 0013, CLAUDE.md rule 10).
enum PrivacyCatalog {
    struct Section: Identifiable, Sendable {
        let id: String
        let title: String
        let footer: String?
        let places: [DataPlace]
    }

    static let sections = [
        Section(id: "data", title: "Where your data can go", footer: nil, places: dataPlaces),
        Section(
            id: "building",
            title: "Building Atrium",
            footer: "None of these hold data from the app. Claude Code can read your private planning notes "
                + "while Atrium is being built.",
            places: buildPlaces
        ),
    ]

    static var places: [DataPlace] { sections.flatMap(\.places) }

    private static let dataPlaces: [DataPlace] = [
        DataPlace(
            id: "devices",
            name: "Your Mac, iPhone and iPad",
            systemImage: "laptopcomputer.and.iphone",
            holds: "Everything. Readable data exists only here, and stays out of iPhone and iPad backups.",
            whoCanRead: "You, behind your passcode, Face ID or Touch ID",
            keptFor: "Until you delete it",
            status: .inUse
        ),
        DataPlace(
            id: "sync",
            name: "Sync service (your Cloudflare account)",
            systemImage: "arrow.triangle.2.circlepath",
            holds:
                "Your personal content, and a copy of Atrium's key locked with your recovery code, all encrypted on your device first. For signing in, the public half of your passkey, and each device's kind and when it was last seen.",
            whoCanRead:
                "Nobody can read the content. Cloudflare sees only metadata: random IDs, item and field names, edit times and which device made them, rough sizes, links between items, and when and from where your devices connect.",
            keptFor:
                "Until you erase it, then up to 30 days in Cloudflare's undo history, or 60 for text kept from a conflict. A marker with the item's random ID, type and edit times stays, and so does the entry of a removed device.",
            status: .arrives("Phase 0")
        ),
        DataPlace(
            id: "sync-backup",
            name: "Sync backups (your Backblaze account)",
            systemImage: "archivebox",
            holds: "The same encrypted content, on each day a device finishes syncing",
            whoCanRead:
                "Nobody without your key or recovery code. Backblaze sees dates, sizes and where the upload came from.",
            keptFor: "60 days. A copy can't be deleted in its first 30 without closing the Backblaze account.",
            status: .arrives("Phase 0")
        ),
        DataPlace(
            id: "keychain",
            name: "iCloud Keychain",
            systemImage: "key",
            holds: "Atrium's encryption keys, and the passkey that signs in your devices to sync",
            whoCanRead: "Only your devices (end-to-end encrypted)",
            keptFor: "Until you delete it",
            status: .inUse
        ),
        DataPlace(
            id: "on-device-ai",
            name: "Apple's on-device AI and Private Cloud Compute",
            systemImage: "apple.intelligence",
            holds: "Small tasks such as titles, tags and the daily brief",
            whoCanRead: "Nobody. Requests aren't kept.",
            keptFor: "Not kept",
            status: .arrives("Phase 1")
        ),
        DataPlace(
            id: "chat-tabs",
            name: "ChatGPT and Claude tabs",
            systemImage: "bubble.left.and.bubble.right",
            holds:
                "What you type, say or upload there. Each tab's sign-in, and the dates you signed in, stay on this device. Atrium never reads or scripts these pages.",
            whoCanRead: "OpenAI or Anthropic, under your own account settings",
            keptFor: "Per your account settings. Sign-ins stay until you forget them in the Assistant.",
            status: .inUse
        ),
        DataPlace(
            id: "weather",
            name: "Apple Weather",
            systemImage: "cloud.sun",
            holds: "Your location, rounded to about 1 km",
            whoCanRead: "Apple, not linked to you",
            keptFor: "Not stated by Apple",
            status: .arrives("Phase 1")
        ),
        DataPlace(
            id: "anthropic",
            name: "Anthropic API (your Console account)",
            systemImage: "sparkles",
            holds: "Prompts and replies for AI features. Journal text only if you opt in each time.",
            whoCanRead: "Anthropic, for abuse checks only. Never used for training.",
            keptFor: "About 30 days",
            status: .arrives("Phase 2")
        ),
        DataPlace(
            id: "openai",
            name: "OpenAI API (only if you add a key)",
            systemImage: "sparkles",
            holds: "The same as above, for GPT features. Atrium asks OpenAI not to store replies.",
            whoCanRead: "OpenAI, for abuse checks only. Never used for training.",
            keptFor: "Up to 30 days",
            status: .arrives("Phase 2")
        ),
        DataPlace(
            id: "server",
            name: "Atrium server (your Fly.io account)",
            systemImage: "server.rack",
            holds: "Account tokens and email details (encrypted), triage results, bookings and news",
            whoCanRead: "The server itself. Fly.io staff only for maintenance or security.",
            keptFor: "Email details 30 days; bookings 12 months",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "backups",
            name: "Server backups (your Cloudflare R2 account)",
            systemImage: "externaldrive.badge.icloud",
            holds: "Encrypted copies of the server database",
            whoCanRead: "Nobody without your keys",
            keptFor: "A rolling window",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "kms",
            name: "Google Cloud KMS (your project)",
            systemImage: "lock.shield",
            holds: "The keys that protect the server's vault",
            whoCanRead: "Nobody. The keys can't be exported.",
            keptFor: "Until you destroy them",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "accounts",
            name: "Your mail and calendar accounts",
            systemImage: "envelope",
            holds: "Nothing new. Atrium reads, and writes only what you approve.",
            whoCanRead: "Your providers, as today",
            keptFor: "As today",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "push",
            name: "Apple Push Notifications",
            systemImage: "bell.badge",
            holds: "Alerts, encrypted end to end",
            whoCanRead: "Nobody can read the content",
            keptFor: "Only while delivering",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "booking-email",
            name: "Booking emails",
            systemImage: "paperplane",
            holds: "Confirmations to your guests, sent from your own mailbox where possible",
            whoCanRead: "Your mail provider (and Resend, if used)",
            keptFor: "Resend: 30 days",
            status: .arrives("Phase 5")
        ),
    ]

    private static let buildPlaces: [DataPlace] = [
        DataPlace(
            id: "github",
            name: "GitHub (a public repository)",
            systemImage: "chevron.left.forwardslash.chevron.right",
            holds: "Atrium's source code only. Checks block personal details from it.",
            whoCanRead: "Everyone",
            keptFor: "Until deleted",
            status: .inUse
        ),
        DataPlace(
            id: "testflight",
            name: "TestFlight and Xcode Cloud",
            systemImage: "hammer",
            holds: "App builds made from the public code",
            whoCanRead: "Apple",
            keptFor: "90 days per build",
            status: .arrives("Phase 0")
        ),
        DataPlace(
            id: "uptime",
            name: "Uptime monitoring",
            systemImage: "waveform.path.ecg",
            holds: "Pings to the server, with no personal data",
            whoCanRead: "The monitoring service",
            keptFor: "Per the service",
            status: .arrives("Phase 3")
        ),
        DataPlace(
            id: "claude-code",
            name: "Claude Code (while Atrium is being built)",
            systemImage: "terminal",
            holds: "Files the coding agent reads, including your private planning notes",
            whoCanRead: "Anthropic, under your Claude plan's privacy settings",
            keptFor: "Per those settings",
            status: .inUse
        ),
    ]
}
