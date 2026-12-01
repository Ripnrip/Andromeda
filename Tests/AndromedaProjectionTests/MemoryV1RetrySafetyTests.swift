import AndromedaDomain
import AndromedaMemory
import Foundation
import Testing
@testable import AndromedaProjections

@Suite("MemoryV1RetrySafetyTests", .timeLimit(.minutes(1)))
struct MemoryV1RetrySafetyTests {
    /// The sink explicitly signals suspension; enqueue happens while its first write
    /// is in flight, not after an arbitrary sleep. Only the acknowledged item disappears.
    @Test func enqueueDuringDrainPreservesNewIdentity() async throws {
        let first = record()
        let second = record(id: UUID())
        let gate = RetryGate()
        let sink = SafetySink(gate: gate)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let authority = RetryAuthority([first, second])
        let runtime = runtime(queue, sink, authority)
        try await runtime.enqueue(record: first, receipt: failure(first))
        let drain = Task { try await runtime.retryPending() }
        await gate.waitUntilSuspended()
        try await runtime.enqueue(record: second, receipt: failure(second))
        await gate.release()
        let results = try await drain.value
        #expect(results.map(\.memoryID) == [first.memoryID])
        #expect(try await queue.pendingEntries().map(\.memoryRecord.memoryID) == [second.memoryID])
        #expect(await sink.calls == [first.memoryID])
    }

    /// A second runtime sharing the actor must receive busy while the first sink is
    /// suspended. This checks queue-level exclusion, not merely actor method ordering.
    @Test func concurrentDrainHasOneOwner() async throws {
        let item = record()
        let gate = RetryGate()
        let sink = SafetySink(gate: gate)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let authority = RetryAuthority([item])
        let first = runtime(queue, sink, authority)
        let second = runtime(queue, sink, authority)
        try await first.enqueue(record: item, receipt: failure(item))
        let drain = Task { try await first.retryPending() }
        await gate.waitUntilSuspended()
        await #expect(throws: DurableRetryQueueError.drainInProgress) { try await second.retryPending() }
        #expect(await second.lastDrain?.state == .busy)
        await gate.release()
        _ = try await drain.value
        #expect(await sink.calls.count == 1)
        #expect(try await queue.pendingEntries().isEmpty)
    }

    /// The returned receipt deliberately differs from the producer receipt. Retaining
    /// only a reconstructed failure or treating every returned value as success fails.
    @Test func returnedRetryableReceiptIsPreserved() async throws {
        let item = record()
        let sink = SafetySink(behavior: .retryable)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([item]))
        try await runtime.enqueue(record: item, receipt: failure(item))
        let results = try await runtime.retryPending()
        let pending = try #require(try await queue.pendingEntries().first)
        #expect(results.first?.disposition == .retryableFailure)
        #expect(pending.receipt == results.first?.newReceipt)
        #expect(pending.receipt.verification == .pending)
        #expect(pending.attempts == 1)
        #expect(pending.nextAttemptAt > pending.enqueuedAt)
    }

    /// Arbitrary thrown sink diagnostics become finite failure receipts, never strings
    /// in telemetry or receipts. Later entries may proceed while failed work remains.
    @Test func thrownSinkFailureIsFiniteAndRetained() async throws {
        let items = [record(), record(id: UUID())]
        let sink = SafetySink(behavior: .throwsMarker)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority(items))
        for item in items { try await runtime.enqueue(record: item, receipt: failure(item)) }
        let outcomes = try await runtime.retryPending()
        #expect(outcomes.count == 2)
        #expect(outcomes.allSatisfy { $0.disposition == .retryableFailure })
        let receipts = try JSONEncoder().encode(outcomes.map(\.newReceipt))
        #expect(!String(decoding: receipts, as: UTF8.self).contains("synthetic-private-diagnostic-marker"))
        #expect(try await queue.pendingEntries().count == 2)
    }

    /// A sink may itself throw CancellationError even if the caller's flag has not
    /// changed. That exact control-flow signal still stops later delivery and survives.
    @Test func sinkCancellationIsNotAnOrdinaryFailure() async throws {
        let items = [record(), record(id: UUID())]
        let sink = SafetySink(behavior: .throwsCancellation)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority(items))
        for item in items { try await runtime.enqueue(record: item, receipt: failure(item)) }
        await #expect(throws: CancellationError.self) { try await runtime.retryPending() }
        #expect(await sink.calls.count == 1)
        #expect(try await queue.pendingEntries().count == 2)
    }

    /// A committed receipt for another checksum is not authority to remove this
    /// attempt. Its reserved accounting and original failure remain available.
    @Test func mismatchedReceiptCannotAcknowledgeWork() async throws {
        let item = record()
        let sink = SafetySink(behavior: .mismatchedReceipt)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([item]))
        try await runtime.enqueue(record: item, receipt: failure(item))
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.receiptMismatch))
        #expect(try await queue.pendingEntries().first?.receipt == failure(item))
    }

    /// A sink's skipped receipt is observable but not proof that recovery committed.
    @Test func skippedReceiptRemainsPending() async throws {
        let item = record()
        let sink = SafetySink(behavior: .skipped)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([item]))
        try await runtime.enqueue(record: item, receipt: failure(item))
        #expect(try await runtime.retryPending().first?.disposition == .sinkSkipped)
        #expect(try await queue.pendingEntries().first?.receipt.status == .skipped)
    }

    /// Cancel during a continuation-controlled first write, then release it. The sink
    /// observes cancellation, the caller receives CancellationError and later work is
    /// untouched. The reserved first item and unprocessed second item both survive.
    @Test func cancellationPreservesAllUnacknowledgedWork() async throws {
        let first = record()
        let second = record(id: UUID())
        let gate = RetryGate()
        let sink = SafetySink(gate: gate)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([first, second]))
        try await runtime.enqueue(record: first, receipt: failure(first))
        try await runtime.enqueue(record: second, receipt: failure(second))
        let drain = Task { try await runtime.retryPending() }
        await gate.waitUntilSuspended()
        drain.cancel()
        await gate.release()
        await #expect(throws: CancellationError.self) { try await drain.value }
        #expect(await sink.calls == [first.memoryID])
        #expect(try await queue.pendingEntries().count == 2)
        #expect(await runtime.lastDrain?.state == .cancelled)
        // The cancelled owner released its lease, without deleting pending work.
        let lease = try await queue.beginDrain()
        await queue.endDrain(lease)
    }

    /// A pre-cancelled call must never reach resolver/sink or mutate the persisted log.
    @Test func preCancelledDrainDoesNotDeliver() async throws {
        let item = record()
        let io = RetryIOFixture()
        let queue = DurableRetryQueue(io: io)
        let gate = RetryGate()
        let sink = SafetySink()
        let runtime = runtime(queue, sink, RetryAuthority([item]))
        try await runtime.enqueue(record: item, receipt: failure(item))
        let bytes = io.snapshot()
        let task = Task {
            await gate.pause()
            return try await runtime.retryPending()
        }
        await gate.waitUntilSuspended()
        task.cancel()
        await gate.release()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(io.snapshot() == bytes)
        #expect(await sink.calls.isEmpty)
    }

    /// A one-item batch commits one identity and leaves the rest untouched, with a
    /// count/category summary distinguishing a bounded pass from a complete drain.
    @Test func batchBudgetIsFinite() async throws {
        let items = [record(), record(id: UUID()), record(id: UUID())]
        let sink = SafetySink()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority(items), policy: .init(batchSize: 1))
        for item in items { try await runtime.enqueue(record: item, receipt: failure(item)) }
        #expect(try await runtime.retryPending().count == 1)
        #expect(try await queue.pendingEntries().count == 2)
        #expect(await sink.calls.count == 1)
        #expect(await runtime.lastDrain?.state == .batchLimited)
    }

    /// A permanently blocked first item must not prevent the next bounded pass from
    /// considering another identity. The cursor is scheduling state, not a success ledger.
    @Test func blockedPrefixDoesNotStarveLaterWork() async throws {
        let first = record(privacy: .private)
        let second = record(id: UUID())
        let sink = SafetySink()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([first, second]), policy: .init(batchSize: 1))
        try await runtime.enqueue(record: first, receipt: failure(first))
        try await runtime.enqueue(record: second, receipt: failure(second))
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.privacyRestricted))
        #expect(try await runtime.retryPending().first?.disposition == .committed)
        #expect(await sink.calls == [second.memoryID])
        #expect(try await queue.pendingEntries().map(\.memoryRecord.memoryID) == [first.memoryID])
    }

    /// Advancing the injected monotonic clock exhausts the budget before resolver or
    /// sink execution. No wall-clock delay, network fixture or deadline sleep is used.
    @Test func expiredDeadlinePreservesUnprocessedEntries() async throws {
        let item = record()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let clock = RetryClock(uptimes: [0, 31])
        let sink = SafetySink()
        let runtime = ProjectionRuntime(
            sinks: [sink], queue: queue, currentRecord: { _ in item },
            now: { Self.instant }, uptime: { clock.uptime() }
        )
        try await runtime.enqueue(record: item, receipt: failure(item))
        #expect(try await runtime.retryPending().isEmpty)
        #expect(await runtime.lastDrain?.state == .deadlineReached)
        #expect(try await queue.pendingEntries().first?.attempts == 0)
        #expect(await sink.calls.isEmpty)
    }

    /// Backoff prevents immediate replay; after injected time advances, the persisted
    /// attempt budget blocks permanently without wiping or dead-lettering the item.
    @Test func attemptAndBackoffBudgetsSurviveReopen() async throws {
        let item = record()
        let io = RetryIOFixture()
        let clock = RetryClock()
        let sink = SafetySink(behavior: .retryable)
        let authority = RetryAuthority([item])
        let queue = DurableRetryQueue(io: io)
        let runtime = ProjectionRuntime(
            sinks: [sink], queue: queue, currentRecord: { await authority.lookup($0) },
            policy: .init(maximumAttempts: 2), now: { clock.date() }, uptime: { 0 }
        )
        try await runtime.enqueue(record: item, receipt: failure(item))
        _ = try await runtime.retryPending()
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.backoff))
        clock.advance(60)
        _ = try await runtime.retryPending()
        let reopened = DurableRetryQueue(io: io)
        let restarted = self.runtime(reopened, sink, authority, policy: .init(maximumAttempts: 2))
        #expect(try await restarted.retryPending().first?.disposition == .blocked(.attemptsExhausted))
        #expect(await sink.calls.count == 2)
        #expect(try await reopened.pendingEntries().count == 1)
    }

    /// The v1 date strategy stores whole seconds. Reserve a fractional due time and
    /// reopen the actual encoded log to ensure persistence never shortens the delay.
    @Test func reopenedBackoffNeverRoundsEarlier() async throws {
        let item = record()
        let io = RetryIOFixture()
        let queue = DurableRetryQueue(io: io)
        try await queue.enqueue(.init(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant))
        let entry = try #require(try await queue.pendingEntries().first)
        let requested = Self.instant.addingTimeInterval(5.25)
        let reserved = try await queue.reserveAttempt(entry, nextAttemptAt: requested)
        let restored = try #require(try await DurableRetryQueue(io: io).pendingEntries().first)
        #expect(reserved.nextAttemptAt >= requested)
        #expect(restored.nextAttemptAt == reserved.nextAttemptAt)
    }

    /// Invalid integer and floating point budgets fail before any sink or queue I/O.
    @Test func invalidBudgetsFailClosed() async throws {
        let policies: [ProjectionRetryPolicy] = [
            .init(maximumAttempts: 0), .init(maximumAttempts: Int.max),
            .init(batchSize: -1), .init(batchSize: Int.max),
            .init(deadlineSeconds: .infinity), .init(deadlineSeconds: .nan),
            .init(initialBackoffSeconds: 0), .init(initialBackoffSeconds: 0.5),
            .init(maximumBackoffSeconds: .infinity)
        ]
        for policy in policies {
            let io = RetryIOFixture()
            let runtime = ProjectionRuntime(sinks: [], queue: DurableRetryQueue(io: io), policy: policy)
            await #expect(throws: ProjectionRetryError.invalidPolicy) { try await runtime.retryPending() }
            #expect(io.barriers == 0)
        }
    }

    /// No implicit resolver is allowed to reinterpret the queued project label as
    /// enduring consent. The default constructor remains usable but export is blocked.
    @Test func missingCurrentAuthorityFailsClosed() async throws {
        let item = record()
        let sink = SafetySink()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = ProjectionRuntime(sinks: [sink], queue: queue, now: { Self.instant })
        try await runtime.enqueue(record: item, receipt: failure(item))
        let pass = try await runtime.retryPendingPass()
        #expect(pass.outcomes.first?.disposition == .blocked(.currentPolicyUnavailable))
        #expect(pass.summary.considered == 1)
        #expect(pass.summary.attempted == 0)
        #expect(pass.summary.committed == 0)
        #expect(pass.summary.retained == 1)
        #expect(await sink.calls.isEmpty)
        #expect(try await queue.pendingEntries().count == 1)
    }

    /// A resolver returns current canonical policy, not the old queued payload. Same
    /// checksum/event but newly private data cannot pass even an always-accepting sink.
    @Test func currentPrivacyRevocationBlocksQueuedExport() async throws {
        let old = record()
        let current = record(privacy: .private)
        let sink = SafetySink()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let runtime = runtime(queue, sink, RetryAuthority([current]))
        try await runtime.enqueue(record: old, receipt: failure(old))
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.privacyRestricted))
        #expect(await sink.calls.isEmpty)
        #expect(try await queue.pendingEntries().first?.attempts == 0)
    }

    /// Both acceptance and canonical binding are independently rechecked. A newer
    /// checksum must not silently replace an old retry intent's meaning or identity.
    @Test func acceptanceAndCanonicalBindingAreRechecked() async throws {
        let item = record()
        let sink = SafetySink(accepting: false)
        let queue = DurableRetryQueue(io: RetryIOFixture())
        let authority = RetryAuthority([item])
        let runtime = runtime(queue, sink, authority)
        try await runtime.enqueue(record: item, receipt: failure(item))
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.sinkRejected))
        await authority.set(record(checksum: "sha256:changed-fixture"))
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.currentRecordChanged))
        await authority.remove(item.memoryID)
        #expect(try await runtime.retryPending().first?.disposition == .blocked(.currentRecordUnavailable))
        #expect(await sink.calls.isEmpty)
    }

    /// Direct vector write must reject the entire local-only floor before even asking
    /// for an embedding or touching transport. Every credential value is synthetic.
    @Test func directVectorWriteEnforcesPrivacyFloorWithoutNetwork() async throws {
        let projection = QdrantProjection(
            baseURL: URL(string: "https://example.invalid")!, embeddingProvider: ForbiddenEmbedding(),
            transport: { _ in Issue.record("Restricted fixture reached transport"); throw RetryFixtureError.injected }
        )
        let cases = [
            record(privacy: .private), record(privacy: .internal),
            record(privacy: .public, content: "DATABASE_PASSWORD=fixture-only"),
            record(privacy: .project, tags: ["cloak"]),
            record(privacy: .public, metadata: ["SERVICE_API_KEY": "fixture-only"])
        ]
        for item in cases {
            #expect(!projection.accepts(item))
            #expect(try await projection.write(record: item).status == .skipped)
        }
    }

    /// A retryable pending identity is synchronized exactly once, while duplicate
    /// admission explicitly performs a barrier and does not add another log entry.
    @Test func pendingReplayDeduplicatesWithAcknowledgement() async throws {
        let item = record()
        let io = RetryIOFixture()
        let queue = DurableRetryQueue(io: io)
        let entry = DurableRetryQueue.Entry(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant)
        #expect(try await queue.enqueue(entry) == .synchronized)
        let bytes = io.snapshot()
        #expect(try await queue.enqueue(entry) == .alreadyPending)
        #expect(io.snapshot() == bytes)
        #expect(io.barriers == 2)
        #expect(try await queue.pendingEntries().count == 1)
    }

    /// Simulated partial/full-write synchronization failure never produces an ack.
    /// The poisoned actor refuses more reads/writes, preserving exact uncertain bytes.
    @Test(arguments: [RetryIOFixture.Failure.partial, .afterWrite])
    fileprivate func ambiguousPersistencePoisonsWithoutRepair(_ mode: RetryIOFixture.Failure) async throws {
        let item = record()
        let io = RetryIOFixture(failure: mode)
        let queue = DurableRetryQueue(io: io)
        let entry = DurableRetryQueue.Entry(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant)
        await #expect(throws: DurableRetryQueueError.persistenceAmbiguous) { try await queue.enqueue(entry) }
        let bytes = io.snapshot()
        #expect(!bytes.isEmpty)
        await #expect(throws: DurableRetryQueueError.persistenceAmbiguous) { try await queue.pendingEntries() }
        await #expect(throws: DurableRetryQueueError.persistenceAmbiguous) { try await queue.enqueue(entry) }
        #expect(io.snapshot() == bytes)
    }

    /// Known pre-write failure is retryable without poisoning and cannot manufacture
    /// a durable receipt. The next explicitly attempted admission can then synchronize.
    @Test func knownPrewriteFailureDoesNotAcknowledge() async throws {
        let item = record()
        let io = RetryIOFixture(failure: .beforeWrite)
        let queue = DurableRetryQueue(io: io)
        let entry = DurableRetryQueue.Entry(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant)
        await #expect(throws: DurableRetryQueueError.unavailable) { try await queue.enqueue(entry) }
        #expect(io.snapshot().isEmpty)
        io.setFailure(.none)
        #expect(try await queue.enqueue(entry) == .synchronized)
    }

    /// A stale revision cannot erase updated receipts; a stale admission cannot erase
    /// a newly enqueued same-key attempt (ABA). No exactly-once delivered ledger is assumed.
    @Test func staleAcknowledgementsDoNotRemoveNewWork() async throws {
        let item = record()
        let queue = DurableRetryQueue(io: RetryIOFixture())
        try await queue.enqueue(.init(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant))
        let old = try #require(try await queue.pendingEntries().first)
        let reserved = try await queue.reserveAttempt(old, nextAttemptAt: Self.instant.addingTimeInterval(5))
        await #expect(throws: DurableRetryQueueError.staleRevision) { try await queue.acknowledge(old) }
        try await queue.acknowledge(reserved)
        try await queue.enqueue(.init(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant))
        await #expect(throws: DurableRetryQueueError.staleRevision) { try await queue.acknowledge(old) }
        #expect(try await queue.pendingEntries().count == 1)
    }

    /// A typed v1 fixture has only its original three fields. Migration appends a
    /// marker/reservation/ack, preserves the full prefix and reopens with correct state.
    @Test func legacyMigrationIsExplicitAndNonDestructive() async throws {
        let item = record()
        let legacy = LegacyRetryEntry(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var bytes = try encoder.encode(legacy)
        bytes.append(0x0A)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("retry.jsonl")
        try bytes.write(to: url)
        let queue = DurableRetryQueue(fileURL: url)
        let entry = try #require(try await queue.pendingEntries().first)
        #expect(entry.attempts == 0)
        let reserved = try await queue.reserveAttempt(entry, nextAttemptAt: Self.instant.addingTimeInterval(5))
        try await queue.acknowledge(reserved)
        let migrated = try Data(contentsOf: url)
        #expect(migrated.starts(with: bytes))
        #expect(String(decoding: migrated, as: UTF8.self).contains("migrateLegacy"))
        #expect(try await DurableRetryQueue(fileURL: url).pendingEntries().isEmpty)
    }

    /// Unknown versions and torn tails block rather than skip malformed work or wipe
    /// the source. Deliberately malformed raw bytes are appropriate protocol oracles.
    @Test func malformedAndFutureLogsFailWithoutMutation() async throws {
        let future = Data("{\"version\":99}\n".utf8)
        let torn = Data("{\"version\":2".utf8)
        for (bytes, expected) in [(future, DurableRetryQueueError.unsupportedVersion), (torn, .decodingFailed)] {
            let io = RetryIOFixture(data: bytes)
            let queue = DurableRetryQueue(io: io)
            await #expect(throws: expected) { try await queue.pendingEntries() }
            #expect(io.snapshot() == bytes)
            #expect(io.barriers == 0)
        }
    }

    /// Capacity failures never append partial frames, and an oversized record cannot
    /// turn an otherwise finite queue into an unbounded payload store.
    @Test func queueCapacityBlocksWithoutDiscard() async throws {
        let item = record()
        let io = RetryIOFixture()
        let queue = DurableRetryQueue(io: io, maximumEntries: 1)
        try await queue.enqueue(.init(memoryRecord: item, receipt: failure(item), enqueuedAt: Self.instant))
        let bytes = io.snapshot()
        let extra = record(id: UUID())
        await #expect(throws: DurableRetryQueueError.capacityExceeded) {
            try await queue.enqueue(.init(memoryRecord: extra, receipt: failure(extra), enqueuedAt: Self.instant))
        }
        #expect(io.snapshot() == bytes)
        #expect(try await queue.pendingEntries().count == 1)
        let huge = record(content: String(repeating: "x", count: 300 * 1_024))
        let bounded = DurableRetryQueue(io: RetryIOFixture())
        await #expect(throws: DurableRetryQueueError.capacityExceeded) {
            try await bounded.enqueue(.init(memoryRecord: huge, receipt: failure(huge), enqueuedAt: Self.instant))
        }
    }

    private static let instant = Date(timeIntervalSince1970: 1_722_000_000)

    /// Creates only injected actors and a fixed scheduling clock; never live services.
    private func runtime(
        _ queue: DurableRetryQueue, _ sink: SafetySink, _ authority: RetryAuthority,
        policy: ProjectionRetryPolicy = .init()
    ) -> ProjectionRuntime {
        ProjectionRuntime(sinks: [sink], queue: queue, currentRecord: { await authority.lookup($0) },
                          policy: policy, now: { Self.instant }, uptime: { 0 })
    }

    /// Reuses canonical identity while selectively changing policy/content fixtures.
    private func record(
        id: UUID = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa4")!,
        privacy: PrivacyLevel = .project, content: String = "A synthetic retry fixture.",
        tags: [String] = [], metadata: [String: String] = [:], checksum: String = "sha256:retry-fixture"
    ) -> MemoryRecord {
        .init(memoryID: MemoryID(rawValue: id), eventID: EventID(rawValue: id), correlationID: id,
              scope: EventScope(projectID: ProjectID(rawValue: id)),
              source: .init(subsystem: "tests", actor: "fixture", label: "retry"), kind: .note,
              privacyLevel: privacy, summary: "Synthetic retry", content: content, tags: tags,
              metadata: metadata, relatedContext: [:], checksum: checksum, createdAt: Self.instant)
    }

    /// Producer failures deliberately use failed verification, unlike the sink's receipt.
    private func failure(_ item: MemoryRecord) -> MemoryWriteReceipt {
        .init(memoryID: item.memoryID, sinkID: "fixture.sink", schemaVersion: "fixture.v1",
              checksum: item.checksum, status: .retryableFailure, verification: .failed)
    }
}

private struct LegacyRetryEntry: Encodable {
    let memoryRecord: MemoryRecord
    let receipt: MemoryWriteReceipt
    let enqueuedAt: Date
}
private enum RetryFixtureError: Error { case injected }
private struct RetryMarkerError: LocalizedError {
    var errorDescription: String? { "synthetic-private-diagnostic-marker" }
}

private actor RetryAuthority {
    private var records: [MemoryID: MemoryRecord]
    /// Injects current canonical records; the queue snapshot is never consulted.
    init(_ records: [MemoryRecord]) { self.records = Dictionary(uniqueKeysWithValues: records.map { ($0.memoryID, $0) }) }
    /// Resolves only the explicitly supplied fixture authority.
    func lookup(_ id: MemoryID) -> MemoryRecord? { records[id] }
    /// Models policy revocation or canonical replacement during recovery.
    func set(_ record: MemoryRecord) { records[record.memoryID] = record }
    /// Models a deleted or otherwise no-longer-resolvable canonical record.
    func remove(_ id: MemoryID) { records.removeValue(forKey: id) }
}

private actor RetryGate {
    private let arrival = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let releaseSignal = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var arrived = false
    /// Signals a bounded continuation then waits for explicit release or cancellation.
    func pause() async {
        arrived = true
        arrival.continuation.yield(())
        arrival.continuation.finish()
        for await _ in releaseSignal.stream { break }
    }
    /// Establishes the race ordering without polling, sleeps, or scheduler assumptions.
    func waitUntilSuspended() async {
        if arrived { return }
        for await _ in arrival.stream { break }
    }
    /// Resumes the controlled operation and terminates its owned bounded stream.
    func release() {
        releaseSignal.continuation.yield(())
        releaseSignal.continuation.finish()
    }
}

private actor SafetySink: MemoryProjectionSink {
    enum Behavior: Sendable { case committed, retryable, skipped, throwsMarker, throwsCancellation, mismatchedReceipt }
    nonisolated let sinkID = "fixture.sink"
    nonisolated let schemaVersion = "fixture.v1"
    nonisolated let accepting: Bool
    private let behavior: Behavior
    private let gate: RetryGate?
    private(set) var calls: [MemoryID] = []
    /// Supplies deterministic acceptance and a continuation-controlled optional effect.
    init(behavior: Behavior = .committed, accepting: Bool = true, gate: RetryGate? = nil) {
        self.behavior = behavior
        self.accepting = accepting
        self.gate = gate
    }
    /// Tests acceptance independently of the shared privacy floor.
    nonisolated func accepts(_ record: MemoryRecord) -> Bool { accepting }
    /// Records invocation, optionally suspends, then preserves caller cancellation.
    func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        calls.append(record.memoryID)
        if let gate { await gate.pause() }
        try Task.checkCancellation()
        let status: MemoryWriteStatus
        switch behavior {
        case .committed: status = .committed
        case .retryable: status = .retryableFailure
        case .skipped: status = .skipped
        case .throwsMarker: throw RetryMarkerError()
        case .throwsCancellation: throw CancellationError()
        case .mismatchedReceipt:
            return .init(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
                         checksum: "sha256:mismatched-fixture", status: .committed, verification: .pending)
        }
        return .init(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
                     checksum: record.checksum, status: status, verification: .pending)
    }
}

private struct ForbiddenEmbedding: EmbeddingProvider {
    var dimension: Int { 1 }
    /// Any embedding invocation means privacy was checked too late.
    func embedding(for text: String) -> [Float] {
        Issue.record("Restricted fixture reached embedding")
        return [0]
    }
}

/// NSLock protects every mutable byte/counter/failure access; no reference escapes
/// the synchronous critical section. This macOS-14-compatible fixture cannot use Mutex.
private final class RetryIOFixture: RetryQueueFileIO, @unchecked Sendable {
    enum Failure: Sendable { case none, beforeWrite, partial, afterWrite }
    private let lock = NSLock()
    private var bytes: Data
    private var failure: Failure
    private var synchronizationCount = 0
    /// Builds an explicitly supplied synthetic log, not a filesystem default.
    init(data: Data = Data(), failure: Failure = .none) { bytes = data; self.failure = failure }
    /// Returns finite input under the same lock as appends.
    func read(maximumBytes: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard bytes.count <= maximumBytes else { throw DurableRetryQueueError.capacityExceeded }
        return bytes
    }
    /// Models known pre-write, partial-write and full-write/lost-sync acknowledgements.
    func appendAndSynchronize(_ data: Data) throws {
        lock.lock(); defer { lock.unlock() }
        switch failure {
        case .none: bytes.append(data); synchronizationCount += 1
        case .beforeWrite: throw DurableRetryQueueError.unavailable
        case .partial: bytes.append(data.prefix(max(1, data.count / 2))); throw DurableRetryQueueError.persistenceAmbiguous
        case .afterWrite: bytes.append(data); throw DurableRetryQueueError.persistenceAmbiguous
        }
    }
    /// Provides an immutable byte oracle without exposing mutable backing storage.
    func snapshot() -> Data { lock.lock(); defer { lock.unlock() }; return bytes }
    /// Changes only injected fixture behavior, never production recovery policy.
    func setFailure(_ failure: Failure) { lock.lock(); defer { lock.unlock() }; self.failure = failure }
    var barriers: Int { lock.lock(); defer { lock.unlock() }; return synchronizationCount }
}

/// All mutable clock state is held under NSLock; closures capture only this audited box.
private final class RetryClock: @unchecked Sendable {
    private let lock = NSLock()
    private var dateValue = Date(timeIntervalSince1970: 1_722_000_000)
    private var uptimes: [TimeInterval]
    /// Creates a finite scripted monotonic observation sequence.
    init(uptimes: [TimeInterval] = [0]) { self.uptimes = uptimes }
    /// Reads deterministic scheduling time.
    func date() -> Date { lock.lock(); defer { lock.unlock() }; return dateValue }
    /// Advances backoff without sleeping or changing process-global time.
    func advance(_ seconds: TimeInterval) { lock.lock(); defer { lock.unlock() }; dateValue.addTimeInterval(seconds) }
    /// Consumes scripted observations, repeating the final value when exhausted.
    func uptime() -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        if uptimes.count > 1 { return uptimes.removeFirst() }
        return uptimes.first ?? 0
    }
}
