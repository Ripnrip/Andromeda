import CloudKit
import Foundation
import SwiftData
import Testing
@testable import MemoryKit

/// Every transport here is a scripted actor. No account, CKContainer/CKDatabase, network,
/// credentials, installed store, deletion or remote enumeration is used by these source tests.
@Suite("Memory v1 minimized sync metadata", .timeLimit(.minutes(1)))
@MainActor
struct MemoryV1SyncMetadataTests {
    /// A fresh or already-compatible record emits precisely the independent four-key oracle.
    /// Ordinary paths/attribution are intentionally NOT secret-shaped: classification alone
    /// cannot minimize these fields. Neither the metadata nor any local row may be rewritten.
    @Test("Only versioned minimized user fields are saved", arguments: [MetadataDatabase.Shape.missing, .empty, .current])
    func allowlistedWireFields(_ shape: MetadataDatabase.Shape) async throws {
        let local = Self.snapshot(visibility: " PUBLIC ")
        let (model, store) = try Self.store([local])
        let database = MetadataDatabase(shape: shape)
        let engine = Self.engine(model: model, database: database)
        #expect(try await engine.sync() == .completed(uploaded: 1, skippedVisibility: 0))
        #expect(try await engine.sync() == .completed(uploaded: 1, skippedVisibility: 0))
        let observed = await database.observation()
        #expect(observed.lookups == 2)
        #expect(observed.saves.count == 2)
        #expect(observed.queries == 0)
        #expect(observed.deletes == 0)
        for saved in observed.saves {
            #expect(saved.keys == ["metadataVersion", "createdAt", "narrative", "visibility"])
            #expect(saved.encryptedKeys.isEmpty)
            #expect(saved.version == 1)
            #expect(saved.createdAt == local.createdAt)
            #expect(saved.narrative == local.narrative)
            #expect(saved.visibility == "public")
            #expect(saved.recordName == local.id.uuidString)
            for omitted in [local.project, local.agent, local.provenance, local.contentHash, local.materializedPath ?? "", local.tags.joined()] {
                #expect(!saved.userValues.contains(omitted))
            }
        }
        #expect(try await store.fetchAll() == [local])
    }

    /// Populated legacy/unknown records are blocked after one lookup and before any save.
    /// The retained fake CKRecord is compared before/after to prove refusal did not clear keys
    /// or replace records. Future version, partial schema, encrypted fields and parent references
    /// are equally untrusted; a now-nil local path is never permission to remove an old path.
    @Test("Legacy remote metadata blocks export without mutation or retries", arguments: MetadataDatabase.Shape.blockedShapes)
    func legacyMetadataRequiresSeparateRemediation(_ shape: MetadataDatabase.Shape) async throws {
        let local = Self.snapshot(materializedPath: nil)
        let (model, store) = try Self.store([local])
        let database = MetadataDatabase(shape: shape)
        let engine = Self.engine(model: model, database: database)
        await #expect(throws: SyncError.remoteMetadataRequiresRemediation) { try await engine.sync() }
        let observed = await database.observation()
        #expect(observed.lookups == 1)
        #expect(observed.saves.isEmpty)
        #expect(observed.before == observed.after)
        #expect(observed.queries == 0)
        #expect(observed.deletes == 0)
        #expect(await engine.isCloudDirty)
        #expect(await engine.lastSyncDate == nil)
        #expect(await engine.lastSyncResult == nil)
        #expect(await engine.isSyncingInProgress == false)
        #expect(try await store.fetchAll() == [local])
    }

    /// Preserve prefixed credential regressions at the real pretransport boundary as well as
    /// capture. Both explicit exportable suggestions, narrative and tags are exercised; the
    /// database must observe zero lookup/save/query/delete calls, not just zero saved rows.
    @Test("Sensitive fields are refused before every transport call", arguments: [VisibilityClass.public, .friends])
    func sensitiveSnapshotsPerformZeroTransport(_ suggestion: VisibilityClass) async throws {
        let values = ["[cloak]", "DATABASE_PASSWORD=fixture-only", "SERVICE_API_KEY=fixture-only", "OAUTH_CLIENT_SECRET=fixture-only"]
        let records = values.enumerated().flatMap { index, value in
            [
                Self.snapshot(narrative: value, visibility: suggestion.rawValue, hash: "narrative-\(index)"),
                Self.snapshot(narrative: "Ordinary fixture \(index)", visibility: suggestion.rawValue, tags: [value], hash: "tags-\(index)")
            ]
        }
        let (model, store) = try Self.store(records)
        let database = MetadataDatabase(shape: .missing)
        #expect(try await Self.engine(model: model, database: database).sync() == .completed(uploaded: 0, skippedVisibility: records.count))
        let observed = await database.observation()
        #expect(observed.lookups == 0)
        #expect(observed.saves.isEmpty)
        #expect(observed.queries == 0)
        #expect(observed.deletes == 0)
        #expect(try await store.count() == records.count)
    }

    /// Suspend a lookup with an explicit continuation, mutate local SwiftData via its actor,
    /// then release transport. The bytes saved must come from the original reclassified value
    /// snapshot, never from a mutated model reference. This does NOT assert transactional policy
    /// revocation during an in-flight network operation or permit replication activation.
    @Test("In-flight export retains the immutable policy snapshot")
    func lookupSuspensionDoesNotChangeOutgoingPayload() async throws {
        let original = Self.snapshot()
        let (model, store) = try Self.store([original])
        let gate = MetadataLookupGate()
        let database = MetadataDatabase(shape: .missing, gate: gate)
        let engine = Self.engine(model: model, database: database)
        let task = Task { try await engine.sync() }
        await gate.waitForEntry()
        let changed = AnimaEpisodicRecordSnapshot(
            id: original.id, contentHash: "changed-local-fixture", createdAt: original.createdAt,
            project: original.project, agent: original.agent,
            narrative: "DATABASE_PASSWORD=fixture-only", visibility: VisibilityClass.internal.rawValue,
            provenance: original.provenance, tags: ["cloak"], materializedPath: "/synthetic-local/changed.md"
        )
        do {
            try await store.update(changed)
        } catch {
            await gate.release()
            _ = await task.result
            throw error
        }
        await gate.release()
        #expect(try await task.value == .completed(uploaded: 1, skippedVisibility: 0))
        let observed = await database.observation()
        let saved = try #require(observed.saves.first)
        #expect(saved.narrative == original.narrative)
        #expect(saved.visibility == original.visibility)
        #expect(!saved.userValues.contains("fixture-only"))
        #expect(saved.keys == ["metadataVersion", "createdAt", "narrative", "visibility"])
        #expect(try await store.fetch(id: original.id) == changed)
    }

    /// Invalid/unsafe resource settings are rejected before delay conversion or transport.
    /// A synthetic NaN cannot become an integer conversion trap; there are no wall-clock sleeps.
    @Test("Retry configuration is bounded before transport")
    func invalidRetryConfigurationPerformsZeroTransport() async throws {
        let configs = [
            SyncConfig.testing(maxRetryAttempts: 0),
            SyncConfig.testing(maxRetryAttempts: Int.max),
            SyncConfig.testing(retryDelay: -1),
            SyncConfig.testing(retryDelay: .nan),
            SyncConfig.testing(retryDelay: .infinity),
            SyncConfig.testing(minBatteryLevel: .nan)
        ]
        for config in configs {
            let (model, _) = try Self.store([Self.snapshot()])
            let database = MetadataDatabase(shape: .missing)
            let engine = CloudKitSyncEngine(modelContainer: model, ckDatabase: database, deviceMonitor: MetadataDeviceMonitor(), syncConfig: config)
            await #expect(throws: SyncError.invalidConfiguration) { try await engine.sync() }
            let observed = await database.observation()
            #expect(observed.lookups == 0)
            #expect(observed.saves.isEmpty)
            #expect(observed.queries == 0)
            #expect(observed.deletes == 0)
        }
    }

    /// Policy-input bytes, and the number of records a seal must cover, are bounded before any lookup.
    /// Overflow is an explicit blocked outcome, not truncation presented as a completed export.
    @Test("Export input budgets fail closed before transport", arguments: [false, true])
    func exportBudgetsPerformZeroTransport(_ sealed: Bool) async throws {
        let records: [AnimaEpisodicRecordSnapshot]
        if sealed {
            records = (0...CloudKitWireMetadata.maximumSealedRecords).map { index in Self.snapshot(hash: "budget-\(index)") }
        } else {
            records = [Self.snapshot(narrative: String(repeating: "x", count: CloudKitWireMetadata.maximumTextBytes + 1))]
        }
        let (model, _) = try Self.store(records)
        let database = MetadataDatabase(shape: .missing)
        let accepting: @Sendable ([AnimaEpisodicRecordSnapshot]) -> Result<Void, SyncError> = { _ in .success(()) }
        let verifier = sealed ? accepting : nil
        let engine = CloudKitSyncEngine(
            modelContainer: model, ckDatabase: database, deviceMonitor: MetadataDeviceMonitor(),
            syncConfig: .testing(retryDelay: 0), sealVerifier: verifier
        )
        await #expect(throws: SyncError.exportLimitExceeded) { try await engine.sync() }
        let observed = await database.observation()
        #expect(observed.lookups == 0)
        #expect(observed.saves.isEmpty)
        #expect(observed.queries == 0)
        #expect(observed.deletes == 0)
    }

    /// Existing string-carrying cases are retained for source compatibility, but their rendered
    /// public reasons may not expose raw provider or caller-injected diagnostic payloads.
    @Test("Sync rendered errors are finite even for legacy associated strings")
    func syncErrorsDoNotRenderSyntheticMarkers() {
        let marker = "SYNTHETIC-PRIVATE-SYNC-DIAGNOSTIC"
        for error in [SyncError.cloudKitError(marker), .serializationError(marker), .sealVerificationFailed(marker)] {
            #expect(!error.localizedDescription.contains(marker))
        }
    }

    /// Deliberately local-only metadata includes a benign path and attribution, not credentials.
    private static func snapshot(
        narrative: String = "Ordinary export fixture",
        visibility: String = VisibilityClass.public.rawValue,
        tags: [String] = ["local-operational-tag"],
        hash: String = "sha256:local-only-fixture",
        materializedPath: String? = "/synthetic-local/materialized-note.md"
    ) -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            contentHash: hash, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            project: "local-project-attribution", agent: "local-agent-attribution", narrative: narrative,
            visibility: visibility, provenance: "fixture://local-provenance", tags: tags, materializedPath: materializedPath
        )
    }

    /// Creates a new in-memory store with implicit CloudKit explicitly disabled. Unique hash
    /// fixtures avoid native upsert merging, so record-count budget coverage counts actual rows.
    private static func store(_ records: [AnimaEpisodicRecordSnapshot]) throws -> (ModelContainer, SwiftDataContainer) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let model = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: config)
        let context = ModelContext(model)
        context.autosaveEnabled = false
        for record in records { context.insert(AnimaEpisodicRecord(snapshot: record)) }
        try context.save()
        return (model, SwiftDataContainer(modelContainer: model))
    }

    /// Injects fixed prerequisites and a finite no-delay retry policy, never a system monitor.
    private static func engine(model: ModelContainer, database: MetadataDatabase) -> CloudKitSyncEngine {
        CloudKitSyncEngine(modelContainer: model, ckDatabase: database, deviceMonitor: MetadataDeviceMonitor(), syncConfig: .testing(retryDelay: 0))
    }
}

private struct MetadataDeviceMonitor: DeviceStateMonitoring {
    /// Supplies synthetic network eligibility without observing actual device state.
    func currentConnectionStatus() -> ConnectionStatus { .wifi }
    /// Supplies synthetic power eligibility without observing actual device state.
    func currentBatteryState() -> BatteryState { .full }
}

/// A bounded, single-use handshake owns both continuations and uses no sleep or polling loop.
actor MetadataLookupGate {
    private var entered = false
    private var entryWaiter: CheckedContinuation<Void, Never>?
    private var paused: CheckedContinuation<Void, Never>?

    /// Announces lookup entry and suspends the injected transport until the mutation is complete.
    func pause() async {
        entered = true
        entryWaiter?.resume()
        entryWaiter = nil
        await withCheckedContinuation { paused = $0 }
    }

    /// Waits for the explicit entry event, avoiding timing-dependent cancellation or mutation.
    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiter = $0 }
    }

    /// Releases exactly the one transport operation owned by this fixture.
    func release() {
        paused?.resume()
        paused = nil
    }
}

/// Local CKRecord instances model remote bytes; all observations leaving this actor are values.
actor MetadataDatabase: CloudKitDatabase {
    enum Shape: Sendable, Equatable {
        case missing, empty, current, legacyPath, legacyAttribution, unknownField, futureVersion
        case partialCurrent, encryptedField, wrongType, wrongIdentity, parentReference, currentPlusPath
        case removedUnknownField, removedEncryptedField

        static let blockedShapes: [Shape] = [
            .legacyPath, .legacyAttribution, .unknownField, .futureVersion, .partialCurrent,
            .encryptedField, .wrongType, .wrongIdentity, .parentReference, .currentPlusPath,
            .removedUnknownField, .removedEncryptedField
        ]
    }

    struct Fields: Sendable, Equatable {
        let recordName: String
        let keys: Set<String>
        let encryptedKeys: Set<String>
        let version: Int?
        let createdAt: Date?
        let narrative: String?
        let visibility: String?
        let userValues: String
        let parentName: String?
    }

    struct Observation: Sendable {
        let lookups: Int
        let saves: [Fields]
        let queries: Int
        let deletes: Int
        let before: Fields?
        let after: Fields?
    }

    private let shape: Shape
    private let gate: MetadataLookupGate?
    private var lookups = 0
    private var saves: [Fields] = []
    private var queries = 0
    private var deletes = 0
    private var remote: CKRecord?
    private var before: Fields?

    /// Chooses synthetic metadata and an optional controlled suspension; constructs no backend.
    init(shape: Shape, gate: MetadataLookupGate? = nil) {
        self.shape = shape
        self.gate = gate
    }

    /// Captures only field-value observations; retaining a mutable outgoing record is unnecessary.
    func save(_ record: CKRecord) async throws -> CKRecord {
        saves.append(Self.fields(record))
        return record
    }

    /// Returns known synthetic schemas only; missing is the sole create authorization.
    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        lookups += 1
        if let gate { await gate.pause() }
        if shape == .missing { throw CKError(.unknownItem) }
        let id = shape == .wrongIdentity ? CKRecord.ID(recordName: "different-fixture-identity") : recordID
        let record = CKRecord(recordType: shape == .wrongType ? "OtherFixtureType" : CloudKitSyncEngine.recordType, recordID: id)
        switch shape {
        case .missing, .empty, .wrongType, .wrongIdentity:
            break
        case .legacyPath:
            record["materializedPath"] = "/synthetic-local/stale-path.md" as CKRecordValue
            record["narrative"] = "SYNTHETIC-STALE-REMOTE" as CKRecordValue
        case .legacyAttribution:
            record["agent"] = "synthetic-old-attribution" as CKRecordValue
            record["provenance"] = "fixture://old-provenance" as CKRecordValue
        case .unknownField:
            Self.currentFields(record)
            record["unknownField"] = "SYNTHETIC-UNKNOWN-REMOTE" as CKRecordValue
        case .futureVersion:
            Self.currentFields(record)
            record["metadataVersion"] = NSNumber(value: 2)
        case .partialCurrent:
            record["metadataVersion"] = NSNumber(value: 1)
        case .encryptedField:
            Self.currentFields(record)
            record.encryptedValues["legacyEncrypted"] = "SYNTHETIC-ENCRYPTED-REMOTE" as CKRecordValue
        case .parentReference:
            Self.currentFields(record)
            record.parent = CKRecord.Reference(recordID: CKRecord.ID(recordName: "synthetic-parent"), action: .none)
        case .currentPlusPath:
            Self.currentFields(record)
            record["materializedPath"] = "/synthetic-local/stale-path.md" as CKRecordValue
        case .removedUnknownField:
            Self.currentFields(record)
            record["unknownField"] = "SYNTHETIC-UNKNOWN-REMOTE" as CKRecordValue
            record["unknownField"] = nil
        case .removedEncryptedField:
            Self.currentFields(record)
            record.encryptedValues["legacyEncrypted"] = "SYNTHETIC-ENCRYPTED-REMOTE" as CKRecordValue
            record.encryptedValues["legacyEncrypted"] = nil
        case .current:
            Self.currentFields(record)
        }
        remote = record
        before = Self.fields(record)
        return record
    }

    /// Emits an independent current-version fixture with stale values that must all be overwritten.
    private static func currentFields(_ record: CKRecord) {
        record["metadataVersion"] = NSNumber(value: 1)
        record["createdAt"] = Date(timeIntervalSince1970: 0) as CKRecordValue
        record["narrative"] = "SYNTHETIC-STALE-REMOTE" as CKRecordValue
        record["visibility"] = "friends" as CKRecordValue
    }

    /// Returns immutable evidence rather than crossing isolation with mutable test records.
    private static func fields(_ record: CKRecord) -> Fields {
        let values = record.allKeys().sorted().map { String(describing: record[$0]) }.joined(separator: "\n")
        return Fields(
            recordName: record.recordID.recordName, keys: Set(record.allKeys()),
            encryptedKeys: Set(record.encryptedValues.allKeys()),
            version: (record["metadataVersion"] as? NSNumber)?.intValue,
            createdAt: record["createdAt"] as? Date, narrative: record["narrative"] as? String,
            visibility: record["visibility"] as? String, userValues: values,
            parentName: record.parent?.recordID.recordName
        )
    }

    /// Counts forbidden deletes without deleting anything, even in the fixture.
    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID {
        deletes += 1
        return recordID
    }

    /// Counts forbidden enumeration without querying or synthesizing an external collection.
    func records(
        matching query: CKQuery,
        inZoneWith zoneID: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?,
        resultsLimit: Int
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?) {
        queries += 1
        return ([], nil)
    }

    /// Supplies only value observations for assertions after the engine finishes.
    func observation() -> Observation {
        Observation(lookups: lookups, saves: saves, queries: queries, deletes: deletes, before: before, after: remote.map(Self.fields))
    }
}
