import GRDB
import SQLiteData

/// Where a write to a synced table comes from, as Atrium's triggers see it (ADR 0017).
///
/// A write is one of three things:
/// - **The owner's own edit.** The triggers seal it into the sealed table, so it syncs.
/// - **SQLiteData applying a change from iCloud.** The triggers open it into the plaintext table. That isn't
///   an edit, so nothing is sent back.
/// - **Atrium opening rows that waited** (`SealedMirror.openWaitingRows(in:)`). Not an edit either.
///
/// Two SQL functions tell the triggers which, and every connection has them, so the triggers work whether or
/// not a sync engine is running:
/// - `atrium_is_syncing()` is 1 while SQLiteData writes a change from iCloud.
/// - `atrium_is_reopening()` is 1 while Atrium opens rows that waited.
enum WriteOrigin {
    /// Whether Atrium is opening rows that waited. Only `SealedMirror.openWaitingRows(in:)` sets it.
    @TaskLocal static var isReopening = false

    static func install(in db: Database) {
        db.add(
            function: DatabaseFunction("atrium_is_syncing", argumentCount: 0, pure: false) { _ in
                // SQLiteData marks its own writes, the changes it brings from iCloud, with a task-local value.
                SyncEngine.isSynchronizing
            }
        )
        db.add(
            function: DatabaseFunction("atrium_is_reopening", argumentCount: 0, pure: false) { _ in
                isReopening
            }
        )
    }
}
