import AndromedaDomain
import AndromedaJournal
import AndromedaMemory
import Foundation
import Testing

@Suite("AndromedaMemory.MemoryV1Replay")
struct MemoryV1ReplayTests {
    /// A rejected append or lost acknowledgement must not reach derived stores.
    /// Retrying creates or reloads exactly one durable fact. A lost acknowledgement
    /// is injected only after the concrete journal successfully finished its append;
    /// this does not simulate partial filesystem writes inside that implementation.
    @Test("failed append and lost acknowledgement can be retried", arguments: [
        ReplayFaultStep.fail, .failAfterCommit,
    ])
    func failedAppendThenRetry(step: ReplayFaultStep) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let journal = ReplayFaultJournal(base: fixture.journal, appendSteps: [step])
        let sink = ReplaySink()
        let queue = ReplayQueue()
        let runtime = fixture.runtime(journal: journal, sinks: [sink], queue: queue)

        await #expect(throws: ReplayFixtureError.injected) {
            _ = try await runtime.remember(replayIntent())
        }
        let persistedBeforeRetry = try await fixture.journal.replay(after: nil)
        #expect(persistedBeforeRetry.count == (step == .failAfterCommit ? 1 : 0))
        #expect(await fixture.store.upsertAttempts == 0)
        #expect(await sink.records.isEmpty)
        #expect(await queue.records.isEmpty)

        let result = try await runtime.remember(replayIntent())
        let events = try await fixture.journal.replay(after: nil)
        #expect(events.count == 1)
        #expect(events.first?.envelope.id == result.eventID)
        if step == .failAfterCommit { #expect(persistedBeforeRetry.first?.envelope.id == result.eventID) }
        #expect(try await fixture.store.recordCount() == 1)
        #expect(await sink.records.count == 1)
    }

    /// Reopening both concrete disk adapters, rather than merely constructing a
    /// second actor over a shared cache, is the restart oracle for canonical IDs.
    @Test("failed operational persistence recovers canonical identity after disk reopen")
    func failedPersistenceThenDiskReopen() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        await fixture.store.setUpsertSteps([.fail])
        let first = try await fixture.runtime().remember(replayIntent())
        #expect(first.retryStatus == .pending)
        #expect(first.verificationStatus == .failed)
        #expect(try await fixture.store.recordCount() == 0)
        #expect(!first.warnings.joined().contains(ReplayFixtureError.sensitiveDetail))

        let reopenedJournal = try JSONLineEventJournal(fileURL: fixture.journalURL)
        let reopenedStore = try SQLiteMemoryOperationalStore(databaseURL: fixture.storeURL)
        let sink = ReplaySink()
        let restarted = fixture.runtime(journal: reopenedJournal, store: reopenedStore, sinks: [sink])
        let recovered = try await restarted.remember(replayIntent())
        #expect(recovered.memoryID == first.memoryID)
        #expect(recovered.eventID == first.eventID)
        #expect(recovered.correlationID == first.correlationID)
        #expect(recovered.retryStatus == .none)
        #expect(try await reopenedJournal.replay(after: nil).count == 1)
        #expect(try await reopenedStore.recordCount() == 1)
        #expect(await sink.records.first?.memoryID == first.memoryID)
    }

    /// A second persistence failure during idempotent replay must remain a
    /// failed materialization response, not bypass the append-first contract or
    /// escape through a different replay-only error path.
    @Test("repeated operational failure remains observable on canonical replay")
    func repeatedPersistenceFailure() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        await fixture.store.setUpsertSteps([.fail, .fail, .succeed])
        let runtime = fixture.runtime()
        let first = try await runtime.remember(replayIntent())
        let second = try await runtime.remember(replayIntent())
        let recovered = try await runtime.remember(replayIntent())
        #expect(first.eventID == second.eventID)
        #expect(second.eventID == recovered.eventID)
        #expect(first.retryStatus == .pending)
        #expect(second.retryStatus == .pending)
        #expect(second.verificationStatus == .failed)
        #expect(recovered.retryStatus == .none)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
        #expect(try await fixture.store.recordCount() == 1)
    }

    /// Both thrown failures and typed failure receipts need enqueueing. A retry
    /// redrives the same canonical record once, without appending another event.
    /// The queue here is only an acknowledgement spy, not a durability proof.
    @Test("canonical replay repairs thrown and receipt-reported projection failures", arguments: [
        ReplayProjectionStep.fail, .retryableReceipt,
    ])
    func replayRepairsProjectionFailure(step: ReplayProjectionStep) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let sink = ReplaySink(steps: [step, .succeed])
        let queue = ReplayQueue()
        let runtime = fixture.runtime(sinks: [sink], queue: queue)
        let first = try await runtime.remember(replayIntent())
        let second = try await runtime.remember(replayIntent())

        #expect(first.retryStatus == .pending)
        #expect(first.verificationStatus == .failed)
        #expect(second.retryStatus == .none)
        #expect(first.memoryID == second.memoryID)
        #expect(first.eventID == second.eventID)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
        let attempts = await sink.records
        #expect(attempts.count == 2)
        #expect(attempts.first == attempts.last)
        #expect(await queue.records == Array(attempts.prefix(1)))
        #expect(!first.warnings.joined().contains(ReplayFixtureError.sensitiveDetail))
    }

    /// A failed or absent queue cannot be reported as successful durable retry
    /// persistence. The response retains a failed receipt and an actionable warning.
    @Test("missing or failed retry persistence is visible without error payloads", arguments: [false, true])
    func retryPersistenceFailureIsVisible(queueIsMissing: Bool) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let sink = ReplaySink(steps: [.fail])
        let queue = ReplayQueue(steps: [.fail])
        let configuredQueue: (any MemoryProjectionRetryQueue)? = queueIsMissing ? nil : queue
        let response = try await fixture.runtime(sinks: [sink], queue: configuredQueue).remember(replayIntent())

        #expect(response.retryStatus == .pending)
        #expect(response.verificationStatus == .failed)
        #expect(response.warnings.contains { $0.contains("canonical replay is required") })
        #expect(!response.warnings.joined().contains(ReplayFixtureError.sensitiveDetail))
        #expect(await queue.records.isEmpty)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
        #expect(try await fixture.store.recordCount() == 1)
    }

    /// Every persisted intent field participates in conflict detection, including
    /// provenance label, normalized tags/metadata and related context. Rejection
    /// happens before any additional upsert or projection attempt.
    @Test("same key rejects every changed persisted intent field", arguments: ReplayIntentChange.allCases)
    func sameKeyConflicts(change: ReplayIntentChange) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let sink = ReplaySink()
        let runtime = fixture.runtime(sinks: [sink])
        _ = try await runtime.remember(replayIntent())

        await #expect(throws: AndromedaRuntimeError.invalidRuntimeRequest(
            "Idempotency key was reused with a different memory intent."
        )) {
            _ = try await runtime.remember(replayIntent(change: change))
        }
        #expect(try await fixture.journal.replay(after: nil).count == 1)
        #expect(await fixture.store.upsertAttempts == 1)
        #expect(await sink.records.count == 1)
    }

    /// Intent comparison uses the existing classifier's normalization, not raw
    /// input equality or a rewritten historical checksum format.
    @Test("normalization-equivalent replay preserves persisted checksum and identity")
    func normalizedReplay() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let sink = ReplaySink()
        let runtime = fixture.runtime(sinks: [sink])
        let first = try await runtime.remember(replayIntent())
        let normalized = RememberIntent(
            scope: replayIntent().scope,
            source: replayIntent().source,
            content: "Canonical replay fixture.",
            kind: .decision,
            privacyLevel: .project,
            tags: ["replay"],
            metadata: ["owner": "fixture"],
            idempotencyKey: replayIntent().idempotencyKey,
            relatedContext: ["symbols": ["Example"]]
        )
        let second = try await runtime.remember(normalized)
        #expect(first.memoryID == second.memoryID)
        #expect(first.eventID == second.eventID)
        let attempts = await sink.records
        #expect(attempts.count == 2)
        #expect(attempts.first?.checksum == attempts.last?.checksum)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
    }

    /// Hidden initial snapshots deterministically force both calls through the
    /// append boundary. The real journal, not scheduling luck or an actor cache,
    /// arbitrates one key. There are no sleeps, polling loops or live services.
    @Test("concurrent same-key remembers converge through journal arbitration")
    func concurrentSameKey() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let journal = ReplayFaultJournal(base: fixture.journal, hiddenSnapshots: 2)
        let runtime = fixture.runtime(journal: journal)
        let responses = try await withThrowingTaskGroup(of: MemoryRememberResponse.self) { group in
            group.addTask { try await runtime.remember(replayIntent()) }
            group.addTask { try await runtime.remember(replayIntent()) }
            var values: [MemoryRememberResponse] = []
            for try await response in group { values.append(response) }
            return values
        }
        #expect(responses.count == 2)
        #expect(responses.first?.memoryID == responses.last?.memoryID)
        #expect(responses.first?.eventID == responses.last?.eventID)
        #expect(await journal.appendAttempts == 2)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
        #expect(try await fixture.store.recordCount() == 1)
    }

    /// Both legal duplicate-append outcomes must reload and validate the winner,
    /// rather than materializing a fresh candidate or accepting a changed intent.
    @Test("append-race outcomes reload canonical identity and reject conflicts", arguments: [false, true])
    func appendRaceValidatesWinner(returnDuplicateReceipt: Bool) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let original = try await fixture.runtime().remember(replayIntent())
        let journal = ReplayFaultJournal(
            base: fixture.journal,
            hiddenSnapshots: 1,
            returnDuplicateReceipt: returnDuplicateReceipt
        )
        let sink = ReplaySink()
        let runtime = fixture.runtime(journal: journal, sinks: [sink], identityOffset: 60)
        let replayed = try await runtime.remember(replayIntent())
        #expect(replayed.memoryID == original.memoryID)
        #expect(replayed.eventID == original.eventID)
        #expect(await sink.records.first?.memoryID == original.memoryID)

        let conflictingJournal = ReplayFaultJournal(
            base: fixture.journal,
            hiddenSnapshots: 1,
            returnDuplicateReceipt: returnDuplicateReceipt
        )
        let conflictingRuntime = fixture.runtime(journal: conflictingJournal, sinks: [sink], identityOffset: 120)
        await #expect(throws: AndromedaRuntimeError.self) {
            _ = try await conflictingRuntime.remember(replayIntent(change: .metadata))
        }
        #expect(await sink.records.count == 1)
        #expect(try await fixture.journal.replay(after: nil).count == 1)
    }

    /// Cancelling before entry cannot accidentally accept a new canonical fact.
    /// The child cancels itself so the test runner's task remains usable.
    @Test("pre-cancelled remember performs no journal or store operations")
    func preCancelledRemember() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let journal = ReplayFaultJournal(base: fixture.journal)
        let runtime = fixture.runtime(journal: journal)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runtime.remember(replayIntent())
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await journal.replayAttempts == 0)
        #expect(await journal.appendAttempts == 0)
        #expect(await fixture.store.upsertAttempts == 0)
    }

    /// Inject cancellation at each post-append boundary. No later sink is driven,
    /// no cancellation is downgraded to a retry receipt, and reopening the actual
    /// journal still permits an explicit same-key repair with the original IDs.
    @Test("post-append cancellation stops fanout and remains recoverable", arguments: ReplayCancellationPoint.allCases)
    func cancellationAfterAppend(point: ReplayCancellationPoint) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let journal = ReplayFaultJournal(
            base: fixture.journal,
            appendSteps: point == .append ? [.cancelAfterCommit] : []
        )
        if point == .store { await fixture.store.setUpsertSteps([.cancel]) }
        let sink = ReplaySink(steps: point == .projection ? [.cancel] : point == .queue ? [.fail] : [])
        let laterSink = ReplaySink(sinkID: "fixture.projection.later")
        let queue = ReplayQueue(steps: point == .queue ? [.cancel] : [])
        let runtime = fixture.runtime(journal: journal, sinks: [sink, laterSink], queue: queue)
        let task = Task { try await runtime.remember(replayIntent()) }
        await #expect(throws: CancellationError.self) { _ = try await task.value }

        #expect(await laterSink.records.isEmpty)
        #expect(await queue.records.isEmpty)
        if point == .append { #expect(await fixture.store.upsertAttempts == 0) }
        if point == .append || point == .store { #expect(await sink.records.isEmpty) }
        let reopenedJournal = try JSONLineEventJournal(fileURL: fixture.journalURL)
        let canonical = try #require(try await reopenedJournal.replay(after: nil).first)
        let recovered = try await fixture.runtime(journal: reopenedJournal, sinks: [sink]).remember(replayIntent())
        #expect(recovered.eventID == canonical.envelope.id)
        #expect(recovered.correlationID == canonical.envelope.correlationID)
        #expect(try await reopenedJournal.replay(after: nil).count == 1)
        #expect(try await fixture.store.recordCount() == 1)
    }

    /// The previous reset-before-read ordering destroyed useful state even when
    /// journal reading failed. Recovery must leave all preexisting rows intact.
    @Test("failed journal read cannot clear operational state")
    func rebuildReadFailureIsNonDestructive() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let original = try await fixture.runtime().remember(replayIntent())
        let journal = ReplayFaultJournal(base: fixture.journal, replaySteps: [.fail])
        await #expect(throws: ReplayFixtureError.injected) {
            _ = try await fixture.runtime(journal: journal).rebuildOperationalStoreFromJournal()
        }
        #expect(await fixture.store.resetAttempts == 0)
        #expect(try await fixture.store.record(for: original.memoryID) != nil)
    }

    /// A replay may partially upsert before failure/cancellation, but must not
    /// first erase rows it has not reached. A later pass resumes idempotently.
    @Test("interrupted rebuild preserves useful rows and can resume", arguments: [ReplayFaultStep.fail, .cancel])
    func rebuildPersistenceInterruption(step: ReplayFaultStep) async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let runtime = fixture.runtime()
        _ = try await runtime.remember(replayIntent())
        _ = try await runtime.remember(replayIntent(key: "second-fixture"))
        let expected = Set(try await fixture.store.fetchAll().map(\.memoryID))
        await fixture.store.setUpsertSteps([.succeed, step])

        if step == .cancel {
            await #expect(throws: CancellationError.self) { _ = try await runtime.rebuildOperationalStoreFromJournal() }
        } else {
            await #expect(throws: ReplayFixtureError.injected) { _ = try await runtime.rebuildOperationalStoreFromJournal() }
        }
        #expect(await fixture.store.resetAttempts == 0)
        #expect(Set(try await fixture.store.fetchAll().map(\.memoryID)) == expected)
        #expect(try await runtime.rebuildOperationalStoreFromJournal() == 2)
        #expect(Set(try await fixture.store.fetchAll().map(\.memoryID)) == expected)
    }

    /// A pre-cancelled recovery pass must not even read or clear the store.
    @Test("pre-cancelled rebuild leaves persisted state untouched")
    func preCancelledRebuild() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        _ = try await fixture.runtime().remember(replayIntent())
        let journal = ReplayFaultJournal(base: fixture.journal)
        let runtime = fixture.runtime(journal: journal)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runtime.rebuildOperationalStoreFromJournal()
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await journal.replayAttempts == 0)
        #expect(await fixture.store.resetAttempts == 0)
        #expect(try await fixture.store.recordCount() == 1)
    }

    /// Unknown historical privacy strings must fail closed during reconstruction.
    /// This typed fixture changes no durable schema and never reaches an external sink.
    @Test("unknown journal privacy reconstructs as private")
    func unknownPrivacyFailsClosed() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let intent = replayIntent()
        let payload = MemoryRememberedPayload(
            memoryID: MemoryID(rawValue: replayUUID(10)),
            scope: intent.scope,
            sourceSubsystem: intent.source.subsystem,
            sourceActor: intent.source.actor,
            sourceLabel: intent.source.label,
            kind: intent.kind.rawValue,
            privacyLevel: "unrecognized-fixture-value",
            summary: "Fixture",
            content: intent.content,
            tags: [],
            metadata: [:],
            relatedContext: [:],
            checksum: "sha256:fixture",
            createdAt: replayDate
        )
        _ = try await fixture.journal.append(
            EventEnvelope(
                id: EventID(rawValue: replayUUID(11)),
                correlationID: replayUUID(12),
                occurredAt: replayDate,
                source: EventSource(subsystem: intent.source.subsystem, actor: intent.source.actor, scope: intent.scope),
                payload: CanonicalEventPayload.memoryRemembered(payload)
            ),
            idempotencyKey: intent.idempotencyKey
        )
        #expect(try await fixture.runtime().rebuildOperationalStoreFromJournal() == 1)
        #expect(try await fixture.store.record(for: payload.memoryID)?.privacyLevel == .private)
    }

    /// Journal keys are shared across event kinds. A foreign canonical event
    /// cannot be silently treated as an absent key or overwritten as memory.
    @Test("a key owned by another canonical event kind is rejected before append")
    func foreignEventKeyRejected() async throws {
        let fixture = try ReplayFixture()
        defer { fixture.removeTemporaryFiles() }
        let intent = replayIntent()
        _ = try await fixture.journal.append(
            EventEnvelope(
                id: EventID(rawValue: replayUUID(11)),
                correlationID: replayUUID(12),
                occurredAt: replayDate,
                source: EventSource(subsystem: "tests", actor: "fixture", scope: intent.scope),
                payload: CanonicalEventPayload.runtimeHeartbeat(.init(detail: "Fixture"))
            ),
            idempotencyKey: intent.idempotencyKey
        )
        let journal = ReplayFaultJournal(base: fixture.journal)
        await #expect(throws: AndromedaRuntimeError.self) {
            _ = try await fixture.runtime(journal: journal).remember(intent)
        }
        #expect(await journal.appendAttempts == 0)
        #expect(await fixture.store.upsertAttempts == 0)
    }
}

enum ReplayIntentChange: CaseIterable, Sendable {
    case content, subsystem, actor, label, kind, privacy, scope, tags, metadata, relatedContext
}

enum ReplayCancellationPoint: CaseIterable, Sendable {
    case append, store, projection, queue
}

enum ReplayProjectionStep: Equatable, Sendable {
    case succeed, fail, retryableReceipt, cancel
}

private enum ReplayFixtureError: Error, LocalizedError, Equatable, Sendable {
    case injected

    static let sensitiveDetail = "fixture-sensitive-error-payload"

    var errorDescription: String? { Self.sensitiveDetail }
}

enum ReplayFaultStep: Equatable, Sendable {
    case succeed, fail, cancel, cancelAfterCommit, failAfterCommit

    /// Injects a boundary failure before any real disk mutation happens.
    func checkBeforeCommit() throws {
        switch self {
        case .succeed, .cancelAfterCommit, .failAfterCommit: break
        case .fail: throw ReplayFixtureError.injected
        case .cancel: throw CancellationError()
        }
    }

    /// Injects acknowledgement loss or marks only the child task cancelled after real persistence.
    func finishAfterCommit() throws {
        switch self {
        case .cancelAfterCommit: withUnsafeCurrentTask { $0?.cancel() }
        case .failAfterCommit: throw ReplayFixtureError.injected
        case .succeed, .fail, .cancel: break
        }
    }
}

private let replayDate = Date(timeIntervalSince1970: 1_722_000_000)

/// Builds predictable UUID bytes without parsing literals or relying on random identity.
private func replayUUID(_ suffix: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, suffix))
}

/// Builds one valid normalized intent or changes exactly one persisted field.
private func replayIntent(change: ReplayIntentChange? = nil, key: IdempotencyKey = "replay-fixture") -> RememberIntent {
    var scope = EventScope(projectID: ProjectID(rawValue: replayUUID(200)))
    var source = MemorySource(subsystem: "tests", actor: "fixture", label: "replay")
    var content = " Canonical replay fixture. \n"
    var kind = MemoryKind.decision
    var privacy = PrivacyLevel.project
    var tags = [" Replay ", "replay"]
    var metadata = [" owner ": " fixture "]
    var relatedContext = ["symbols": ["Example"]]
    switch change {
    case .content: content = "Changed content."
    case .subsystem: source = MemorySource(subsystem: "different", actor: source.actor, label: source.label)
    case .actor: source = MemorySource(subsystem: source.subsystem, actor: "different", label: source.label)
    case .label: source = MemorySource(subsystem: source.subsystem, actor: source.actor, label: "different")
    case .kind: kind = .workflow
    case .privacy: privacy = .private
    case .scope: scope = EventScope(projectID: ProjectID(rawValue: replayUUID(201)))
    case .tags: tags = ["different"]
    case .metadata: metadata = ["owner": "different"]
    case .relatedContext: relatedContext = ["symbols": ["Different"]]
    case nil: break
    }
    return RememberIntent(
        scope: scope,
        source: source,
        content: content,
        kind: kind,
        privacyLevel: privacy,
        tags: tags,
        metadata: metadata,
        idempotencyKey: key,
        relatedContext: relatedContext
    )
}

private struct ReplayFixture {
    let directory: URL
    let journalURL: URL
    let storeURL: URL
    let journal: JSONLineEventJournal
    let store: ReplayFaultStore

    /// Allocates isolated temporary storage using the existing durable adapters.
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        journalURL = directory.appending(path: "journal.jsonl")
        storeURL = directory.appending(path: "operational.sqlite3")
        journal = try JSONLineEventJournal(fileURL: journalURL)
        store = ReplayFaultStore(base: try SQLiteMemoryOperationalStore(databaseURL: storeURL))
    }

    /// Injects only existing capability boundaries; no network or runtime configuration is consulted.
    func runtime(
        journal: (any EventJournal)? = nil,
        store: (any MemoryOperationalStore)? = nil,
        sinks: [any MemoryProjectionSink] = [],
        queue: (any MemoryProjectionRetryQueue)? = nil,
        identityOffset: UInt8 = 0
    ) -> MemoryRuntime {
        MemoryRuntime(
            journal: journal ?? self.journal,
            operationalStore: store ?? self.store,
            projectionSinks: sinks,
            retryQueue: queue,
            clock: FixedClock(date: replayDate),
            uuidProvider: DeterministicUUIDProvider(values: (1...48).map { replayUUID(identityOffset + UInt8($0)) })
        )
    }

    /// Removes only this test's temporary directory and reports any cleanup failure.
    func removeTemporaryFiles() {
        do { try FileManager.default.removeItem(at: directory) }
        catch { Issue.record("Temporary replay fixture cleanup failed.") }
    }
}

private actor ReplayFaultJournal: EventJournal {
    private let base: any EventJournal
    private var appendSteps: [ReplayFaultStep]
    private var replaySteps: [ReplayFaultStep]
    private var hiddenSnapshots: Int
    private let returnDuplicateReceipt: Bool
    private(set) var appendAttempts = 0
    private(set) var replayAttempts = 0

    /// Wraps the real journal while permitting a scripted stale snapshot or boundary failure.
    init(
        base: any EventJournal,
        appendSteps: [ReplayFaultStep] = [],
        replaySteps: [ReplayFaultStep] = [],
        hiddenSnapshots: Int = 0,
        returnDuplicateReceipt: Bool = false
    ) {
        self.base = base
        self.appendSteps = appendSteps
        self.replaySteps = replaySteps
        self.hiddenSnapshots = hiddenSnapshots
        self.returnDuplicateReceipt = returnDuplicateReceipt
    }

    /// Delegates real append durability except when simulating a legal duplicate receipt.
    func append(
        _ envelope: EventEnvelope<CanonicalEventPayload>,
        idempotencyKey: IdempotencyKey
    ) async throws -> JournalAppendReceipt {
        appendAttempts += 1
        let step = appendSteps.isEmpty ? .succeed : appendSteps.removeFirst()
        try step.checkBeforeCommit()
        if returnDuplicateReceipt,
           let existing = try await base.replay(after: nil).first(where: { $0.idempotencyKey == idempotencyKey }) {
            return JournalAppendReceipt(
                eventID: existing.envelope.id,
                sequenceNumber: existing.sequenceNumber,
                idempotencyKey: idempotencyKey,
                inserted: false
            )
        }
        let result = try await base.append(envelope, idempotencyKey: idempotencyKey)
        try step.finishAfterCommit()
        return result
    }

    /// Hides a bounded number of snapshots to force the append-arbitration branch deterministically.
    func replay(after sequenceNumber: Int64?) async throws -> [PersistedEvent] {
        replayAttempts += 1
        let step = replaySteps.isEmpty ? .succeed : replaySteps.removeFirst()
        try step.checkBeforeCommit()
        if hiddenSnapshots > 0 {
            hiddenSnapshots -= 1
            return []
        }
        return try await base.replay(after: sequenceNumber)
    }
}

private actor ReplayFaultStore: MemoryOperationalStore {
    private let base: any MemoryOperationalStore
    private var upsertSteps: [ReplayFaultStep] = []
    private(set) var upsertAttempts = 0
    private(set) var resetAttempts = 0

    /// Keeps all successful writes in the actual existing disk-backed store.
    init(base: any MemoryOperationalStore) { self.base = base }

    /// Replaces the bounded failure script after fixture seeding.
    func setUpsertSteps(_ steps: [ReplayFaultStep]) { upsertSteps = steps }

    /// Fails before persistence or delegates the unchanged canonical record.
    func upsert(_ record: MemoryRecord) async throws {
        upsertAttempts += 1
        let step = upsertSteps.isEmpty ? .succeed : upsertSteps.removeFirst()
        try step.checkBeforeCommit()
        try await base.upsert(record)
        try step.finishAfterCommit()
    }

    /// Delegates read-only hydration to the real store.
    func fetchAll() async throws -> [MemoryRecord] { try await base.fetchAll() }

    /// Delegates canonical-ID lookup to the real store.
    func record(for memoryID: MemoryID) async throws -> MemoryRecord? { try await base.record(for: memoryID) }

    /// Records any destructive-reset regression before delegating within temporary storage.
    func reset() async throws {
        resetAttempts += 1
        try await base.reset()
    }

    /// Delegates read-only counts without hydrating or rebuilding anything.
    func recordCount() async throws -> Int { try await base.recordCount() }
}

private actor ReplaySink: MemoryProjectionSink {
    nonisolated let sinkID: String
    nonisolated let schemaVersion = "fixture.projection.v1"
    private var steps: [ReplayProjectionStep]
    private(set) var records: [MemoryRecord] = []

    /// Installs a bounded scripted sink without any backend plumbing.
    init(sinkID: String = "fixture.projection", steps: [ReplayProjectionStep] = []) {
        self.sinkID = sinkID
        self.steps = steps
    }

    /// Mirrors the existing projection privacy floor without granting external egress.
    nonisolated func accepts(_ record: MemoryRecord) -> Bool { record.privacyLevel != .private }

    /// Records canonical attempts and distinguishes throws, cancellation and typed failure receipts.
    func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        records.append(record)
        let step = steps.isEmpty ? .succeed : steps.removeFirst()
        switch step {
        case .fail: throw ReplayFixtureError.injected
        case .cancel: throw CancellationError()
        case .succeed, .retryableReceipt:
            return MemoryWriteReceipt(
                memoryID: record.memoryID,
                sinkID: sinkID,
                schemaVersion: schemaVersion,
                checksum: record.checksum,
                status: step == .retryableReceipt ? .retryableFailure : .committed,
                verification: step == .retryableReceipt ? .failed : .verified
            )
        }
    }
}

private actor ReplayQueue: MemoryProjectionRetryQueue {
    private var steps: [ReplayFaultStep]
    private(set) var records: [MemoryRecord] = []

    /// Installs an acknowledgement spy; this fixture does not claim persistence.
    init(steps: [ReplayFaultStep] = []) { self.steps = steps }

    /// Records only acknowledged entries, allowing failure and cancellation to remain distinct.
    func enqueue(record: MemoryRecord, receipt: MemoryWriteReceipt) async throws {
        let step = steps.isEmpty ? .succeed : steps.removeFirst()
        try step.checkBeforeCommit()
        records.append(record)
        try step.finishAfterCommit()
    }
}
