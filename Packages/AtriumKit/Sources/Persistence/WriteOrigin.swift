import GRDB

/// Where a write to a synced table comes from, as Atrium's triggers see it (ADR 0017, ADR 0024).
///
/// A write is one of three things:
/// - **The owner's own edit.** The triggers seal it into the sealed table, so it syncs.
/// - **Atrium saving a change from another device.** The triggers open it into the plaintext table. That isn't
///   an edit, so nothing is sent back.
/// - **Atrium opening rows that waited** (`SealedMirror.openWaitingRows(in:)`). Not an edit either.
///
/// Two SQL functions tell the triggers which, and every connection has them:
/// - `atrium_is_syncing()` is 1 while Atrium saves changes from other devices.
/// - `atrium_is_reopening()` is 1 while Atrium opens rows that waited.
///
/// When a row is erased, SQLite itself clears the references to it. That's neither an edit nor a row that opened,
/// and the triggers tell it from the data (`MirroredTable.clearsReference`).
enum WriteOrigin {
    /// Whether Atrium is saving changes from other devices. The sync engine will set it (ADR 0024). Until
    /// it's built, only tests do.
    @TaskLocal static var isSyncing = false
    /// Whether Atrium is opening rows that waited. Only `SealedMirror.openWaitingRows(in:)` sets it.
    @TaskLocal static var isReopening = false

    static func install(in db: Database) {
        db.add(
            function: DatabaseFunction("atrium_is_syncing", argumentCount: 0, pure: false) { _ in
                isSyncing
            }
        )
        db.add(
            function: DatabaseFunction("atrium_is_reopening", argumentCount: 0, pure: false) { _ in
                isReopening
            }
        )
    }
}
