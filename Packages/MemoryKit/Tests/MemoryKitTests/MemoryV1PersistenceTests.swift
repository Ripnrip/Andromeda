import Foundation
import SwiftData
import Testing
@testable import MemoryKit

/// Persistence proofs are confined to a new UUID-scoped directory per test invocation.
/// No helper uses the default store location, an installed database, or a live backend.
@Suite("Memory v1 durable persistence")
struct MemoryV1PersistenceTests {
    /// A finite mutation matrix exercises the same rollback contract for every write verb.
    enum Mutation: CaseIterable, Sendable {
        case insert, update, delete, clearAll
    }

    /// Owns only the temporary files created by one test, including SQLite sidecars.
    private struct TemporaryStore: Sendable {
        let directory: URL
        let url: URL

        /// Creates a fresh directory; an existing store is never selected or replaced.
        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("memory-v1-persistence-\(UUID().uuidString)", isDirectory: true)
            url = directory.appendingPathComponent("fixture.store")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }

        /// Removes this test's directory only and reports cleanup failure rather than hiding it.
        func remove() {
            do {
                try FileManager.default.removeItem(at: directory)
            } catch {
                Issue.record("Could not remove the temporary persistence fixture.")
            }
        }
    }

    /// Builds deterministic record fields while letting each test own its UUIDs.
    private static func snapshot(
        id: UUID = UUID(),
        contentHash: String = "sha256:persistence-original",
        narrative: String = "Durable fixture narrative",
        createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            id: id,
            contentHash: contentHash,
            createdAt: createdAt,
            project: "PersistenceFixture",
            agent: "fixture-agent",
            narrative: narrative,
            visibility: VisibilityClass.private.rawValue,
            provenance: "fixture://persistence",
            tags: ["persistence", "handoff"]
        )
    }

    /// Seeds disk in a separate scope so the caller opens a different container and context.
    private static func seed(_ snapshots: [AnimaEpisodicRecordSnapshot], at url: URL) async throws {
        let container = try SwiftDataContainer.createOnDisk(at: url)
        for snapshot in snapshots {
            try await container.insert(snapshot, checkUniqueHash: true)
        }
    }

    /// Captures through the existing service boundary without the optional in-memory seal ledger.
    /// Returning only a value snapshot prevents the test from reusing the writer's context.
    private static func capture(at url: URL) async throws -> AnimaEpisodicRecordSnapshot {
        let container = try SwiftDataContainer.createOnDisk(at: url)
        let capture = CaptureService(container: container, ledger: nil)
        let id = try await capture.storeMemory(
            narrative: "  Durable capture handoff  ",
            project: "PersistenceFixture",
            agent: "fixture-agent",
            provenance: "fixture://capture",
            visibility: "unknown-fixture-visibility",
            tags: ["persistence", "handoff"]
        )
        let persisted = try #require(try await container.fetch(id: id))
        #expect(persisted.narrative == "Durable capture handoff")
        #expect(persisted.visibility == VisibilityClass.private.rawValue)
        #expect(persisted.materializedPath == nil)
        return persisted
    }

    /// A returned capture ID must resolve from a newly opened store and the retrieval service.
    /// Both fallback dependencies are fail-if-called fakes, so this proof cannot spawn or egress.
    @Test("Capture survives reopen and hands off to local retrieval")
    func captureReopensForRecall() async throws {
        let fixture = try TemporaryStore()
        defer { fixture.remove() }
        let expected = try await Self.capture(at: fixture.url)

        let reopened = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await reopened.fetch(id: expected.id) == expected)
        #expect(try await reopened.fetchByContentHash(expected.contentHash) == expected)
        #expect(try await reopened.count() == 1)

        let retrieval = RetrievalService(
            container: reopened,
            processRunner: ForbiddenProcessRunner(),
            ladybugSearch: ForbiddenSemanticSearch()
        )
        let result = try await retrieval.recallMemory(RecallQuery(
            text: "capture handoff",
            tags: expected.tags,
            project: expected.project,
            visibility: VisibilityClass.private.rawValue,
            includeVaultFallback: false,
            includeSemanticFallback: false
        ))
        let hit = try #require(result.hits.first)
        #expect(result.hits.count == 1)
        #expect(result.hotHitCount == 1)
        #expect(result.vaultHitCount == 0)
        #expect(result.semanticHitCount == 0)
        #expect(hit.memoryID == expected.id)
        #expect(hit.contentHash == expected.contentHash)
        #expect(hit.narrative == expected.narrative)
        #expect(hit.visibility == expected.visibility)
        #expect(hit.source == .hotStore)
        #expect(hit.path == nil)

        // Replaying the same narrative through capture is an explicit duplicate rejection,
        // not a second success or an upsert changing the already-returned memory identity.
        let capture = CaptureService(container: reopened, ledger: nil)
        do {
            _ = try await capture.storeMemory(
                narrative: expected.narrative,
                project: expected.project,
                agent: expected.agent,
                provenance: "fixture://replay"
            )
            Issue.record("Duplicate capture unexpectedly succeeded.")
        } catch let error as CaptureServiceError {
            guard case .storage(.duplicateContentHash) = error else {
                Issue.record("Duplicate capture returned the wrong typed outcome.")
                return
            }
        }
        #expect(try await reopened.fetchAll() == [expected])
    }

    /// Successful update and delete transactions must be visible from independent contexts.
    /// Missing identities remain explicit typed failures rather than acknowledged no-ops.
    @Test("Committed mutations and missing-record outcomes survive reopen")
    func committedMutationOutcomes() async throws {
        let fixture = try TemporaryStore()
        defer { fixture.remove() }
        let original = Self.snapshot()
        try await Self.seed([original], at: fixture.url)
        let updated = Self.snapshot(id: original.id, narrative: "Committed updated narrative")

        let writer = try SwiftDataContainer.createOnDisk(at: fixture.url)
        // A read before the write must not pin stale models across this actor's operations.
        #expect(try await writer.fetch(id: original.id) == original)
        try await writer.update(updated)
        let afterUpdate = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await afterUpdate.fetchAll() == [updated])

        let missing = Self.snapshot(contentHash: "sha256:missing")
        await #expect(throws: AnimaStorageError.recordNotFound) {
            try await writer.update(missing)
        }
        await #expect(throws: AnimaStorageError.recordNotFound) {
            try await writer.delete(id: missing.id)
        }
        #expect(try await writer.fetchAll() == [updated])

        try await writer.delete(id: original.id)
        let afterDelete = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await afterDelete.count() == 0)
        try await writer.insert(original, checkUniqueHash: true)
        try await writer.clearAll()
        let afterClear = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await afterClear.fetchAll().isEmpty)
    }

    /// Read-only configuration deterministically rejects commits without faulting the machine
    /// or changing permissions. Reusing the actor must not expose rejected mutable models,
    /// even on SwiftData runtimes that retain cached values after a failed save and rollback.
    @Test("Failed saves roll back every mutation", arguments: Mutation.allCases)
    func failedSaveRollsBack(_ mutation: Mutation) async throws {
        let fixture = try TemporaryStore()
        defer { fixture.remove() }
        let original = Self.snapshot()
        let second = Self.snapshot(
            contentHash: "sha256:persistence-second",
            createdAt: original.createdAt.addingTimeInterval(1)
        )
        let expected = [original, second]
        try await Self.seed(expected, at: fixture.url)

        let configuration = ModelConfiguration(url: fixture.url, allowsSave: false, cloudKitDatabase: .none)
        let modelContainer = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: configuration)
        let readOnly = SwiftDataContainer(modelContainer: modelContainer)
        do {
            try await Self.apply(mutation, to: readOnly, original: original)
            Issue.record("A read-only mutation unexpectedly committed.")
        } catch let error as AnimaStorageError {
            guard case .saveFailed = error else {
                Issue.record("A rejected commit returned the wrong storage outcome.")
                return
            }
        }

        // Exact equality through the same actor and a fresh container detects rejected
        // inserts, updates and deletes; a count-only or reopen-only check is insufficient.
        let afterRejectedMutation = try await readOnly.fetchAll()
        #expect(afterRejectedMutation == expected)
        #expect(try await readOnly.count() == expected.count)
        #expect(try await readOnly.fetch(id: original.id) == original)
        #expect(try await readOnly.fetchByContentHash(original.contentHash) == original)
        let reopened = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await reopened.fetchAll() == expected)
    }

    /// Pre-cancel the owned task itself before entering the storage actor, avoiding sleeps
    /// and cancellation races. Every mutation must leave the temporary store unchanged.
    @Test("Cancelled mutations do not commit", arguments: Mutation.allCases)
    func cancelledMutationDoesNotCommit(_ mutation: Mutation) async throws {
        let fixture = try TemporaryStore()
        defer { fixture.remove() }
        let original = Self.snapshot()
        try await Self.seed([original], at: fixture.url)
        let container = try SwiftDataContainer.createOnDisk(at: fixture.url)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await Self.apply(mutation, to: container, original: original)
        }
        switch await task.result {
        case .success:
            Issue.record("A pre-cancelled mutation unexpectedly committed.")
        case .failure(let error):
            #expect(error is CancellationError)
        }
        #expect(try await container.fetchAll() == [original])
        let reopened = try SwiftDataContainer.createOnDisk(at: fixture.url)
        #expect(try await reopened.fetchAll() == [original])
    }

    /// A malformed throwaway file must produce an open error, never a replacement store
    /// or an in-memory success. Deliberately malformed bytes are an independent oracle.
    @Test("Failed open preserves the requested file")
    func failedOpenDoesNotReplaceFile() throws {
        let fixture = try TemporaryStore()
        defer { fixture.remove() }
        let invalidStore = Data("This fixture is not a SQLite database.".utf8)
        try invalidStore.write(to: fixture.url, options: .withoutOverwriting)
        #expect(throws: (any Error).self) {
            _ = try SwiftDataContainer.createOnDisk(at: fixture.url)
        }
        #expect(try Data(contentsOf: fixture.url) == invalidStore)
    }

    /// Applies the finite write matrix without introducing a persistence seam or fake store.
    private static func apply(
        _ mutation: Mutation,
        to container: SwiftDataContainer,
        original: AnimaEpisodicRecordSnapshot
    ) async throws {
        switch mutation {
        case .insert:
            try await container.insert(snapshot(contentHash: "sha256:rejected-insert"), checkUniqueHash: true)
        case .update:
            try await container.update(snapshot(id: original.id, narrative: "Rejected update"))
        case .delete:
            try await container.delete(id: original.id)
        case .clearAll:
            try await container.clearAll()
        }
    }

    private struct ForbiddenProcessRunner: ProcessRunning {
        /// Fails the proof if retrieval attempts to leave the local store for a process.
        func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
            Issue.record("Local persistence recall unexpectedly requested a process.")
            return ProcessRunResult(exitCode: 2, stdout: "", stderr: "Forbidden fixture fallback")
        }
    }

    private struct ForbiddenSemanticSearch: LadybugVectorSearching {
        /// Fails the proof if retrieval attempts semantic fallback; no network client exists.
        func search(text: String, k: Int) async -> LadybugSearchOutcome {
            Issue.record("Local persistence recall unexpectedly requested semantic fallback.")
            return LadybugSearchOutcome(hits: [], degraded: true, reason: "Forbidden fixture fallback")
        }
    }
}
