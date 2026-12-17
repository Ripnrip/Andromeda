# Complete event scope in the SQLite operational store

- Date: 2026-11-30
- Status: Proposed implementation; compiler and behavioral verification pending
- Scope: `SQLiteMemoryOperationalStore` only

## Context

An event scope has ten optional identifiers. The original operational table retained project, repository, session, user, team and organization identifiers, but omitted checkpoint, lease, environment and the **original scope memory identifier**. Its reader substituted the generated record memory identifier for the latter. These identities are distinct: `MemoryRecord.memoryID` identifies the stored record, while `MemoryRecord.scope.memoryID` is an optional scope constraint supplied by the canonical event. Substitution breaks structured recall, including after journal reconciliation.

The operational adapter must preserve all existing fields and all ten scope members. This is not a change to `EventScope`, canonical event payloads, the SwiftData authority, installed capability identity or a projection queue format. A scratch reopen test is not installed acceptance or evidence of a service restart.

## Decision and schema

Use SQLite's persistent `PRAGMA user_version` for this database's physical schema:

| Version/layout | Opening outcome |
| --- | --- |
| `0`, empty database | Transactionally initialize complete-scope schema; report `initialized`; no legacy backup is necessary. |
| `0`, exact original 21-column table | Back up, then transactionally migrate; report `migrated` from `unversioned`. |
| `1`, exact original 21-column table | Back up, then transactionally migrate; report `migrated` from `legacy`. Version 1 explicitly names the original layout; it does not imply that historical executables stamped it. |
| `2`, recognized complete-scope table | Validate and read current state; report `alreadyCurrent`; do not add columns, rewrite rows, create indexes or make another backup. |
| Any other version, including negative values | Fail with `unsupportedSchemaVersion`; do not downgrade, reset or guess a migration. |
| Supported stamp with an unexpected/partial layout, view, or nonempty unrelated database | Fail with `incompatibleSchema`; no automatic repair or adoption. |

Version 2 adds only these columns to the original table, in this order:

| Column | Type/default | Meaning |
| --- | --- | --- |
| `checkpoint_id` | nullable `TEXT` | Original `scope.checkpointID`. |
| `lease_id` | nullable `TEXT` | Original `scope.leaseID`. |
| `environment_id` | nullable `TEXT` | Original `scope.environmentID`. |
| `scope_memory_id` | nullable `TEXT` | Original `scope.memoryID`, **not** generated `memory_id`. |
| `scope_format_version` | `INTEGER NOT NULL DEFAULT 0`, restricted to `0` or `1` | Row completeness: `0` means historical unknown fields; `1` means the complete scope was explicitly supplied. |

All original columns, values, rows and existing indexes remain. Existing index definitions are created if absent during initialization/migration, without replacement. Layout recognition checks ordered names, declared types, nullability, primary-key shape and hidden/generated columns. Row decoding independently validates identifiers, JSON, enum values and completeness markers. Failed SQLite reads are errors, not truncated-success results or guessed missing rows.

New upserts bind the original ten scope members and explicitly write row scope version `1`, even when some or all scope members are nil. Conflict updates also replace all ten members, so changing a scope member to nil does not leave a stale value. All preexisting record fields continue to round-trip, including source attribution, raw privacy string, timestamp, tags, metadata and related context. Text binding/decoding uses byte lengths so embedded NUL is not silently treated as end of content.

## Backup-first transactional migration

The initializer operates only on its explicitly supplied file URL; it has no default-store discovery or journal access. A migration acquires `BEGIN IMMEDIATE`, validates the stamp and table, and reserves writer admission before making changes. For an existing recognized legacy table, it opens a separate read-only source connection and takes a consistent SQLite backup while that reservation prevents other cooperating SQLite writers from changing the source. The backup includes committed data represented in a write-ahead log; copying just the main file is not the backup contract.

Backups go to the database's sibling `legacy/` directory, under opaque unique `memory-schema-v<version>-<opaque-id>.sqlite3` names. Each destination is created without overwriting an existing file. Newly created backup directories/files request owner-only permissions. The SQLite backup must finish successfully, and the resulting file is synchronized, before the first `ALTER TABLE`. A successful backup is retained on success, failure or cancellation. A failed backup can leave a partial artifact; it is not reported as usable or automatically removed. Directory-entry survival across abrupt power loss, hardware failure and external filesystem interference is not an attested guarantee.

The five additive alterations, supporting index creation, validation and `user_version = 2` occur in one transaction. No memory row is rewritten by migration. Failure or observed precommit cancellation explicitly rolls back both DDL and the version stamp. A rollback failure has its own finite error and requires operator investigation; it is not represented as successful recovery. There is no postcommit cancellation check that could label a committed migration uncommitted.

Busy waiting is limited to 250 milliseconds per SQLite lock attempt. Backups have a 512 MiB source-size ceiling, at most 4,096 steps of 256 pages, and cancellation checks between steps. A busy/locked backup is not retried indefinitely. Schema metadata inspection is capped at 64 columns. There are no automatic repeated migration attempts, backup retention jobs or background workers. Repeated explicit failed openings can retain multiple artifacts and require separately owned storage/retention decisions; this implementation never prunes them.

## Irrecoverable legacy scope loss

The omitted values cannot be reconstructed from the original operational table. Migration therefore leaves the four new identifier columns SQL NULL and the completeness marker `0` on every historical row. It **does not** derive scope memory identity from `memory_id`, tags, metadata, a current request or any other guess. Even if a field happened to have been nil originally, that fact is not knowable from the old schema.

`migrationReport.legacyUnknownScopeCount` makes the opening inventory observable, and `scopeState(for:)` distinguishes an individual `legacyUnknown` row from a `complete` row with known-nil fields. The immutable report is an opening-time receipt, not a live count after subsequent upserts. Consumers must not interpret historical nil as certified absence or as authority to broaden access. Requests requiring any lost non-nil scope member conservatively do not match those historical rows. Existing stored owner/scope fields remain available; no stronger historical attribution is asserted.

Only an explicitly supplied authoritative full record can subsequently resolve unknown scope via upsert. Such reconciliation is outside this migration and must not occur inside an existing-read proof. The adapter never silently loads a journal, manufactures a canonical record, repairs a miss or resets a store.

## Observable outcomes and safe failure

`SQLiteMemoryMigrationReport` exposes finite initialized/migrated/already-current outcomes, previous/current versions, backup-created status and a historical-unknown count. It includes no path, record identity or payload. The store also exposes finite `SQLiteMemoryStoreError` categories for unsupported/incompatible schemas, lock contention, unavailable/closed databases, backup failure/budget exhaustion, statement failure, malformed records and rollback failure. Raw SQLite errors, stored UUIDs and arbitrary encoder/decoder diagnostics do not cross this boundary. Cancellation remains `CancellationError` when checked before committing.

The legacy `MemoryOperationalStore.reset()` conformance now throws `resetNotSupported`; it no longer deletes rows. Startup/recovery must use non-destructive explicitly authorized reconciliation, never reset-first reconstruction. `close()` is an explicit lifecycle hook which releases the connection without changing rows.

## Compatibility and rollback

The original data and canonical journal encodings are unchanged. The separately supplied privacy-policy extension can add the raw value `internal` through the existing `privacy_level TEXT` column; no new SQLite column, row rewrite or privacy downgrade is needed. A decoder lacking an enum raw value fails closed with a finite invalid-record error. No policy classifier or domain type is changed here.

The physical SQLite version is distinct from the runtime's existing logical operational receipt schema string. This migration does not silently relabel canonical/retry receipts. Composition owners must keep that distinction explicit when presenting diagnostics.

Old executable versions do not enforce the new schema stamp. Their readers can misinterpret scope, and their updates can leave new scope columns stale; additive SQL compatibility is **not** authorization to run downgraded readers/writers against version 2. Mixed-version concurrent writers and downgrade-in-place are unsupported. Owners must quiesce legacy writers before activating the migration. SQLite's reservation coordinates cooperating connections during migration, not application version policy or external file replacement.

There is no automatic downgrade. If rollback to an older executable is separately authorized, stop all writers, validate and retain the original database and backup, and use a verified pre-migration backup at a **separate** selected location with an explicit cutover plan. A pre-migration backup excludes later writes and still lacks the lost historical scope; it is not a mechanism to discard those later writes. This implementation never overwrites a live database, drops a database/table, wipes rows or deletes backups.

## Authored verification and remaining gates

`MemoryV1ScopeMigrationTests` uses only UUID-scoped temporary directories, fixed synthetic identities, raw SQLite legacy-layout oracles and injected fail-if-called journal/mutation seams. Authored cases cover complete scope plus all original fields after explicit close/reopen; independent existing-read recall and per-lost-field mismatches; known-nil/conflict updates; embedded-NUL text; the agreed `internal` privacy raw string; unversioned and version-1 backup migration; committed WAL backup state; idempotent reopen; explicit authoritative scope completion; unsupported/partial schemas; failure after additive DDL with transactional rollback; backup failure; pre-cancellation; finite malformed-row diagnostics; and rejected reset/closed lifecycle behavior.

These tests have **not been run** by this implementation lane. No compiler, test, installed database, live service, transport, migration deployment or installed restart/identity acceptance was executed or attested. Focused compiler/tests and independent review remain required before adoption, and the `internal` regression requires the policy enum addition to be integrated.
