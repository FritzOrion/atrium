import GRDB
import Persistence

/// The synced tables of the tests, as two versions of the app have them:
/// - `lists`, with a title
/// - `tasks`, each in a list or none, with a title and a done flag. The newer app adds a detail.
/// - `steps`, each part of a task or none, with a title
/// - `notes`, which only the newer app has. Each refers to a list or none, but isn't in it.
enum TestSchema {
    static let older = SealedMirror([
        SyncedTable("lists", sealing: ["title"]),
        SyncedTable("tasks", sealing: ["title", "isDone"], belongsTo: ["listID": "lists"]),
        SyncedTable("steps", sealing: ["title"], belongsTo: ["taskID": "tasks"]),
    ])
    static let newer = SealedMirror([
        SyncedTable("lists", sealing: ["title"]),
        SyncedTable("tasks", sealing: ["title", "isDone", "detail"], belongsTo: ["listID": "lists"]),
        SyncedTable("steps", sealing: ["title"], belongsTo: ["taskID": "tasks"]),
        SyncedTable("notes", sealing: ["title", "body", "color"], refersTo: ["listID": "lists"]),
    ])

    static func migrator(for mirror: SealedMirror) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Test: create lists, tasks and steps") { db in
            try createTable("lists", #""title" TEXT NOT NULL DEFAULT ''"#, in: db)
            try createTable(
                "tasks",
                """
                "listID" TEXT REFERENCES "lists"("id") ON DELETE SET NULL, "title" TEXT NOT NULL DEFAULT '',
                "isDone" INTEGER NOT NULL DEFAULT 0
                """, in: db)
            try createTable(
                "steps",
                #""taskID" TEXT REFERENCES "tasks"("id") ON DELETE SET NULL, "title" TEXT NOT NULL DEFAULT ''"#, in: db)
            try db.execute(
                sql: """
                    CREATE TABLE "sealedLists" ("id" TEXT PRIMARY KEY NOT NULL, "title" TEXT, "deletedAt" TEXT) STRICT;
                    CREATE TABLE "sealedTasks" (
                        "id" TEXT PRIMARY KEY NOT NULL, "listID" TEXT, "title" TEXT, "isDone" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "sealedSteps" (
                        "id" TEXT PRIMARY KEY NOT NULL, "taskID" TEXT, "title" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    CREATE INDEX "tasks_listID" ON "tasks"("listID");
                    CREATE INDEX "steps_taskID" ON "steps"("taskID");
                    """)
        }
        guard mirror.tables.count == newer.tables.count else { return migrator }
        migrator.registerMigration("Test: create notes, and add a detail to tasks") { db in
            try createTable(
                "notes",
                """
                "listID" TEXT REFERENCES "lists"("id") ON DELETE SET NULL, "title" TEXT NOT NULL DEFAULT '', "body" TEXT,
                "color" TEXT DEFAULT 'blue'
                """, in: db)
            try db.execute(
                sql: """
                    CREATE TABLE "sealedNotes" (
                        "id" TEXT PRIMARY KEY NOT NULL, "listID" TEXT, "title" TEXT, "body" TEXT, "color" TEXT,
                        "deletedAt" TEXT
                    ) STRICT;
                    CREATE INDEX "notes_listID" ON "notes"("listID");
                    ALTER TABLE "tasks" ADD COLUMN "detail" TEXT;
                    ALTER TABLE "sealedTasks" ADD COLUMN "detail" TEXT;
                    """)
        }
        return migrator
    }

    /// Creates a table of plaintext, with the columns every synced table has.
    private static func createTable(_ name: String, _ columns: String, in db: Database) throws {
        try db.execute(
            sql: """
                CREATE TABLE "\(name)" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()), \(columns), "deletedAt" TEXT
                ) STRICT
                """)
    }
}
