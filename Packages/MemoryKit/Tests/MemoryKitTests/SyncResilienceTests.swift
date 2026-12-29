import CloudKit
import Foundation
import SwiftData
import Testing
@testable import MemoryKit

/// Stage 2 of the sync plan against a fake iCloud: repeats, interruptions, waits and large stores.
@Suite("Sync under stress", .timeLimit(.minutes(1)))
struct SyncResilienceTests {
    /// U1: a repeat writes nothing, and one edited memory sends only itself.
    @Test("Only changed memories are sent again")
    func sendsOnlyChanges() async throws {
        let (store, ids) = try await Self.store(count: 5)
        let cloud = FakeCloud()
        let engine = Self.engine(store, cloud)
        #expect(try await engine.sync() == .completed(uploaded: 5, skippedVisibility: 0))
        #expect(try await engine.sync() == .completed(uploaded: 0, unchanged: 5, skippedVisibility: 0))
        #expect(await cloud.saveRequests == 1)

        let old = try #require(try await store.fetch(id: ids[2]))
        try await store.update(Self.snapshot(id: old.id, narrative: "edited", createdAt: old.createdAt))
        #expect(try await engine.sync() == .completed(uploaded: 1, unchanged: 4, skippedVisibility: 0))
        #expect(await cloud.narrative(of: ids[2]) == "edited")
        #expect(await cloud.count == 5)
    }

    /// U6: a store past the old 1,000 limit arrives whole, in requests that stay inside Apple's limits.
    @Test("1,001 memories all arrive")
    func largeStoreArrives() async throws {
        let (store, _) = try await Self.store(count: 1_001)
        let cloud = FakeCloud()
        let engine = Self.engine(store, cloud)
        #expect(try await engine.sync() == .completed(uploaded: 1_001, skippedVisibility: 0))
        #expect(await cloud.count == 1_001)
        #expect(await cloud.largestRequest <= CloudKitWireMetadata.maximumBatchRecords)
        #expect(await cloud.saveRequests == 11)
    }

    /// Long memories are split by size as well as by count, and none is dropped.
    @Test("Requests stay under the byte limit")
    func batchesRespectBytes() {
        let long = (0..<10).map { _ in
            Self.snapshot(narrative: String(repeating: "x", count: CloudKitWireMetadata.maximumTextBytes - 1_000))
        }
        let batches = CloudKitWireMetadata.batches(of: long)
        #expect(batches.flatMap { $0 }.map(\.id) == long.map(\.id))
        #expect(batches.allSatisfy { batch in
            batch.reduce(0) { $0 + $1.narrative.utf8.count } <= CloudKitWireMetadata.maximumBatchTextBytes
        })
    }

    /// U4: a sync cut off partway leaves some records behind; the next engine sends only the rest.
    @Test("An interrupted sync resumes without duplicates")
    func resumesAfterInterruption() async throws {
        let (store, _) = try await Self.store(count: 250)
        let cloud = FakeCloud()
        await cloud.failSaves([nil, CKError(.networkFailure), CKError(.networkFailure)])
        let first = Self.engine(store, cloud, attempts: 2)
        #expect(try await first.sync() == .failedOpen(attempts: 2, reason: SyncInterruption.unreachable.rawValue))
        #expect(await first.lastUploadedCount == 100)
        #expect(await cloud.count == 100)

        let second = Self.engine(store, cloud)
        #expect(try await second.sync() == .completed(uploaded: 150, unchanged: 100, skippedVisibility: 0))
        #expect(await cloud.count == 250)
    }

    /// A retry inside one sync reports everything that sync wrote, not only its last attempt.
    @Test("Retries are counted once")
    func retryCountsOnce() async throws {
        let (store, _) = try await Self.store(count: 250)
        let cloud = FakeCloud()
        await cloud.failSaves([nil, CKError(.networkFailure)])
        #expect(try await Self.engine(store, cloud).sync() == .completed(uploaded: 250, skippedVisibility: 0))
        #expect(await cloud.saveRequests == 4)
    }

    /// One bad record in a request doesn't hide the others that were saved.
    @Test("A partly failed request keeps its successes")
    func partialFailure() async throws {
        let (store, ids) = try await Self.store(count: 3)
        let cloud = FakeCloud()
        await cloud.failOnce(ids[1], with: CKError(.serverRecordChanged))
        #expect(try await Self.engine(store, cloud).sync() == .completed(uploaded: 3, skippedVisibility: 0))
        #expect(await cloud.count == 3)
    }

    /// U5: Apple's wait wins over a shorter configured delay, and a longer configured delay still holds.
    @Test("Waits as long as Apple asks", arguments: [(7.0, 1.0, 7.0), (2.0, 5.0, 5.0)])
    func honoursRetryAfter(asked: Double, configured: Double, expected: Double) async throws {
        let (store, _) = try await Self.store(count: 1)
        let cloud = FakeCloud()
        await cloud.failSaves([Self.slowDown(asked)])
        let clock = FakeClock()
        let engine = Self.engine(store, cloud, delay: configured, clock: clock)
        #expect(try await engine.sync() == .completed(uploaded: 1, skippedVisibility: 0))
        #expect(clock.sleeps == [expected])
        #expect(await engine.nextSyncAllowedAt == nil)
    }

    /// A long wait ends the sync, and later calls leave iCloud alone until the time has passed.
    @Test("A long wait stops the sync until it's over")
    func longWaitBlocksEarlySync() async throws {
        let (store, _) = try await Self.store(count: 1)
        let cloud = FakeCloud()
        await cloud.failSaves([Self.slowDown(600)])
        let clock = FakeClock()
        let engine = Self.engine(store, cloud, clock: clock)
        let waiting = SyncInterruption.askedToWait.rawValue
        #expect(try await engine.sync() == .failedOpen(attempts: 1, reason: waiting))
        clock.advance(599)
        #expect(try await engine.sync() == .failedOpen(attempts: 0, reason: waiting))
        #expect(await cloud.lookupRequests == 1)
        #expect(clock.sleeps.isEmpty)
        clock.advance(2)
        #expect(try await engine.sync() == .completed(uploaded: 1, skippedVisibility: 0))
    }

    /// U2, U3: each cause has its own status, local memories stay put, and only waiting problems retry.
    @Test("Failures say what happened", arguments: [
        (CKError.Code.networkUnavailable, SyncInterruption.unreachable, 3),
        (.notAuthenticated, .signedOut, 1),
        (.quotaExceeded, .storageFull, 1),
        (.internalError, .other, 3),
    ])
    func honestStatus(code: CKError.Code, reason: SyncInterruption, attempts: Int) async throws {
        let (store, _) = try await Self.store(count: 2)
        let before = try await store.fetchAll()
        let cloud = FakeCloud()
        await cloud.failLookups(CKError(code))
        let engine = Self.engine(store, cloud)
        #expect(try await engine.sync() == .failedOpen(attempts: attempts, reason: reason.rawValue))
        #expect(await engine.isCloudDirty)
        #expect(await engine.lastSyncDate == nil)
        #expect(await cloud.count == 0)
        #expect(try await store.fetchAll().map(\.id).sorted { $0.uuidString < $1.uuidString }
            == before.map(\.id).sorted { $0.uuidString < $1.uuidString })

        await cloud.failLookups(nil)
        #expect(try await engine.sync() == .completed(uploaded: 2, skippedVisibility: 0))
    }

    /// A memory made private between the check and its upload isn't sent.
    @Test("A memory made private mid-sync stays local")
    func madePrivateMidSync() async throws {
        let (store, ids) = try await Self.store(count: 150)
        let cloud = FakeCloud()
        await cloud.onFirstSave { sent in
            for id in ids where !sent.contains(id) {
                try? await store.update(Self.snapshot(id: id, visibility: .private))
            }
        }
        #expect(try await Self.engine(store, cloud).sync() == .completed(uploaded: 100, skippedVisibility: 50))
        #expect(await cloud.count == 100)
    }

    /// The seal check covers exact contents, so a memory edited after it isn't sent until the next sync.
    @Test("An edit after the seal check stops the sync")
    func editAfterSealCheck() async throws {
        let (store, ids) = try await Self.store(count: 150)
        let cloud = FakeCloud()
        await cloud.onFirstSave { sent in
            for id in ids where !sent.contains(id) {
                try? await store.update(Self.snapshot(id: id, narrative: "edited \(id)"))
            }
        }
        let engine = Self.engine(store, cloud, sealVerifier: { _ in .success(()) })
        await #expect(throws: SyncError.sealVerificationFailed("A memory changed after its seal was checked")) {
            try await engine.sync()
        }
        #expect(await cloud.count == 100)
        #expect(try await engine.sync() == .completed(uploaded: 50, unchanged: 100, skippedVisibility: 0))
    }

    // MARK: - Fixtures

    private static func slowDown(_ seconds: Double) -> CKError {
        CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: seconds])
    }

    private static func snapshot(
        id: UUID = UUID(), narrative: String? = nil, createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        visibility: VisibilityClass = .public
    ) -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            id: id, contentHash: "fixture-\(id)", createdAt: createdAt, project: "fixture", agent: "fixture",
            narrative: narrative ?? "note \(id)", visibility: visibility.rawValue, provenance: "fixture://sync"
        )
    }

    private static func store(count: Int) async throws -> (SwiftDataContainer, [UUID]) {
        let store = try SwiftDataContainer.createInMemory()
        let snapshots = (0..<count).map { _ in snapshot() }
        let context = ModelContext(store.modelContainer)
        for snapshot in snapshots { context.insert(AnimaEpisodicRecord(snapshot: snapshot)) }
        try context.save()
        return (store, snapshots.map(\.id))
    }

    private static func engine(
        _ store: SwiftDataContainer, _ cloud: FakeCloud, attempts: Int = 3, delay: Double = 0,
        clock: FakeClock = FakeClock(),
        sealVerifier: (@Sendable ([AnimaEpisodicRecordSnapshot]) -> Result<Void, SyncError>)? = nil
    ) -> CloudKitSyncEngine {
        CloudKitSyncEngine(
            modelContainer: store.modelContainer, ckDatabase: cloud, deviceMonitor: MockDeviceStateMonitor(),
            syncConfig: .testing(maxRetryAttempts: attempts, retryDelay: delay),
            sealVerifier: sealVerifier, now: { clock.now }, sleep: { clock.sleep($0) }
        )
    }
}

/// Time that only moves when a test or a requested sleep moves it.
private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)
    private var recorded: [Double] = []

    var now: Date { lock.withLock { date } }
    var sleeps: [Double] { lock.withLock { recorded } }
    func advance(_ seconds: Double) { lock.withLock { date += seconds } }
    func sleep(_ seconds: Double) {
        lock.withLock {
            date += seconds
            if seconds > 0 { recorded.append(seconds) }
        }
    }
}

/// An iCloud stand-in that stores copies, counts requests and fails on script.
private actor FakeCloud: CloudKitDatabase {
    private var stored: [CKRecord.ID: CKRecord] = [:]
    private var saveScript: [CKError?] = []
    private var lookupError: CKError?
    private var oneTimeFailures: [CKRecord.ID: CKError] = [:]
    private var firstSave: (@Sendable (Set<UUID>) async -> Void)?
    private(set) var saveRequests = 0
    private(set) var lookupRequests = 0
    private(set) var largestRequest = 0

    var count: Int { stored.count }
    func narrative(of id: UUID) -> String? { stored[CKRecord.ID(recordName: id.uuidString)]?["narrative"] as? String }
    func failSaves(_ script: [CKError?]) { saveScript = script }
    func failLookups(_ error: CKError?) { lookupError = error }
    func failOnce(_ id: UUID, with error: CKError) { oneTimeFailures[CKRecord.ID(recordName: id.uuidString)] = error }
    func onFirstSave(_ action: @escaping @Sendable (Set<UUID>) async -> Void) { firstSave = action }

    func records(
        for ids: [CKRecord.ID], desiredKeys _: [CKRecord.FieldKey]?
    ) async throws -> [CKRecord.ID: Result<CKRecord, any Error>] {
        lookupRequests += 1
        largestRequest = max(largestRequest, ids.count)
        if let lookupError { throw lookupError }
        return Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, stored[id].map { .success(Self.copy($0)) } ?? .failure(CKError(.unknownItem)))
        })
    }

    func modifyRecords(
        saving records: [CKRecord], deleting _: [CKRecord.ID],
        savePolicy _: CKModifyRecordsOperation.RecordSavePolicy, atomically _: Bool
    ) async throws -> (
        saveResults: [CKRecord.ID: Result<CKRecord, any Error>],
        deleteResults: [CKRecord.ID: Result<Void, any Error>]
    ) {
        saveRequests += 1
        largestRequest = max(largestRequest, records.count)
        if !saveScript.isEmpty, let error = saveScript.removeFirst() { throw error }
        var results: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
        for record in records {
            if let error = oneTimeFailures.removeValue(forKey: record.recordID) {
                results[record.recordID] = .failure(error)
            } else {
                stored[record.recordID] = Self.copy(record)
                results[record.recordID] = .success(record)
            }
        }
        if let action = firstSave {
            firstSave = nil
            await action(Set(records.compactMap { UUID(uuidString: $0.recordID.recordName) }))
        }
        return (results, [:])
    }

    /// Fresh field-only copy, so the engine can't "save" by editing the stored object.
    private static func copy(_ record: CKRecord) -> CKRecord {
        let copy = CKRecord(recordType: record.recordType, recordID: record.recordID)
        for key in record.allKeys() { copy[key] = record[key] }
        return copy
    }

    // The engine must use the batch calls above.
    func save(_: CKRecord) async throws -> CKRecord { throw CKError(.internalError) }
    func record(for _: CKRecord.ID) async throws -> CKRecord { throw CKError(.internalError) }
    func deleteRecord(withID _: CKRecord.ID) async throws -> CKRecord.ID { throw CKError(.internalError) }
    func records(
        matching _: CKQuery, inZoneWith _: CKRecordZone.ID?,
        desiredKeys _: [CKRecord.FieldKey]?, resultsLimit _: Int
    ) async throws -> (
        matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?
    ) { throw CKError(.internalError) }
}
