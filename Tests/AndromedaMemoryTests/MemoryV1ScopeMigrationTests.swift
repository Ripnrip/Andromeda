import AndromedaDomain
import AndromedaJournal
@testable import AndromedaMemory
import CSQLite
import Foundation
import Testing

@Suite("MemoryV1ScopeMigrationTests")
struct MemoryV1ScopeMigrationTests {
    /// The writer is explicitly closed before a new connection/runtime is created. Read-only wrappers reject
    /// every mutation and journal call, so recall cannot repair/re-store its way to success. Equality covers
    /// every MemoryRecord field and every EventScope member, not only counts/checksums/generated identity.
    /// This is a scratch process-local reopen regression, never installed-store or service-restart acceptance.
    @Test("full scope survives close and independent existing-read recall")
    func fullScopeRoundTripAndIndependentExistingRead() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let original = scopeRecord(scope: completeScope())
        let writer = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(writer.migrationReport.outcome == .initialized)
        #expect(writer.migrationReport.currentVersion == .completeScope)
        try await writer.upsert(original)
        try await writer.close()
        let beforeRead = try Data(contentsOf: fixture.url)

        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(reopened.migrationReport.outcome == .alreadyCurrent)
        #expect(!reopened.migrationReport.backupCreated)
        #expect(try await reopened.scopeState(for: original.memoryID) == .complete)
        #expect(try await reopened.record(for: original.memoryID) == original)
        #expect(try await reopened.fetchAll() == [original])
        #expect(original.scope.memoryID != original.memoryID)

        let prohibitedCalls = ScopeProhibitedCalls()
        let runtime = MemoryRuntime(
            journal: ScopeReadOnlyJournal(calls: prohibitedCalls),
            operationalStore: ScopeExistingReadStore(base: reopened, calls: prohibitedCalls),
            clock: FixedClock(date: Date(timeIntervalSince1970: 1_700_000_001)),
            uuidProvider: DeterministicUUIDProvider(values: [])
        )
        let response = try await runtime.recall(RecallRequest(
            query: "scope roundtrip", scope: original.scope, privacyCeiling: .private
        ))
        #expect(response.records.map(\.record) == [original])
        #expect(response.records.first?.record.scope == original.scope)

        // Each previously lost field must constrain recall independently. These requests change exactly
        // one field, retaining ownership and all other scope members, and must not match the stored row.
        for mismatched in [
            completeScope(memoryID: MemoryID(rawValue: scopeUUID(90))),
            completeScope(checkpointID: CheckpointID(rawValue: scopeUUID(91))),
            completeScope(leaseID: LeaseID(rawValue: scopeUUID(92))),
            completeScope(environmentID: EnvironmentID(rawValue: scopeUUID(93))),
        ] {
            let result = try await runtime.recall(RecallRequest(
                query: "scope roundtrip", scope: mismatched, privacyCeiling: .private
            ))
            #expect(result.records.isEmpty)
        }
        #expect(await prohibitedCalls.count == 0)
        try await reopened.close()
        #expect(try Data(contentsOf: fixture.url) == beforeRead)
        #expect(try fixture.backups().isEmpty)
    }

    /// Full values followed by explicitly nil values exercise the ON CONFLICT update branch as well as
    /// initial insert. A known-nil scope memory ID must remain nil, never the generated record memory ID.
    @Test("upsert preserves explicit nil scope and updates all existing fields")
    func nilScopeAndConflictUpdateRoundTrip() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        try await store.upsert(scopeRecord(scope: completeScope()))
        let replacement = scopeRecord(scope: EventScope(), replacement: true)
        try await store.upsert(replacement)
        #expect(try await store.recordCount() == 1)
        #expect(try await store.fetchAll() == [replacement])
        #expect(try await store.scopeState(for: replacement.memoryID) == .complete)
        try await store.close()
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(try await reopened.record(for: replacement.memoryID) == replacement)
        #expect(try await reopened.record(for: replacement.memoryID)?.scope.memoryID == nil)
        try await reopened.close()
    }

    /// SQLite text is length-delimited, not a C string payload. The existing content contract must retain
    /// text after an embedded NUL as well as Unicode/newlines when the complete-scope reader is reopened.
    @Test("existing text fields retain embedded NUL bytes")
    func embeddedNULContentRoundTrip() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let record = scopeRecord(scope: completeScope(), content: "scope\u{0}roundtrip café\nsecond line")
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        try await store.upsert(record)
        try await store.close()
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(try await reopened.fetchAll() == [record])
        try await reopened.close()
    }

    /// The policy contract adds internal as a raw enum value, not a SQLite column or data rewrite. The
    /// raw initializer deliberately keeps this lane source-compatible with the frozen seed; this focused
    /// regression requires the agreed policy lane enum to be integrated before it can pass.
    @Test("internal privacy round-trips through the unchanged raw string column")
    func additiveInternalPrivacyUsesExistingRawField() async throws {
        let privacy = try #require(PrivacyLevel(rawValue: "internal"))
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        let record = scopeRecord(scope: completeScope(), privacy: privacy)
        try await store.upsert(record)
        try await store.close()
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(try await reopened.record(for: record.memoryID) == record)
        #expect(reopened.migrationReport.outcome == .alreadyCurrent)
        #expect(!reopened.migrationReport.backupCreated)
        try await reopened.close()
    }

    /// The fixture independently creates the original 21-column layout and payload, once unstamped and
    /// once explicitly stamped v1. A raw reader inspects the retained backup without invoking product
    /// initialization (which would migrate the backup). The original 21 values and version survive there;
    /// migration preserves all existing row values and marks the four unrecoverable fields unknown/nil.
    @Test("legacy layouts migrate with intact backups and conservative missing scope", arguments: [Int32(0), 1])
    func legacyMigrationPreservesRowsAndBackup(version: Int32) async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy(version: version)
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(store.migrationReport.outcome == .migrated)
        #expect(store.migrationReport.previousVersion.rawValue == version)
        #expect(store.migrationReport.currentVersion == .completeScope)
        #expect(store.migrationReport.backupCreated)
        #expect(store.migrationReport.legacyUnknownScopeCount == 1)
        let expectedLegacy = scopeRecord(scope: legacyKnownScope())
        #expect(try await store.fetchAll() == [expectedLegacy])
        #expect(try await store.scopeState(for: expectedLegacy.memoryID) == .legacyUnknown)
        #expect(try await store.record(for: expectedLegacy.memoryID)?.scope.memoryID == nil)
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).legacyValues() == before.values)
        try await store.close()
        let backups = try fixture.backups()
        #expect(backups.count == 1)
        let backup = try #require(backups.first)
        #expect(try ScopeRawDatabase(url: backup, readOnly: true).snapshot() == before)

        // Opening an already migrated database is idempotent: no second backup and no file mutation.
        let migratedBytes = try Data(contentsOf: fixture.url)
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(reopened.migrationReport.outcome == .alreadyCurrent)
        #expect(!reopened.migrationReport.backupCreated)
        #expect(reopened.migrationReport.legacyUnknownScopeCount == 1)
        #expect(try await reopened.fetchAll() == [expectedLegacy])
        try await reopened.close()
        #expect(try Data(contentsOf: fixture.url) == migratedBytes)
        #expect(try fixture.backups() == backups)
    }

    /// Keeps a scratch WAL writer open with auto-checkpointing disabled. The retained backup must include
    /// committed WAL-only updates, rather than copying just the main database file and losing them.
    @Test("legacy backup includes committed WAL state")
    func legacyBackupIncludesCommittedWAL() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        let walWriter = try ScopeRawDatabase(url: fixture.url)
        try walWriter.execute("PRAGMA journal_mode = WAL;")
        try walWriter.execute("PRAGMA wal_autocheckpoint = 0;")
        try walWriter.execute("UPDATE memories SET content = 'committed WAL fixture';")
        #expect(FileManager.default.fileExists(atPath: fixture.url.path + "-wal"))
        let committed = try walWriter.snapshot()
        let migrated = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        let backups = try fixture.backups()
        #expect(backups.count == 1)
        #expect(try ScopeRawDatabase(url: #require(backups.first), readOnly: true).snapshot() == committed)
        #expect(try await migrated.fetchAll() == [scopeRecord(
            scope: legacyKnownScope(), content: "committed WAL fixture"
        )])
        try await migrated.close()
        // A final access keeps the WAL owner alive throughout backup and all migration assertions.
        #expect(try walWriter.legacyValues() == committed.values)
    }

    /// Migration itself never invents scope. Only an explicit later upsert carrying an authoritative full
    /// record can replace unknown fields. Identity/count remain unchanged and the legacy backup is retained.
    @Test("explicit full record can resolve legacy unknown scope without erasing backup")
    func explicitUpsertResolvesLegacyUnknownScope() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        let authoritative = scopeRecord(scope: completeScope())
        try await store.upsert(authoritative)
        #expect(try await store.recordCount() == 1)
        #expect(try await store.record(for: authoritative.memoryID) == authoritative)
        #expect(try await store.scopeState(for: authoritative.memoryID) == .complete)
        try await store.close()
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(reopened.migrationReport.legacyUnknownScopeCount == 0)
        #expect(try await reopened.fetchAll() == [authoritative])
        #expect(try fixture.backups().count == 1)
        try await reopened.close()
    }

    /// Forward and negative version stamps are finite failures, not instructions to reset, downgrade,
    /// assume legacy shape or replay. Raw schema/version/value snapshots must remain unchanged.
    @Test("unsupported versions fail closed without backup or mutation", arguments: [Int32(-1), 3, Int32.max])
    func unsupportedVersionsAreFinite(version: Int32) throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy(version: version)
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        #expect(throws: SQLiteMemoryStoreError.unsupportedSchemaVersion) {
            _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        }
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
        #expect(try fixture.backups().isEmpty)
    }

    /// A partial layout and a v2 stamp on a legacy layout are not recoverable by guessing which ALTER
    /// statements previously committed. Neither case may be silently adopted or have any columns added.
    @Test("unrecognized layouts fail closed", arguments: [false, true])
    func incompatibleLayoutsAreFinite(partial: Bool) throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy(version: partial ? 0 : 2)
        if partial {
            try ScopeRawDatabase(url: fixture.url).execute("ALTER TABLE memories ADD COLUMN checkpoint_id TEXT;")
        }
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        #expect(throws: SQLiteMemoryStoreError.incompatibleSchema) {
            _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        }
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
        #expect(try fixture.backups().isEmpty)
    }

    /// A deliberately colliding table name makes index creation fail AFTER all five ALTER statements.
    /// Inspecting the original layout/version/values proves transactional rollback, rather than a fixture
    /// which fails before mutation. The independently readable pre-migration backup must remain retained.
    @Test("mid-migration failure rolls back columns and version while preserving backup")
    func migrationFailureRollsBackAtomically() throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        try ScopeRawDatabase(url: fixture.url).execute("CREATE TABLE memories_project_idx (fixture INTEGER);")
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        #expect(throws: SQLiteMemoryStoreError.statementFailed) {
            _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        }
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
        let backups = try fixture.backups()
        #expect(backups.count == 1)
        #expect(try ScopeRawDatabase(url: #require(backups.first), readOnly: true).snapshot() == before)
    }

    /// A file occupying the required legacy directory makes backup creation fail deterministically.
    /// The original must remain completely unmigrated; a backup failure is not permission to continue.
    @Test("backup failure prevents migration")
    func failedBackupLeavesLegacyIntact() throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        try Data("fixture-blocker".utf8).write(to: fixture.directory.appending(path: "legacy"))
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        #expect(throws: SQLiteMemoryStoreError.backupFailed) {
            _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        }
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
    }

    /// The copy is created, then the step budget aborts it before SQLITE_DONE. The partial file must be
    /// removed, and nothing may remain under the finished backup name. The original pages stay in place.
    @Test("aborted legacy backup does not keep the finished name")
    func abortedBackupIsNotPublished() throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        SQLiteLegacyBackupTesting.$maximumCopySteps.withValue(0) {
            #expect(throws: SQLiteMemoryStoreError.backupBudgetExceeded) {
                _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
            }
        }
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
        #expect(try fixture.backups().isEmpty)
        let legacy = fixture.directory.appending(path: "legacy", directoryHint: .isDirectory)
        let names = try FileManager.default.contentsOfDirectory(atPath: legacy.path)
        #expect(!names.contains { $0.hasSuffix(".sqlite3") || $0.contains(".partial") })
        #expect(names.isEmpty)
    }

    /// Cancellation is set inside the child before product initialization, not raced via sleep. A second
    /// pre-cancelled operation exercises mutation admission on an already open store. Neither may write;
    /// read-after-close remains the original durable record, not an actor-cache assertion alone.
    @Test("pre-cancellation preserves schema and durable records")
    func cancellationDoesNotMutate() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        try fixture.seedLegacy()
        let before = try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot()
        let opening = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
                return false
            } catch is CancellationError { return true }
        }
        #expect(try await opening.value)
        #expect(try ScopeRawDatabase(url: fixture.url, readOnly: true).snapshot() == before)
        #expect(try fixture.backups().isEmpty)
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        let mutation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await store.upsert(scopeRecord(scope: completeScope(), replacement: true))
                return false
            } catch is CancellationError { return true }
        }
        #expect(try await mutation.value)
        #expect(try await store.fetchAll() == [scopeRecord(scope: legacyKnownScope())])
        try await store.close()
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        #expect(try await reopened.fetchAll() == [scopeRecord(scope: legacyKnownScope())])
        try await reopened.close()
    }

    /// Unknown privacy strings and malformed identifiers fail closed with no raw SQLite/stored diagnostic.
    /// The synthetic marker is deliberately stored by the raw scratch fixture, never read from an installed DB.
    @Test("malformed persisted values produce finite payload-free errors", arguments: ["scope_memory_id", "privacy_level"])
    func malformedRowsHaveFiniteErrors(column: String) async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        try await store.upsert(scopeRecord(scope: completeScope()))
        try await store.close()
        // Column is from this closed test argument list, not external input; the marker is a bound value.
        let raw = try ScopeRawDatabase(url: fixture.url)
        try raw.updateMarker(column: column)
        let reopened = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        do {
            _ = try await reopened.fetchAll()
            Issue.record("Expected finite invalidRecord failure")
        } catch {
            #expect(error as? SQLiteMemoryStoreError == .invalidRecord)
            #expect(!String(describing: error).contains("SYNTHETIC_SCOPE_DIAGNOSTIC"))
        }
        try await reopened.close()
    }

    /// The legacy protocol method is intentionally non-destructive. This guards against accidental use by
    /// future startup/recovery code and checks that explicit close also has a finite read failure category.
    @Test("reset is rejected and close has a finite lifecycle outcome")
    func resetAndClosedStoreAreFinite() async throws {
        let fixture = try ScopeDatabaseFixture()
        defer { fixture.removeScratchDirectory() }
        let store = try SQLiteMemoryOperationalStore(databaseURL: fixture.url)
        let record = scopeRecord(scope: completeScope())
        try await store.upsert(record)
        await #expect(throws: SQLiteMemoryStoreError.resetNotSupported) { try await store.reset() }
        #expect(try await store.fetchAll() == [record])
        try await store.close()
        await #expect(throws: SQLiteMemoryStoreError.databaseClosed) { _ = try await store.fetchAll() }
    }
}

/// Counts prohibited repair paths without global state, sleeps or unstructured background work.
private actor ScopeProhibitedCalls {
    private(set) var count = 0
    /// Records an unexpected mutation/journal operation for the read-only recall assertion.
    func record() { count += 1 }
}

private enum ScopeFixtureError: Error { case prohibitedOperation, sqliteFailure }

private struct ScopeExistingReadStore: MemoryOperationalStore {
    let base: SQLiteMemoryOperationalStore
    let calls: ScopeProhibitedCalls
    /// Blocks a write even if a future recall implementation attempts hidden repair.
    func upsert(_ record: MemoryRecord) async throws {
        await calls.record()
        throw ScopeFixtureError.prohibitedOperation
    }
    /// Delegates only a pure read of the already reopened database.
    func fetchAll() async throws -> [MemoryRecord] { try await base.fetchAll() }
    /// Delegates a durable identity lookup without journal replay.
    func record(for memoryID: MemoryID) async throws -> MemoryRecord? { try await base.record(for: memoryID) }
    /// Refuses destructive repair through the old protocol requirement.
    func reset() async throws {
        await calls.record()
        throw ScopeFixtureError.prohibitedOperation
    }
    /// Reads only a count, never repairs missing rows.
    func recordCount() async throws -> Int { try await base.recordCount() }
}

private struct ScopeReadOnlyJournal: EventJournal {
    let calls: ScopeProhibitedCalls
    /// Any canonical append during existing-read is a fixture failure.
    func append(
        _ envelope: EventEnvelope<CanonicalEventPayload>, idempotencyKey: IdempotencyKey
    ) async throws -> JournalAppendReceipt {
        await calls.record()
        throw ScopeFixtureError.prohibitedOperation
    }
    /// Replay is also prohibited: the reopened operational read must stand independently.
    func replay(after sequenceNumber: Int64?) async throws -> [PersistedEvent] {
        await calls.record()
        throw ScopeFixtureError.prohibitedOperation
    }
}

private struct ScopeDatabaseFixture {
    let directory: URL
    var url: URL { directory.appending(path: "fixture.sqlite3") }

    /// Creates only an explicitly UUID-scoped temporary directory; there is no default-store fallback.
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "scope-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Removes only this test-owned temporary tree, never a product-selected or installed database.
    func removeScratchDirectory() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Lists opaque retained backup files in the fixture's local legacy directory, deterministically sorted.
    func backups() throws -> [URL] {
        let legacy = directory.appending(path: "legacy", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: legacy.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sqlite3" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Constructs the old schema from an independent literal and typed encodings, without invoking migration.
    func seedLegacy(version: Int32 = 0) throws {
        let raw = try ScopeRawDatabase(url: url)
        try raw.execute(scopeLegacyDDL)
        try raw.insertLegacy(scopeRecord(scope: legacyKnownScope()))
        try raw.execute("PRAGMA user_version = \(version);")
    }
}

private struct ScopeLegacySnapshot: Equatable {
    let version: Int32
    let columns: [String]
    let values: [String?]
}

/// Synchronous test-owned SQLite connection. It never crosses an isolation boundary and never selects a default URL.
private final class ScopeRawDatabase {
    let database: OpaquePointer

    /// Opens exactly the fixture/backup URL, optionally enforcing SQLite's read-only open flag.
    init(url: URL, readOnly: Bool = false) throws {
        var opened: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &opened, flags, nil) == SQLITE_OK, let opened else {
            if let opened { sqlite3_close_v2(opened) }
            throw ScopeFixtureError.sqliteFailure
        }
        database = opened
    }

    /// Finalizes connection ownership after each raw fixture inspection.
    deinit { sqlite3_close_v2(database) }

    /// Executes only fixed fixture DDL or a test-owned finite version stamp.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw ScopeFixtureError.sqliteFailure }
    }

    /// Prepares fixed fixture SQL and rejects failure instead of returning a nullable invalid statement.
    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            throw ScopeFixtureError.sqliteFailure
        }
        return statement
    }

    /// Captures independent schema/version plus every original column, preserving NULL versus text.
    func snapshot() throws -> ScopeLegacySnapshot {
        let version = try prepare("PRAGMA user_version;")
        defer { sqlite3_finalize(version) }
        guard sqlite3_step(version) == SQLITE_ROW else { throw ScopeFixtureError.sqliteFailure }
        let columns = try prepare("PRAGMA table_info(memories);")
        defer { sqlite3_finalize(columns) }
        var names: [String] = []
        var result = sqlite3_step(columns)
        while result == SQLITE_ROW {
            names.append(String(cString: sqlite3_column_text(columns, 1)))
            result = sqlite3_step(columns)
        }
        guard result == SQLITE_DONE else { throw ScopeFixtureError.sqliteFailure }
        return ScopeLegacySnapshot(
            version: sqlite3_column_int(version, 0), columns: names, values: try legacyValues()
        )
    }

    /// Reads original values in an oracle-owned order, independent of the product's selected-column list.
    func legacyValues() throws -> [String?] {
        let statement = try prepare("SELECT \(scopeLegacyColumns) FROM memories ORDER BY memory_id;")
        defer { sqlite3_finalize(statement) }
        var values: [String?] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            for index in 0..<21 {
                values.append(sqlite3_column_text(statement, Int32(index)).map { String(cString: $0) })
            }
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw ScopeFixtureError.sqliteFailure }
        return values
    }

    /// Inserts all preexisting fields with typed JSON encodings, not product upsert or hand-escaped JSON.
    func insertLegacy(_ record: MemoryRecord) throws {
        let statement = try prepare("""
            INSERT INTO memories (\(scopeLegacyColumns))
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """)
        defer { sqlite3_finalize(statement) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let values: [String?] = [
            record.memoryID.description, record.eventID.description, record.correlationID.uuidString.lowercased(),
            record.scope.projectID?.description, record.scope.repositoryID?.description,
            record.scope.sessionID?.description, record.scope.userID?.description, record.scope.teamID?.description,
            record.scope.organizationID?.description, record.source.subsystem, record.source.actor, record.source.label,
            record.kind.rawValue, record.privacyLevel.rawValue, record.summary, record.content,
            String(decoding: try encoder.encode(record.tags), as: UTF8.self),
            String(decoding: try encoder.encode(record.metadata), as: UTF8.self),
            String(decoding: try encoder.encode(record.relatedContext), as: UTF8.self), record.checksum,
        ]
        for (offset, value) in values.enumerated() {
            let result = value.map { sqlite3_bind_text(statement, Int32(offset + 1), $0, -1, scopeFixtureTransient) }
                ?? sqlite3_bind_null(statement, Int32(offset + 1))
            guard result == SQLITE_OK else { throw ScopeFixtureError.sqliteFailure }
        }
        guard sqlite3_bind_double(statement, 21, record.createdAt.timeIntervalSince1970) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else { throw ScopeFixtureError.sqliteFailure }
    }

    /// Injects a synthetic malformed value into a closed allowlist of scratch columns.
    func updateMarker(column: String) throws {
        guard ["scope_memory_id", "privacy_level"].contains(column) else { throw ScopeFixtureError.prohibitedOperation }
        let statement = try prepare("UPDATE memories SET \(column) = ?;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, "SYNTHETIC_SCOPE_DIAGNOSTIC", -1, scopeFixtureTransient) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else { throw ScopeFixtureError.sqliteFailure }
    }
}

/// Produces stable synthetic UUID bytes without randomness in test identities.
private func scopeUUID(_ value: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, value))
}

/// Builds the full ten-field scope, with independent overrides for the four formerly lost fields.
private func completeScope(
    memoryID: MemoryID = MemoryID(rawValue: scopeUUID(2)),
    checkpointID: CheckpointID = CheckpointID(rawValue: scopeUUID(5)),
    leaseID: LeaseID = LeaseID(rawValue: scopeUUID(6)),
    environmentID: EnvironmentID = EnvironmentID(rawValue: scopeUUID(7))
) -> EventScope {
    EventScope(
        projectID: ProjectID(rawValue: scopeUUID(1)), memoryID: memoryID,
        repositoryID: RepositoryID(rawValue: scopeUUID(3)), sessionID: SessionID(rawValue: scopeUUID(4)),
        checkpointID: checkpointID, leaseID: leaseID, environmentID: environmentID,
        userID: UserID(rawValue: scopeUUID(8)), teamID: TeamID(rawValue: scopeUUID(9)),
        organizationID: OrganizationID(rawValue: scopeUUID(10))
    )
}

/// Models only historical fields the original schema actually knew; it deliberately does not guess the rest.
private func legacyKnownScope() -> EventScope {
    EventScope(
        projectID: ProjectID(rawValue: scopeUUID(1)), repositoryID: RepositoryID(rawValue: scopeUUID(3)),
        sessionID: SessionID(rawValue: scopeUUID(4)), userID: UserID(rawValue: scopeUUID(8)),
        teamID: TeamID(rawValue: scopeUUID(9)), organizationID: OrganizationID(rawValue: scopeUUID(10))
    )
}

/// Supplies nontrivial values for every existing field and a generated identity distinct from scope.memoryID.
private func scopeRecord(
    scope: EventScope, replacement: Bool = false, privacy: PrivacyLevel? = nil, content: String? = nil
) -> MemoryRecord {
    MemoryRecord(
        memoryID: MemoryID(rawValue: scopeUUID(40)),
        eventID: EventID(rawValue: scopeUUID(replacement ? 42 : 41)),
        correlationID: scopeUUID(replacement ? 44 : 43), scope: scope,
        source: MemorySource(
            subsystem: replacement ? "fixture.changed" : "fixture", actor: replacement ? "other" : "scope",
            label: replacement ? "updated" : "roundtrip"
        ),
        kind: replacement ? .discovery : .checkpoint, privacyLevel: privacy ?? (replacement ? .public : .private),
        summary: replacement ? "Updated summary" : "Scope roundtrip summary",
        content: content ?? (replacement ? "Updated durable payload" : "Scope roundtrip content: café\nsecond line"),
        tags: replacement ? ["changed"] : ["scope", "roundtrip"],
        metadata: replacement ? ["changed": "true"] : ["fixture": "scope", "encoding": "unicode"],
        relatedContext: replacement ? ["symbols": ["Updated"]] : ["files": ["Fixture.swift"], "tasks": ["synthetic"]],
        checksum: replacement ? "fixture-checksum-updated" : "fixture-checksum-original",
        createdAt: Date(timeIntervalSince1970: replacement ? 1_700_000_100.25 : 1_700_000_000.5)
    )
}

// Independent original-layout oracle: do not import these strings from production migration code.
private let scopeLegacyColumns = """
    memory_id, event_id, correlation_id, project_id, repository_id, session_id, user_id, team_id,
    organization_id, source_subsystem, source_actor, source_label, kind, privacy_level, summary,
    content, tags_json, metadata_json, related_json, checksum, created_at
    """
private let scopeLegacyDDL = """
    CREATE TABLE memories (
        memory_id TEXT PRIMARY KEY, event_id TEXT NOT NULL, correlation_id TEXT NOT NULL,
        project_id TEXT, repository_id TEXT, session_id TEXT, user_id TEXT, team_id TEXT, organization_id TEXT,
        source_subsystem TEXT NOT NULL, source_actor TEXT NOT NULL, source_label TEXT NOT NULL,
        kind TEXT NOT NULL, privacy_level TEXT NOT NULL, summary TEXT NOT NULL, content TEXT NOT NULL,
        tags_json TEXT NOT NULL, metadata_json TEXT NOT NULL, related_json TEXT NOT NULL,
        checksum TEXT NOT NULL, created_at REAL NOT NULL
    );
    """
private let scopeFixtureTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
