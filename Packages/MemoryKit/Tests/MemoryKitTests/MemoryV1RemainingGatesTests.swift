import CloudKit
import Foundation
import SwiftData
import Testing
@testable import MemoryKit

/// Named receipts for the three Memory v1 gates that remain after single-host installed acceptance.
///
/// These suites prove source policy and composition only. They do not access a CloudKit account,
/// entitlements, network, installed signed app, or live multi-host replica.
@Suite("Memory v1 remaining gates (egress / fanout / alias)")
@MainActor
struct MemoryV1RemainingGatesTests {
    // MARK: - Privacy / egress (policy-closed)

    /// Restricted rows never touch a scripted transport, even when visibility is exportable.
    /// This closes the egress *policy* gate; live CloudKit account push stays separately gated.
    @Test("Egress policy: cloak and credential rows perform zero transport")
    func egressPolicyZeroTransportForRestricted() async throws {
        let restricted = [
            Self.snapshot(narrative: "Keep this [cloak] note local", visibility: "public", hash: "cloak"),
            Self.snapshot(
                narrative: "Ordinary fixture", visibility: "friends", tags: ["DATABASE_PASSWORD=fixture-only"],
                hash: "cred"
            ),
            Self.snapshot(narrative: "Keep this private", visibility: "private", hash: "private"),
            Self.snapshot(narrative: "Keep this internal", visibility: "internal", hash: "internal"),
        ]
        let (model, store) = try Self.store(restricted)
        let database = SpyDatabase()
        let engine = CloudKitSyncEngine(
            modelContainer: model,
            ckDatabase: database,
            deviceMonitor: AlwaysEligibleMonitor(),
            syncConfig: .testing(retryDelay: 0)
        )
        #expect(try await engine.sync() == .completed(uploaded: 0, skippedVisibility: restricted.count))
        let observed = await database.observation()
        #expect(observed.lookups == 0)
        #expect(observed.saves == 0)
        #expect(observed.queries == 0)
        #expect(observed.deletes == 0)
        #expect(try await store.fetchAll().count == restricted.count)
    }

    /// An exportable public row reaches the minimized wire; provenance and tags never leave.
    @Test("Egress policy: public rows emit only the four allowlisted wire fields")
    func egressPolicyMinimizedWireForPublic() async throws {
        let local = Self.snapshot(visibility: "public")
        let (model, store) = try Self.store([local])
        let database = SpyDatabase(shape: .missing)
        let engine = CloudKitSyncEngine(
            modelContainer: model,
            ckDatabase: database,
            deviceMonitor: AlwaysEligibleMonitor(),
            syncConfig: .testing(retryDelay: 0)
        )
        #expect(try await engine.sync() == .completed(uploaded: 1, skippedVisibility: 0))
        let observed = await database.observation()
        #expect(observed.lookups == 1)
        #expect(observed.saves == 1)
        #expect(observed.lastKeys == ["metadataVersion", "createdAt", "narrative", "visibility"])
        for omitted in [local.project, local.agent, local.provenance, local.contentHash] {
            #expect(!(observed.lastUserValues?.contains(omitted) ?? false))
        }
        #expect(try await store.fetchAll() == [local])
    }

    // MARK: - Replication / fanout (local-only closed)

    /// Capture and installed synthetic retain never set a projection path or invoke CloudKit.
    @Test("Fanout disabled: installed synthetic retain leaves materializedPath nil")
    func fanoutDisabledOnInstalledRetain() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("memory-fanout-gate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Fanout-gate fixture cleanup failed.") }
        }
        let url = directory.appendingPathComponent("fixture.store")
        let pin = try MemoryV1InstalledPin(
            build: .init(binarySHA256: String(repeating: "a", count: 64), revision: String(repeating: "b", count: 40)),
            storeID: UUID(uuidString: "30000000-0000-4000-8000-000000000099")!
        )
        let key = UUID(uuidString: "10000000-0000-4000-8000-000000000099")!
        let memoryID = UUID(uuidString: "20000000-0000-4000-8000-000000000099")!
        let launch = UUID(uuidString: "40000000-0000-4000-8000-000000000099")!
        let container = try SwiftDataContainer.createOnDisk(at: url)
        let session = MemoryV1InstalledSession(
            authenticatedPrincipalID: UUID(uuidString: "60000000-0000-4000-8000-000000000099")!,
            grant: .syntheticExercise
        )
        let identity = MemoryV1InstalledIdentity(pin: pin, launchID: launch)
        let authority = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: container, runningIdentity: identity, session: session, makeID: { memoryID }
        )
        let capability = MemoryV1InstalledCapability(
            authority: authority, session: session, trustedIdentity: pin
        )
        let observation = try await capability.perform(.exercise(expected: pin, key: key))
        #expect(observation.original.originalMemoryID == memoryID)
        let row = try #require(try await container.fetch(id: memoryID))
        #expect(row.materializedPath == nil)
        #expect(row.visibility == VisibilityClass.private.rawValue)
    }

    /// Knowledge-sync remains an observe plan: opaque destinations only, no invoke payload.
    @Test("Fanout disabled: knowledge-sync plan has no invoke surface")
    func fanoutDisabledKnowledgeSyncObserveOnly() async throws {
        let plan = await SkillRegistry().knowledgeSyncPlan()
        #expect(plan.capabilityID == "skill.knowledge-sync")
        let data = try JSONEncoder().encode(plan)
        let json = String(decoding: data, as: UTF8.self)
        for banned in ["invoke", "execute", "dispatch", "fanout", "fan-out", "CloudKit", "cloudkit"] {
            #expect(!json.contains(banned), "observe plan must not advertise \(banned)")
        }
        #expect(plan.excluded == [KnowledgeSyncDestination.excludedNightlyIndexCapabilityID])
    }

    /// Product composition can refuse sync without performing lookups when disabled.
    @Test("Fanout disabled: syncDisabled performs zero transport")
    func fanoutDisabledWhenSyncOff() async throws {
        let (model, _) = try Self.store([Self.snapshot(visibility: "public")])
        let database = SpyDatabase(shape: .missing)
        let engine = CloudKitSyncEngine(
            modelContainer: model,
            ckDatabase: database,
            deviceMonitor: AlwaysEligibleMonitor(),
            syncConfig: .testing(isSyncEnabled: false, retryDelay: 0)
        )
        await #expect(throws: SyncError.syncDisabled) { try await engine.sync() }
        let observed = await database.observation()
        #expect(observed.lookups == 0)
        #expect(observed.saves == 0)
    }

    // MARK: - Helpers

    private static func snapshot(
        narrative: String = "Ordinary public fixture",
        visibility: String,
        tags: [String] = ["fixture"],
        hash: String = "public-hash",
        provenance: String = "fixture://egress-gate"
    ) -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            contentHash: hash,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            project: "Egress gate",
            agent: "gate-agent",
            narrative: narrative,
            visibility: visibility,
            provenance: provenance,
            tags: tags,
            materializedPath: nil
        )
    }

    private static func store(_ records: [AnimaEpisodicRecordSnapshot]) throws -> (ModelContainer, SwiftDataContainer) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let model = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: config)
        let context = ModelContext(model)
        context.autosaveEnabled = false
        for record in records { context.insert(AnimaEpisodicRecord(snapshot: record)) }
        try context.save()
        return (model, SwiftDataContainer(modelContainer: model))
    }
}

private struct AlwaysEligibleMonitor: DeviceStateMonitoring {
    func currentConnectionStatus() -> ConnectionStatus { .wifi }
    func currentBatteryState() -> BatteryState { .full }
}

/// Scripted CloudKitDatabase that records call counts without network or account access.
private actor SpyDatabase: CloudKitDatabase {
    enum Shape { case missing, empty }
    private let shape: Shape
    private var lookups = 0
    private var saves = 0
    private var queries = 0
    private var deletes = 0
    private var lastKeys: Set<String>?
    private var lastUserValues: String?

    init(shape: Shape = .empty) { self.shape = shape }

    struct Observation: Sendable {
        let lookups: Int
        let saves: Int
        let queries: Int
        let deletes: Int
        let lastKeys: Set<String>?
        let lastUserValues: String?
    }

    func save(_ record: CKRecord) async throws -> CKRecord {
        saves += 1
        lastKeys = Set(record.allKeys())
        lastUserValues = record.allKeys().compactMap { record[$0] as? String }.joined(separator: "|")
        return record
    }

    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        lookups += 1
        if shape == .missing { throw CKError(.unknownItem) }
        return CKRecord(recordType: CloudKitSyncEngine.recordType, recordID: recordID)
    }

    func records(
        matching query: CKQuery,
        inZoneWith zoneID: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?,
        resultsLimit: Int
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?) {
        queries += 1
        return ([], nil)
    }

    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID {
        deletes += 1
        return recordID
    }

    func observation() -> Observation {
        Observation(
            lookups: lookups, saves: saves, queries: queries, deletes: deletes,
            lastKeys: lastKeys, lastUserValues: lastUserValues
        )
    }
}
