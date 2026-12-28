// OSLog exists only on Apple platforms. Core's other files are portable and also build on Linux, in the
// Docker test lane (ADR 0014); nothing there logs yet.
#if canImport(OSLog)
import OSLog

/// Atrium's loggers. Logs stay on the device: there are no analytics or telemetry SDKs (CLAUDE.md rule 6).
///
/// Never log personal content: no email bodies or subjects, journal text, tokens or health values.
public enum Log {
    public static let subsystem = "atrium"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let navigation = Logger(subsystem: subsystem, category: "navigation")
    /// Atrium's database and its keys. Never the values in it.
    public static let data = Logger(subsystem: subsystem, category: "data")
    /// Sync between the owner's devices. Counts and codes only: never an ID, a value, an address, or an error's text that
    /// can quote one.
    public static let sync = Logger(subsystem: subsystem, category: "sync")
    /// The tabs that show websites, such as ChatGPT. Never their pages' addresses, which can name a
    /// conversation, or anything on the pages.
    public static let web = Logger(subsystem: subsystem, category: "web")
}
#endif
