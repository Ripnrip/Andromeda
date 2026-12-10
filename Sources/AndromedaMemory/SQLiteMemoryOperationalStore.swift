import AndromedaDomain
import CSQLite
import Foundation

/// Caps how many `sqlite3_backup_step` calls one legacy copy may make.
/// Nil uses the production budget. Tests set zero to abort after the partial file exists.
enum SQLiteLegacyBackupTesting: Sendable {
    @TaskLocal static var maximumCopySteps: Int?
}

/// Finite, payload-free failures. SQLite messages, paths and stored values never cross this boundary.
public enum SQLiteMemoryStoreError: String, Error, Sendable, Equatable {
    case invalidLocation
    case storageUnavailable
    case databaseUnavailable
    case databaseClosed
    case databaseBusy
    case unsupportedSchemaVersion
    case incompatibleSchema
    case statementFailed
    case invalidRecord
    case backupFailed
    case backupBudgetExceeded
    case rollbackFailed
    case resetNotSupported
}

/// Versions belong to this operational database, not to the canonical journal or a projection receipt.
public enum SQLiteMemorySchemaVersion: Int32, Sendable, Equatable {
    case unversioned = 0
    case legacy = 1
    case completeScope = 2
}

/// Historical absence is different from a complete scope whose optional fields are explicitly nil.
public enum SQLiteMemoryScopeState: Int32, Sendable, Equatable {
    case legacyUnknown = 0
    case complete = 1
}

/// An immutable opening receipt: only finite categories, schema versions and a count, never record IDs or paths.
public struct SQLiteMemoryMigrationReport: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        case initialized
        case migrated
        case alreadyCurrent
    }

    public let outcome: Outcome
    public let previousVersion: SQLiteMemorySchemaVersion
    public let currentVersion: SQLiteMemorySchemaVersion
    public let backupCreated: Bool
    public let legacyUnknownScopeCount: Int
}

public actor SQLiteMemoryOperationalStore: MemoryOperationalStore {
    public nonisolated let migrationReport: SQLiteMemoryMigrationReport
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    // The pointer is used only by synchronous initialization, isolated methods and destruction.
    // No statement or pointer escapes, and no isolated method suspends while holding a statement.
    nonisolated(unsafe) private var database: OpaquePointer?

    private static let selectedColumns = """
        memory_id, event_id, correlation_id, project_id, repository_id, session_id, user_id, team_id,
        organization_id, source_subsystem, source_actor, source_label, kind, privacy_level, summary,
        content, tags_json, metadata_json, related_json, checksum, created_at,
        checkpoint_id, lease_id, environment_id, scope_memory_id, scope_format_version
        """

    /// Opens only the caller-supplied database. Recognized legacy layouts are backed up before additive migration.
    /// Unknown versions or layouts fail closed, without rewriting, replaying, purging or resetting any rows.
    public init(databaseURL: URL) throws {
        try Task.checkCancellation()
        guard databaseURL.isFileURL else { throw SQLiteMemoryStoreError.invalidLocation }
        do {
            try FileManager.default.createDirectory(
                at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
        } catch {
            throw SQLiteMemoryStoreError.storageUnavailable
        }
        let opened = try Self.openDatabase(at: databaseURL)
        do {
            migrationReport = try Self.migrate(in: opened, at: databaseURL)
            database = opened
        } catch {
            sqlite3_close_v2(opened)
            throw error
        }
    }

    /// Releases the owned connection; all statements have already been finalized by their operation.
    deinit {
        if let database { sqlite3_close_v2(database) }
    }

    /// Explicit lifecycle hook for owners and deterministic reopen tests. Closing never changes persisted rows.
    public func close() throws {
        guard let database else { return }
        guard sqlite3_close(database) == SQLITE_OK else { throw SQLiteMemoryStoreError.databaseBusy }
        self.database = nil
    }

    /// Stores the supplied full scope exactly; original scope identity is never substituted with record identity.
    /// Cancellation is checked before mutation, not after SQLite has committed a successful statement.
    public func upsert(_ record: MemoryRecord) async throws {
        try Task.checkCancellation()
        let statement = try prepare(
            """
            INSERT INTO memories (\(Self.selectedColumns))
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(memory_id) DO UPDATE SET
                event_id = excluded.event_id, correlation_id = excluded.correlation_id,
                project_id = excluded.project_id, repository_id = excluded.repository_id,
                session_id = excluded.session_id, user_id = excluded.user_id, team_id = excluded.team_id,
                organization_id = excluded.organization_id, source_subsystem = excluded.source_subsystem,
                source_actor = excluded.source_actor, source_label = excluded.source_label,
                kind = excluded.kind, privacy_level = excluded.privacy_level, summary = excluded.summary,
                content = excluded.content, tags_json = excluded.tags_json, metadata_json = excluded.metadata_json,
                related_json = excluded.related_json, checksum = excluded.checksum, created_at = excluded.created_at,
                checkpoint_id = excluded.checkpoint_id, lease_id = excluded.lease_id,
                environment_id = excluded.environment_id, scope_memory_id = excluded.scope_memory_id,
                scope_format_version = excluded.scope_format_version;
            """
        )
        defer { sqlite3_finalize(statement) }
        let values: [String?] = [
            record.memoryID.description, record.eventID.description, record.correlationID.uuidString.lowercased(),
            record.scope.projectID?.description, record.scope.repositoryID?.description,
            record.scope.sessionID?.description, record.scope.userID?.description, record.scope.teamID?.description,
            record.scope.organizationID?.description, record.source.subsystem, record.source.actor, record.source.label,
            record.kind.rawValue, record.privacyLevel.rawValue, record.summary, record.content,
            try encodeString(record.tags), try encodeString(record.metadata), try encodeString(record.relatedContext),
            record.checksum,
        ]
        for (index, value) in values.enumerated() {
            try Self.bind(value, at: Int32(index + 1), in: statement)
        }
        guard record.createdAt.timeIntervalSince1970.isFinite else { throw SQLiteMemoryStoreError.invalidRecord }
        try Self.check(sqlite3_bind_double(statement, 21, record.createdAt.timeIntervalSince1970))
        try Self.bind(record.scope.checkpointID?.description, at: 22, in: statement)
        try Self.bind(record.scope.leaseID?.description, at: 23, in: statement)
        try Self.bind(record.scope.environmentID?.description, at: 24, in: statement)
        try Self.bind(record.scope.memoryID?.description, at: 25, in: statement)
        try Self.check(sqlite3_bind_int(statement, 26, SQLiteMemoryScopeState.complete.rawValue))
        try Task.checkCancellation()
        try Self.requireDone(statement)
    }

    /// Reads a count only, without hydration, journal access or materialization.
    public func recordCount() async throws -> Int {
        try Task.checkCancellation()
        return try Self.scalarInt("SELECT COUNT(*) FROM memories;", in: requireDatabase())
    }

    /// Hydrates existing records only; a failed SQLite step is not silently treated as end of results.
    public func fetchAll() async throws -> [MemoryRecord] {
        try Task.checkCancellation()
        let statement = try prepare("SELECT \(Self.selectedColumns) FROM memories ORDER BY created_at DESC;")
        defer { sqlite3_finalize(statement) }
        var records: [MemoryRecord] = []
        while try Self.hasRow(statement) {
            try Task.checkCancellation()
            records.append(try decodeRecord(from: statement))
        }
        return records
    }

    /// Looks up a durable record by its generated identity, without modifying the original scope identity.
    public func record(for memoryID: MemoryID) async throws -> MemoryRecord? {
        try Task.checkCancellation()
        let statement = try prepare("SELECT \(Self.selectedColumns) FROM memories WHERE memory_id = ? LIMIT 1;")
        defer { sqlite3_finalize(statement) }
        try Self.bind(memoryID.description, at: 1, in: statement)
        guard try Self.hasRow(statement) else { return nil }
        return try decodeRecord(from: statement)
    }

    /// Makes irrecoverable legacy scope absence observable separately from a known-nil complete scope.
    public func scopeState(for memoryID: MemoryID) async throws -> SQLiteMemoryScopeState? {
        try Task.checkCancellation()
        let statement = try prepare("SELECT scope_format_version FROM memories WHERE memory_id = ? LIMIT 1;")
        defer { sqlite3_finalize(statement) }
        try Self.bind(memoryID.description, at: 1, in: statement)
        guard try Self.hasRow(statement) else { return nil }
        guard let state = SQLiteMemoryScopeState(rawValue: sqlite3_column_int(statement, 0)) else {
            throw SQLiteMemoryStoreError.invalidRecord
        }
        return state
    }

    /// Satisfies the legacy protocol without exposing a destructive reset. Reconciliation uses explicit upserts.
    public func reset() async throws {
        try Task.checkCancellation()
        throw SQLiteMemoryStoreError.resetNotSupported
    }

    /// Decodes all ten scope members and every preexisting field; malformed data produces only a finite error.
    private func decodeRecord(from statement: OpaquePointer?) throws -> MemoryRecord {
        let memoryID = try typedID(MemoryID.self, from: Self.columnText(0, in: statement))
        let eventID = try typedID(EventID.self, from: Self.columnText(1, in: statement))
        guard let correlationID = UUID(uuidString: try Self.columnText(2, in: statement)),
              let state = SQLiteMemoryScopeState(rawValue: sqlite3_column_int(statement, 25))
        else { throw SQLiteMemoryStoreError.invalidRecord }
        if state == .legacyUnknown {
            // A legacy row must not smuggle newly populated scope values past the completeness marker.
            guard (21...24).allSatisfy({ sqlite3_column_type(statement, Int32($0)) == SQLITE_NULL }) else {
                throw SQLiteMemoryStoreError.invalidRecord
            }
        }
        let scope = EventScope(
            projectID: try optionalTypedID(ProjectID.self, from: Self.columnOptionalText(3, in: statement)),
            memoryID: try optionalTypedID(MemoryID.self, from: Self.columnOptionalText(24, in: statement)),
            repositoryID: try optionalTypedID(RepositoryID.self, from: Self.columnOptionalText(4, in: statement)),
            sessionID: try optionalTypedID(SessionID.self, from: Self.columnOptionalText(5, in: statement)),
            checkpointID: try optionalTypedID(CheckpointID.self, from: Self.columnOptionalText(21, in: statement)),
            leaseID: try optionalTypedID(LeaseID.self, from: Self.columnOptionalText(22, in: statement)),
            environmentID: try optionalTypedID(EnvironmentID.self, from: Self.columnOptionalText(23, in: statement)),
            userID: try optionalTypedID(UserID.self, from: Self.columnOptionalText(6, in: statement)),
            teamID: try optionalTypedID(TeamID.self, from: Self.columnOptionalText(7, in: statement)),
            organizationID: try optionalTypedID(OrganizationID.self, from: Self.columnOptionalText(8, in: statement))
        )
        guard let kind = MemoryKind(rawValue: try Self.columnText(12, in: statement)),
              let privacyLevel = PrivacyLevel(rawValue: try Self.columnText(13, in: statement)),
              [SQLITE_FLOAT, SQLITE_INTEGER].contains(sqlite3_column_type(statement, 20))
        else { throw SQLiteMemoryStoreError.invalidRecord }
        let timestamp = sqlite3_column_double(statement, 20)
        guard timestamp.isFinite else { throw SQLiteMemoryStoreError.invalidRecord }
        return MemoryRecord(
            memoryID: memoryID, eventID: eventID, correlationID: correlationID, scope: scope,
            source: MemorySource(
                subsystem: try Self.columnText(9, in: statement), actor: try Self.columnText(10, in: statement),
                label: try Self.columnText(11, in: statement)
            ),
            kind: kind, privacyLevel: privacyLevel,
            summary: try Self.columnText(14, in: statement), content: try Self.columnText(15, in: statement),
            tags: try decode([String].self, from: Self.columnText(16, in: statement)),
            metadata: try decode([String: String].self, from: Self.columnText(17, in: statement)),
            relatedContext: try decode([String: [String]].self, from: Self.columnText(18, in: statement)),
            checksum: try Self.columnText(19, in: statement), createdAt: Date(timeIntervalSince1970: timestamp)
        )
    }

    /// Returns an open connection or a closed finite lifecycle outcome.
    private func requireDatabase() throws -> OpaquePointer {
        guard let database else { throw SQLiteMemoryStoreError.databaseClosed }
        return database
    }

    /// Prepares actor-owned SQL; statements are always finalized in the same synchronous operation.
    private func prepare(_ sql: String) throws -> OpaquePointer {
        try Self.prepare(sql, in: requireDatabase())
    }

    /// Binds optional text without interpolating any record values into SQL.
    private static func bind(_ value: String?, at index: Int32, in statement: OpaquePointer?) throws {
        if let value {
            guard let length = Int32(exactly: value.utf8.count) else { throw SQLiteMemoryStoreError.invalidRecord }
            try check(sqlite3_bind_text(statement, index, value, length, sqliteTransient))
        } else {
            try check(sqlite3_bind_null(statement, index))
        }
    }

    /// Requires non-null text rather than dereferencing a nullable C pointer or coercing malformed rows.
    private static func columnText(_ index: Int32, in statement: OpaquePointer?) throws -> String {
        guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
              let value = sqlite3_column_text(statement, index)
        else { throw SQLiteMemoryStoreError.invalidRecord }
        let bytes = UnsafeBufferPointer(start: value, count: Int(sqlite3_column_bytes(statement, index)))
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw SQLiteMemoryStoreError.invalidRecord }
        return text
    }

    /// Preserves SQL NULL independently from empty text.
    private static func columnOptionalText(_ index: Int32, in statement: OpaquePointer?) throws -> String? {
        if sqlite3_column_type(statement, index) == SQLITE_NULL { return nil }
        return try columnText(index, in: statement)
    }

    /// Uses the existing Codable payload contract; arbitrary encoder diagnostics remain private.
    private func encodeString<T: Encodable>(_ value: T) throws -> String {
        do { return String(decoding: try encoder.encode(value), as: UTF8.self) }
        catch { throw SQLiteMemoryStoreError.invalidRecord }
    }

    /// Decodes typed JSON without forwarding stored payloads in DecodingError descriptions.
    private func decode<T: Decodable>(_ type: T.Type, from string: String) throws -> T {
        do { return try decoder.decode(type, from: Data(string.utf8)) }
        catch { throw SQLiteMemoryStoreError.invalidRecord }
    }

    /// Rejects malformed UUIDs without embedding their bytes or type names in diagnostics.
    private func typedID<T: TypedIdentifier>(_ type: T.Type, from string: String) throws -> T {
        guard let uuid = UUID(uuidString: string), let identifier = T(rawValue: uuid) else {
            throw SQLiteMemoryStoreError.invalidRecord
        }
        return identifier
    }

    /// Treats only SQL NULL as absent; malformed present identifiers are errors.
    private func optionalTypedID<T: TypedIdentifier>(_ type: T.Type, from string: String?) throws -> T? {
        guard let string else { return nil }
        return try typedID(type, from: string)
    }

    /// Opens a bounded-wait connection without URI interpretation, ambient database selection or destructive flags.
    private static func openDatabase(at url: URL, readOnly: Bool = false) throws -> OpaquePointer {
        var opened: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &opened, flags, nil) == SQLITE_OK, let opened else {
            if let opened { sqlite3_close_v2(opened) }
            throw SQLiteMemoryStoreError.databaseUnavailable
        }
        guard sqlite3_busy_timeout(opened, 250) == SQLITE_OK else {
            sqlite3_close_v2(opened)
            throw SQLiteMemoryStoreError.databaseUnavailable
        }
        return opened
    }

    /// Validates and migrates under one writer reservation. No row payload or historical scope is rewritten.
    /// A successful backup is retained even when migration fails; rollback is explicit and never suppressed.
    private static func migrate(in database: OpaquePointer, at url: URL) throws -> SQLiteMemoryMigrationReport {
        try execute("BEGIN IMMEDIATE;", in: database)
        do {
            try Task.checkCancellation()
            let rawVersion = try scalarInt("PRAGMA user_version;", in: database)
            guard let version = SQLiteMemorySchemaVersion(rawValue: Int32(exactly: rawVersion) ?? -1) else {
                throw SQLiteMemoryStoreError.unsupportedSchemaVersion
            }
            let columns = try tableColumns(in: database)
            let isNew = columns.isEmpty
            if isNew {
                guard version == .unversioned,
                      try scalarInt("SELECT COUNT(*) FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%';", in: database) == 0
                else { throw SQLiteMemoryStoreError.incompatibleSchema }
            } else {
                try validate(columns: columns, version: version)
            }
            var backupCreated = false
            if !isNew && version != .completeScope {
                try createLegacyBackup(from: database, url: url, version: version)
                backupCreated = true
            }
            if version != .completeScope {
                if isNew { try execute(legacyTableSQL, in: database) }
                for sql in scopeAdditions {
                    try Task.checkCancellation()
                    try execute(sql, in: database)
                }
                for sql in indexStatements { try execute(sql, in: database) }
                try execute("PRAGMA user_version = 2;", in: database)
                try validate(columns: tableColumns(in: database), version: .completeScope)
            }
            let unknownCount = try scalarInt(
                "SELECT COUNT(*) FROM memories WHERE scope_format_version = 0;", in: database
            )
            try Task.checkCancellation()
            try execute("COMMIT;", in: database)
            // No cancellation check after commit: a committed migration must not be reported as uncommitted.
            return SQLiteMemoryMigrationReport(
                outcome: isNew ? .initialized : (version == .completeScope ? .alreadyCurrent : .migrated),
                previousVersion: version, currentVersion: .completeScope,
                backupCreated: backupCreated, legacyUnknownScopeCount: unknownCount
            )
        } catch {
            do { try execute("ROLLBACK;", in: database) }
            catch { throw SQLiteMemoryStoreError.rollbackFailed }
            throw error
        }
    }

    /// Records column shape, including nullability and primary key, so an unknown lookalike is not silently adopted.
    private struct Column: Equatable, Sendable {
        let name: String
        let type: String
        let notNull: Bool
        let primaryKey: Int32
        let hidden: Int32
    }

    /// Inspects only the known table and caps schema metadata; an unexpected view/layout fails closed.
    private static func tableColumns(in database: OpaquePointer) throws -> [Column] {
        let statement = try prepare("PRAGMA table_xinfo(memories);", in: database)
        defer { sqlite3_finalize(statement) }
        var columns: [Column] = []
        while try hasRow(statement) {
            guard columns.count < 64 else { throw SQLiteMemoryStoreError.incompatibleSchema }
            columns.append(Column(
                name: try columnText(1, in: statement), type: try columnText(2, in: statement).uppercased(),
                notNull: sqlite3_column_int(statement, 3) != 0, primaryKey: sqlite3_column_int(statement, 5),
                hidden: sqlite3_column_int(statement, 6)
            ))
        }
        if !columns.isEmpty {
            let kind = try prepare("SELECT type FROM sqlite_schema WHERE name = 'memories';", in: database)
            defer { sqlite3_finalize(kind) }
            guard try hasRow(kind), try columnText(0, in: kind) == "table" else {
                throw SQLiteMemoryStoreError.incompatibleSchema
            }
        }
        return columns
    }

    /// Recognizes exactly the supported legacy and complete-scope layouts; partial/forward layouts require review.
    private static func validate(columns: [Column], version: SQLiteMemorySchemaVersion) throws {
        let nullable: Set<String> = [
            "project_id", "repository_id", "session_id", "user_id", "team_id", "organization_id",
            "checkpoint_id", "lease_id", "environment_id", "scope_memory_id",
        ]
        let names = selectedColumns.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let expectedNames = version == .completeScope ? names : Array(names.prefix(21))
        let expected = expectedNames.map { name in
            Column(
                name: name, type: name == "created_at" ? "REAL" : (name == "scope_format_version" ? "INTEGER" : "TEXT"),
                notNull: name != "memory_id" && !nullable.contains(name), primaryKey: name == "memory_id" ? 1 : 0,
                hidden: 0
            )
        }
        guard columns == expected else { throw SQLiteMemoryStoreError.incompatibleSchema }
    }

    /// Copies the committed database, including WAL frames, through a sibling connection.
    /// The reserved writer cannot be the backup source: SQLite refuses `sqlite3_backup_step` while that
    /// connection holds `BEGIN IMMEDIATE`, and a raw main-file copy would omit committed WAL frames.
    /// The sibling only reads. The reservation blocks new writers. The copy stays under a partial name
    /// until the backup finishes, the copy leaves WAL mode, and that file is fsynced. Only then is it
    /// renamed to the finished backup name. An aborted copy is removed, so a restore cannot drop
    /// committed pages by opening a partial file. A finished backup is never overwritten or deleted.
    private static func createLegacyBackup(from reservedWriter: OpaquePointer, url: URL, version: SQLiteMemorySchemaVersion) throws {
        guard sqlite3_get_autocommit(reservedWriter) == 0 else { throw SQLiteMemoryStoreError.backupFailed }
        // Read-write open is required to attach an existing WAL index. This connection never executes a write.
        let source: OpaquePointer
        do { source = try openDatabase(at: url) }
        catch { throw SQLiteMemoryStoreError.backupFailed }
        defer { sqlite3_close_v2(source) }
        let pageCount = try scalarInt("PRAGMA page_count;", in: source)
        let pageSize = try scalarInt("PRAGMA page_size;", in: source)
        let (bytes, overflow) = pageCount.multipliedReportingOverflow(by: pageSize)
        guard !overflow, bytes >= 0, bytes <= 512 * 1_024 * 1_024 else {
            throw SQLiteMemoryStoreError.backupBudgetExceeded
        }
        let directory = url.deletingLastPathComponent().appending(path: "legacy", directoryHint: .isDirectory)
        let identity = UUID().uuidString
        let partialURL = directory.appending(path: "memory-schema-v\(version.rawValue)-\(identity).sqlite3.partial")
        let finishedURL = directory.appending(path: "memory-schema-v\(version.rawValue)-\(identity).sqlite3")
        var published = false
        defer {
            if !published {
                let path = partialURL.path
                try? FileManager.default.removeItem(atPath: path)
                try? FileManager.default.removeItem(atPath: path + "-wal")
                try? FileManager.default.removeItem(atPath: path + "-shm")
            }
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try Data().write(to: partialURL, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: partialURL.path)
        } catch { throw SQLiteMemoryStoreError.backupFailed }
        let destination: OpaquePointer
        do { destination = try openDatabase(at: partialURL) }
        catch { throw SQLiteMemoryStoreError.backupFailed }
        var openDestination: OpaquePointer? = destination
        defer {
            if let openDestination { sqlite3_close_v2(openDestination) }
        }
        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw SQLiteMemoryStoreError.backupFailed
        }
        var finished = false
        defer { if !finished { sqlite3_backup_finish(backup) } }
        // No retries on BUSY/LOCKED. Size and step budgets prevent an unbounded backup loop.
        let maximumSteps = SQLiteLegacyBackupTesting.maximumCopySteps ?? 4_096
        for _ in 0..<maximumSteps {
            try Task.checkCancellation()
            let result = sqlite3_backup_step(backup, 256)
            if result == SQLITE_DONE {
                let finishResult = sqlite3_backup_finish(backup)
                finished = true
                guard finishResult == SQLITE_OK else { throw SQLiteMemoryStoreError.backupFailed }
                // The copied header inherits WAL mode. A retained backup must reopen without the source WAL.
                do { try execute("PRAGMA journal_mode = DELETE;", in: destination) }
                catch { throw SQLiteMemoryStoreError.backupFailed }
                do {
                    let file = try FileHandle(forWritingTo: partialURL)
                    defer { try? file.close() }
                    try file.synchronize()
                } catch { throw SQLiteMemoryStoreError.backupFailed }
                sqlite3_close_v2(destination)
                openDestination = nil
                do { try FileManager.default.moveItem(at: partialURL, to: finishedURL) }
                catch { throw SQLiteMemoryStoreError.backupFailed }
                published = true
                return
            }
            guard result == SQLITE_OK else { throw SQLiteMemoryStoreError.backupFailed }
        }
        throw SQLiteMemoryStoreError.backupBudgetExceeded
    }

    /// Prepares fixed SQL and never returns an incompletely prepared statement.
    private static func prepare(_ sql: String, in database: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            try check(result)
            throw SQLiteMemoryStoreError.statementFailed
        }
        return statement
    }

    /// Executes fixed schema/transaction SQL without exposing SQLite's diagnostic buffer.
    private static func execute(_ sql: String, in database: OpaquePointer) throws {
        try check(sqlite3_exec(database, sql, nil, nil, nil))
    }

    /// Reads one scalar and rejects statement failures rather than returning a guessed default.
    private static func scalarInt(_ sql: String, in database: OpaquePointer) throws -> Int {
        let statement = try prepare(sql, in: database)
        defer { sqlite3_finalize(statement) }
        guard try hasRow(statement), let value = Int(exactly: sqlite3_column_int64(statement, 0)) else {
            throw SQLiteMemoryStoreError.statementFailed
        }
        return value
    }

    /// Distinguishes a real end-of-results from BUSY, corruption or another SQLite step failure.
    private static func hasRow(_ statement: OpaquePointer?) throws -> Bool {
        let result = sqlite3_step(statement)
        if result == SQLITE_ROW { return true }
        if result == SQLITE_DONE { return false }
        try check(result)
        throw SQLiteMemoryStoreError.statementFailed
    }

    /// Requires statement completion for a single atomic upsert.
    private static func requireDone(_ statement: OpaquePointer?) throws {
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE else {
            try check(result)
            throw SQLiteMemoryStoreError.statementFailed
        }
    }

    /// Maps SQLite outcomes to finite categories; cancellation remains recognizable if SQLite was interrupted.
    private static func check(_ result: Int32) throws {
        switch result {
        case SQLITE_OK: return
        case SQLITE_BUSY, SQLITE_LOCKED: throw SQLiteMemoryStoreError.databaseBusy
        case SQLITE_INTERRUPT where Task<Never, Never>.isCancelled: throw CancellationError()
        default: throw SQLiteMemoryStoreError.statementFailed
        }
    }

    private static let legacyTableSQL = """
        CREATE TABLE memories (
            memory_id TEXT PRIMARY KEY, event_id TEXT NOT NULL, correlation_id TEXT NOT NULL,
            project_id TEXT, repository_id TEXT, session_id TEXT, user_id TEXT, team_id TEXT, organization_id TEXT,
            source_subsystem TEXT NOT NULL, source_actor TEXT NOT NULL, source_label TEXT NOT NULL,
            kind TEXT NOT NULL, privacy_level TEXT NOT NULL, summary TEXT NOT NULL, content TEXT NOT NULL,
            tags_json TEXT NOT NULL, metadata_json TEXT NOT NULL, related_json TEXT NOT NULL,
            checksum TEXT NOT NULL, created_at REAL NOT NULL
        );
        """
    private static let scopeAdditions = [
        "ALTER TABLE memories ADD COLUMN checkpoint_id TEXT;",
        "ALTER TABLE memories ADD COLUMN lease_id TEXT;",
        "ALTER TABLE memories ADD COLUMN environment_id TEXT;",
        "ALTER TABLE memories ADD COLUMN scope_memory_id TEXT;",
        "ALTER TABLE memories ADD COLUMN scope_format_version INTEGER NOT NULL DEFAULT 0 CHECK(scope_format_version IN (0, 1));",
    ]
    private static let indexStatements = [
        "CREATE INDEX IF NOT EXISTS memories_project_idx ON memories(project_id);",
        "CREATE INDEX IF NOT EXISTS memories_repository_idx ON memories(repository_id);",
        "CREATE INDEX IF NOT EXISTS memories_session_idx ON memories(session_id);",
        "CREATE INDEX IF NOT EXISTS memories_kind_idx ON memories(kind);",
        "CREATE INDEX IF NOT EXISTS memories_created_idx ON memories(created_at DESC);",
    ]
}

// SQLite copies all bound text before the Swift temporary is released; this is a C ABI sentinel, not shared mutable state.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
