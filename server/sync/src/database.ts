/** A value and what goes with it, from `fields` or `kept`. */
export type StoredField = { table: string; id: string; column: string; time: string; value: string | null; signature: string }

/** The columns `fields` and `kept` share, to copy a row from one to the other. */
export const COPIED = (row: string) => `${row}.tableName, ${row}.id, ${row}.columnName, ${row}.time, ${row}.value, ${row}.signature`
/** The same columns, under the names devices know them by. */
export const STORED_FIELD = (row: string) =>
  `${row}.tableName AS "table", ${row}.id, ${row}.columnName AS "column", ${row}.time, ${row}.value, ${row}.signature`

export const SAME_ITEM = (a: string, b: string) => `${a}.tableName = ${b}.tableName AND ${a}.id = ${b}.id`
/** Whether an item has any field besides its erase. */
export const IS_LIVE = (item: string) => `EXISTS (SELECT 1 FROM fields live WHERE ${SAME_ITEM('live', item)} AND live.columnName <> '')`

/** A page ends once it holds this many bytes. */
export const PAGE_BYTES = 2_000_000
/** About how many bytes a row adds to a page: its value, and 200 for the rest of it. */
export const SIZE = (row: string) => `(coalesce(length(${row}.value), 0) + 200)`

export type Statement = [sql: string, ...values: (string | number | null)[]]

/** D1, counting the rows it reads and writes for the log. */
export class Database {
  read = 0
  written = 0
  readonly #d1: D1Database

  constructor(d1: D1Database) {
    this.#d1 = d1
  }

  /** Runs the statements in one transaction and returns the rows each found. */
  async run(...statements: Statement[]): Promise<unknown[][]> {
    const results = await this.#d1.batch(statements.map(([sql, ...values]) => this.#d1.prepare(sql).bind(...values)))
    for (const { meta } of results) {
      this.read += meta.rows_read
      this.written += meta.rows_written
    }
    return results.map(({ results }) => results)
  }
}
