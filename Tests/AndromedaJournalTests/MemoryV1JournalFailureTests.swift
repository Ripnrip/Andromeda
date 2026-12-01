import AndromedaDomain
import AndromedaJournal
import Foundation
import Testing
import os

@Suite("Memory v1 journal failure containment")
struct MemoryV1JournalFailureTests {
    /// Each fault mutates only a fresh scratch journal after a preloaded canonical seed. It proves
    /// that partial JSON, missing LF, failed synchronization and failed close all withhold a receipt,
    /// block old-key/new-key/replay acknowledgements, and leave the exact failed bytes untouched.
    @Test("ambiguous append blocks every acknowledgement", arguments: [
        InjectedAppendFault.partialRecord, .missingNewline, .synchronize, .close,
    ])
    func ambiguousFailureBlocksAcknowledgements(_ fault: InjectedAppendFault) async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: fault, probe: probe))
        let candidate = journalEnvelope(2)
        await #expect(throws: JournalFailure.ambiguousAppend(fault.stage)) {
            _ = try await journal.append(candidate, idempotencyKey: "pending-key")
        }
        #expect(await journal.health() == .ambiguousAppend(fault.stage))
        let failedBytes = try Data(contentsOf: scratch.file)
        #expect(failedBytes.starts(with: scratch.originalBytes))
        #expect(failedBytes.count > scratch.originalBytes.count)
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(fault.stage)) {
            _ = try await journal.append(candidate, idempotencyKey: "pending-key")
        }
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(fault.stage)) {
            _ = try await journal.append(scratch.seed.envelope, idempotencyKey: scratch.seed.idempotencyKey)
        }
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(fault.stage)) {
            _ = try await journal.append(journalEnvelope(3), idempotencyKey: "new-key")
        }
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(fault.stage)) {
            _ = try await journal.replay(after: nil)
        }
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(fault.stage)) {
            _ = try await journal.replay(after: 1)
        }
        #expect(try Data(contentsOf: scratch.file) == failedBytes)
        #expect(probe.snapshot().appends == 1)
        #expect(probe.snapshot().reads == 1)
        #expect(probe.snapshot().barriers == 1)
    }

    /// A second replay is not reconciliation. Explicit bounded recovery detects the incomplete
    /// tail, performs no write/sync, and stays poisoned on repeated attempts. Reopening rejects
    /// even a fully decodable JSON object without LF, preserving the newline-failure evidence.
    @Test("partial tails are preserved and cannot be reopened", arguments: [
        InjectedAppendFault.partialRecord, .missingNewline,
    ])
    func incompleteTailRemainsBlocked(_ fault: InjectedAppendFault) async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: fault, probe: probe))
        await #expect(throws: JournalFailure.ambiguousAppend(fault.stage)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        let failedBytes = try Data(contentsOf: scratch.file)
        for _ in 0..<2 {
            let before = probe.snapshot()
            #expect(try await journal.recoverAmbiguousAppend() == .blocked(.partialOrUnexpectedTail))
            #expect(probe.snapshot().reads == before.reads + 1)
            #expect(probe.snapshot().barriers == before.barriers)
            #expect(await journal.health() == .ambiguousAppend(fault.stage))
            #expect(try Data(contentsOf: scratch.file) == failedBytes)
        }
        #expect(throws: JournalFailure.corrupted(.unterminatedRecord)) {
            _ = try JSONLineEventJournal(fileURL: scratch.file)
        }
        #expect(try Data(contentsOf: scratch.file) == failedBytes)
    }

    /// A complete candidate may already exist after a failed barrier/close. Recovery validates the
    /// exact prior prefix and pending line, then synchronizes before publishing all loaded indices.
    /// Same-key replay retains the original candidate ID/sequence; a later new key receives 3, not 2.
    @Test("complete ambiguous line recovers canonical identity", arguments: [
        InjectedAppendFault.synchronize, .close,
    ])
    func completeTailRecoversIdentity(_ fault: InjectedAppendFault) async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: fault, probe: probe))
        let candidate = journalEnvelope(2)
        await #expect(throws: JournalFailure.ambiguousAppend(fault.stage)) {
            _ = try await journal.append(candidate, idempotencyKey: "pending-key")
        }
        let failedBytes = try Data(contentsOf: scratch.file)
        let before = probe.snapshot()
        #expect(try await journal.recoverAmbiguousAppend() == .recoveredAppend)
        #expect(probe.snapshot().reads == before.reads + 1)
        #expect(probe.snapshot().barriers == before.barriers + 1)
        #expect(try Data(contentsOf: scratch.file) == failedBytes)
        #expect(await journal.health() == .ready)
        #expect(try await journal.replay(after: nil) == [
            scratch.seed, PersistedEvent(sequenceNumber: 2, idempotencyKey: "pending-key", envelope: candidate),
        ])
        let duplicate = try await journal.append(candidate, idempotencyKey: "pending-key")
        #expect(!duplicate.inserted)
        #expect(duplicate.eventID == candidate.id)
        #expect(duplicate.sequenceNumber == 2)
        let next = try await journal.append(journalEnvelope(3), idempotencyKey: "next-key")
        #expect(next.inserted)
        #expect(next.sequenceNumber == 3)
        #expect(probe.snapshot().appends == 2)
        let idle = probe.snapshot()
        #expect(try await journal.recoverAmbiguousAppend() == .notRequired)
        #expect(probe.snapshot() == idle)
    }

    /// A write can fail before changing bytes despite being reported ambiguous. Only an explicit
    /// recovery read plus fresh barrier can establish absence; the actor never silently resets its
    /// state. The next admitted record reuses the still-unoccupied sequence without losing history.
    @Test("explicit recovery can confirm no append")
    func absentCandidateRequiresBarrier() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .noBytes, probe: probe))
        await #expect(throws: JournalFailure.ambiguousAppend(.recordWrite)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
        #expect(try await journal.recoverAmbiguousAppend() == .confirmedNoAppend)
        #expect(probe.snapshot().barriers == 2)
        #expect(try await journal.replay(after: nil) == [scratch.seed])
        let admitted = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        #expect(admitted.inserted)
        #expect(admitted.sequenceNumber == 2)
    }

    /// A recovery barrier failure must not publish a plausible complete tail. The original poison
    /// category remains observable, no canonical bytes change, and a later explicit retry can
    /// reconcile the same identity. This is a bounded operator attempt, not an automatic retry loop.
    @Test("recovery synchronization failure retains poison")
    func recoveryBarrierFailureRetainsPoison() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .synchronize, probe: probe))
        await #expect(throws: JournalFailure.ambiguousAppend(.synchronize)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        let bytes = try Data(contentsOf: scratch.file)
        probe.failNextBarrier()
        await #expect(throws: JournalFailure.io(.synchronize)) {
            _ = try await journal.recoverAmbiguousAppend()
        }
        #expect(await journal.health() == .ambiguousAppend(.synchronize))
        await #expect(throws: JournalFailure.blockedByAmbiguousAppend(.synchronize)) {
            _ = try await journal.replay(after: nil)
        }
        #expect(try Data(contentsOf: scratch.file) == bytes)
        #expect(try await journal.recoverAmbiguousAppend() == .recoveredAppend)
    }

    /// Pre-cancelled recovery must preserve both the pending identity and original poison without
    /// even beginning its bounded read. The child task cancels itself before the call, avoiding
    /// timing-dependent task scheduling or sleeps and leaving the test's own task uncancelled.
    @Test("cancelled recovery never resets poison or touches I/O")
    func cancelledRecoveryPreservesPoison() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .synchronize, probe: probe))
        await #expect(throws: JournalFailure.ambiguousAppend(.synchronize)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        let bytes = try Data(contentsOf: scratch.file)
        let before = probe.snapshot()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await journal.recoverAmbiguousAppend()
        }
        await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
        #expect(probe.snapshot() == before)
        #expect(await journal.health() == .ambiguousAppend(.synchronize))
        #expect(try Data(contentsOf: scratch.file) == bytes)
    }

    /// An abandoned owner stays poisoned even when a fresh exclusive owner validates a complete
    /// line and establishes its own barrier. This is a same-process scratch reopen, not service
    /// restart/installed acceptance or authority to have both owners continue writing.
    @Test("fresh owner synchronizes complete ambiguous bytes")
    func freshOwnerReconcilesCompleteBytes() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let abandoned = try JSONLineEventJournal(
            fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .synchronize, probe: JournalIOProbe())
        )
        let candidate = journalEnvelope(2)
        await #expect(throws: JournalFailure.ambiguousAppend(.synchronize)) {
            _ = try await abandoned.append(candidate, idempotencyKey: "pending-key")
        }
        let bytes = try Data(contentsOf: scratch.file)
        let freshProbe = JournalIOProbe()
        let fresh = try JSONLineEventJournal(
            fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .preWrite, probe: freshProbe)
        )
        #expect(freshProbe.snapshot().barriers == 1)
        #expect(try await fresh.replay(after: nil) == [
            scratch.seed, PersistedEvent(sequenceNumber: 2, idempotencyKey: "pending-key", envelope: candidate),
        ])
        #expect(try Data(contentsOf: scratch.file) == bytes)
        #expect(await abandoned.health() == .ambiguousAppend(.synchronize))
    }

    /// Deliberate scratch-only external mutations exercise the recovery validator, not a supported
    /// multi-owner writing contract. A changed prefix or extra tail must remain blocked, with no
    /// synchronization, truncation, key-index replacement or attempt to choose a winning history.
    @Test("unexpected bytes block recovery", arguments: [false, true])
    func unexpectedBytesRemainBlocked(_ changePrefix: Bool) async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .synchronize, probe: probe))
        await #expect(throws: JournalFailure.ambiguousAppend(.synchronize)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        var changed = try Data(contentsOf: scratch.file)
        if changePrefix { changed[0] = 0x5B } else { changed.append(0x78) }
        try changed.write(to: scratch.file)
        let barriers = probe.snapshot().barriers
        let reason: JournalRecoveryBlock = changePrefix ? .canonicalPrefixChanged : .partialOrUnexpectedTail
        #expect(try await journal.recoverAmbiguousAppend() == .blocked(reason))
        #expect(probe.snapshot().barriers == barriers)
        #expect(await journal.health() == .ambiguousAppend(.synchronize))
        #expect(try Data(contentsOf: scratch.file) == changed)
    }

    /// Loaded identity and the key index must agree. A new generated candidate using an existing
    /// key returns the canonical non-inserting receipt, allowing the runtime's already-proven
    /// canonical-winner intent-validation branch to run without payload-bearing conflict errors.
    @Test("loaded canonical winner preserves identity and indices")
    func loadedCanonicalWinnerIsStable() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let journal = try JSONLineEventJournal(fileURL: scratch.file)
        let duplicate = try await journal.append(journalEnvelope(9), idempotencyKey: scratch.seed.idempotencyKey)
        #expect(!duplicate.inserted)
        #expect(duplicate.eventID == scratch.seed.envelope.id)
        #expect(duplicate.sequenceNumber == scratch.seed.sequenceNumber)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
        #expect(try await journal.replay(after: nil) == [scratch.seed])
        let second = try await journal.append(journalEnvelope(2), idempotencyKey: "second-key")
        #expect(second.sequenceNumber == 2)
        let reopened = try JSONLineEventJournal(fileURL: scratch.file)
        let reopenedRecords = try await reopened.replay(after: nil)
        let currentRecords = try await journal.replay(after: nil)
        #expect(reopenedRecords == currentRecords)
    }

    /// A definite pre-write failure leaves the actor usable and the disk/index unchanged. Unlike
    /// ambiguous failures it needs no recovery call, and the second attempt receives sequence 2.
    @Test("definite pre-write failure does not poison")
    func preWriteFailureIsNotAmbiguous() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .preWrite, probe: probe))
        await #expect(throws: JournalFailure.io(.openAppend)) {
            _ = try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        #expect(await journal.health() == .ready)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
        #expect(try await journal.replay(after: nil) == [scratch.seed])
        #expect(try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key").sequenceNumber == 2)
    }

    /// Cancellation is deterministically present before the actor call, with no sleep/race. The
    /// append seam must not run. In-flight cancellation after a successful synchronized commit is
    /// separately injected and must not fabricate a failed write or invite a duplicate retry.
    @Test("cancellation distinguishes precommit from acknowledged commit")
    func cancellationBoundaries() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .cancelAfterCommit, probe: probe))
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key")
        }
        await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
        #expect(probe.snapshot().appends == 0)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
        let committed = Task { try await journal.append(journalEnvelope(2), idempotencyKey: "pending-key") }
        let receipt = try await committed.value
        #expect(receipt.inserted)
        #expect(receipt.sequenceNumber == 2)
        #expect(await journal.health() == .ready)
        #expect(try await journal.replay(after: 1).map(\.envelope.id) == [receipt.eventID])
    }

    /// All diagnostic data is synthetic. Malformed bytes, duplicate keys, sequence errors and
    /// unsupported versions must expose only finite categories, never the marker embedded in the
    /// scratch filename/key/payload or a JSONDecoder coding path/value description.
    @Test("corruption diagnostics reject synthetic payload markers", arguments: JournalDiagnosticFixture.allCases)
    func finiteCorruptionDiagnostics(_ fixture: JournalDiagnosticFixture) throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let bytes = try fixture.bytes(seed: scratch.seed)
        try bytes.write(to: scratch.file)
        do {
            _ = try JSONLineEventJournal(fileURL: scratch.file)
            Issue.record("Expected finite journal failure")
        } catch {
            #expect(error == fixture.failure)
            #expect(!String(describing: error).contains(journalDiagnosticMarker))
            #expect(!error.localizedDescription.contains(journalDiagnosticMarker))
        }
        #expect(try Data(contentsOf: scratch.file) == bytes)
    }

    /// An actual Foundation creation failure contains a synthetic path internally; the public
    /// failure must not. No permission changes, installed paths or real error payloads are needed.
    @Test("Foundation errors do not bridge raw path descriptions")
    func finiteFoundationDiagnostics() throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let impossibleChild = scratch.file.appending(path: journalDiagnosticMarker)
        do {
            _ = try JSONLineEventJournal(fileURL: impossibleChild)
            Issue.record("Expected storage preparation failure")
        } catch {
            #expect(error == .io(.prepare))
            #expect(!String(describing: error).contains(journalDiagnosticMarker))
            #expect(!error.localizedDescription.contains(journalDiagnosticMarker))
        }
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
    }

    /// Record admission is bounded and cannot partially write an oversized encoded payload. This
    /// is source-level scratch evidence only, not a power-loss or installed-store durability claim.
    @Test("oversized records never reach append I/O")
    func recordAdmissionIsBounded() async throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        let journal = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .preWrite, probe: probe))
        let large = journalEnvelope(2, detail: String(repeating: "x", count: JournalResourceLimits.maximumRecordBytes + 1))
        await #expect(throws: JournalFailure.resourceLimit(.recordBytes)) {
            _ = try await journal.append(large, idempotencyKey: "large-key")
        }
        #expect(probe.snapshot().appends == 0)
        #expect(await journal.health() == .ready)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
    }

    /// The real adapter must fail on overflow rather than return a plausible prefix. Small
    /// deterministic budgets cover the boundary without allocating a large file or probing an
    /// installed journal; the last permitted byte and EOF are distinguished by an overflow probe.
    @Test("Foundation reads are bounded and never acknowledge prefixes")
    func fileReadIsBounded() throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let fileIO = FoundationJournalFileIO()
        #expect(throws: JournalFileIOFailure.readLimitExceeded) {
            _ = try fileIO.read(at: scratch.file, maximumBytes: 32)
        }
        #expect(throws: JournalFileIOFailure.readLimitExceeded) {
            _ = try fileIO.read(at: scratch.file, maximumBytes: 0)
        }
        #expect(try fileIO.read(at: scratch.file, maximumBytes: scratch.originalBytes.count) == scratch.originalBytes)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
    }

    /// Reopening complete ambiguous bytes must establish a new barrier before returning any
    /// replayable authority. A deliberately failing injected barrier prevents construction.
    @Test("reopening complete history requires successful synchronization")
    func reopenRequiresBarrier() throws {
        let scratch = try JournalScratch()
        defer { scratch.removeOwnedFixture() }
        let probe = JournalIOProbe()
        probe.failNextBarrier()
        #expect(throws: JournalFailure.io(.synchronize)) {
            _ = try JSONLineEventJournal(fileURL: scratch.file, fileIO: FaultInjectingJournalIO(fault: .preWrite, probe: probe))
        }
        #expect(probe.snapshot().reads == 1)
        #expect(probe.snapshot().barriers == 1)
        #expect(try Data(contentsOf: scratch.file) == scratch.originalBytes)
    }
}

private let journalDiagnosticMarker = "synthetic-journal-diagnostic-marker"

/// Test-only failure plans, never production configuration or an installed journal selector.
enum InjectedAppendFault: Sendable, Equatable {
    case partialRecord, missingNewline, synchronize, close, noBytes, preWrite, cancelAfterCommit

    /// Names the deliberately failed transaction step without any payload-derived diagnostic.
    var stage: JournalAppendStage {
        switch self {
        case .partialRecord, .noBytes, .preWrite, .cancelAfterCommit: .recordWrite
        case .missingNewline: .newlineWrite
        case .synchronize: .synchronize
        case .close: .close
        }
    }
}

private struct JournalIOTrace: Sendable, Equatable {
    var appends = 0
    var reads = 0
    var barriers = 0
    var rejectNextBarrier = false
}

/// Checked Sendable reference: the system lock owns every mutable trace field. This is a bounded
/// test counter, not a detached worker, global singleton or production telemetry dependency.
private final class JournalIOProbe: Sendable {
    private let trace = OSAllocatedUnfairLock(initialState: JournalIOTrace())

    /// Counts calls so tests can prove blocked operations never touch the append seam.
    func beginAppend() -> Int { trace.withLock { $0.appends += 1; return $0.appends } }

    /// Records a bounded read attempt without retaining data or a path.
    func recordRead() { trace.withLock { $0.reads += 1 } }

    /// Consumes a single deterministic recovery-barrier failure request.
    func beginBarrier() -> Bool {
        trace.withLock {
            $0.barriers += 1
            let reject = $0.rejectNextBarrier
            $0.rejectNextBarrier = false
            return reject
        }
    }

    /// Arms a barrier failure after initialization, with no timing-dependent suspension.
    func failNextBarrier() { trace.withLock { $0.rejectNextBarrier = true } }

    /// Copies counters under the same lock used by every mutation.
    func snapshot() -> JournalIOTrace { trace.withLock { $0 } }
}

/// Only the first append is faulted; later attempts use the real synchronized adapter. Each
/// instance is attached to one scratch URL by the caller, and retains no mutable file handle.
private struct FaultInjectingJournalIO: JournalFileIO {
    let fault: InjectedAppendFault
    let probe: JournalIOProbe
    private let base = FoundationJournalFileIO()

    /// Binds an immutable fault plan and checked synchronized counters to this fixture adapter.
    init(fault: InjectedAppendFault, probe: JournalIOProbe) {
        self.fault = fault
        self.probe = probe
    }

    /// Prepares only the test-supplied scratch URL through the real non-truncating adapter.
    func prepare(at fileURL: URL) throws(JournalFileIOFailure) { try base.prepare(at: fileURL) }

    /// Counts the call and delegates the actual bounded read, never returning a fabricated cache.
    func read(at fileURL: URL, maximumBytes: Int) throws(JournalFileIOFailure) -> Data {
        probe.recordRead()
        return try base.read(at: fileURL, maximumBytes: maximumBytes)
    }

    /// Writes exact controlled prefix/full-line bytes and throws at the selected step. Real fixture
    /// I/O failures are also finite; the fixture never forwards an NSError or localizedDescription.
    func appendLine(_ record: Data, at fileURL: URL) throws(JournalFileIOFailure) {
        let attempt = probe.beginAppend()
        if attempt > 1 { try base.appendLine(record, at: fileURL); return }
        if fault == .preWrite { throw .unavailable(.openAppend) }
        if fault == .cancelAfterCommit {
            try base.appendLine(record, at: fileURL)
            withUnsafeCurrentTask { $0?.cancel() }
            return
        }
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            switch fault {
            case .partialRecord: try handle.write(contentsOf: record.prefix(17))
            case .missingNewline: try handle.write(contentsOf: record)
            case .synchronize, .close:
                try handle.write(contentsOf: record)
                try handle.write(contentsOf: Data([0x0A]))
                if fault == .close { try handle.synchronize() }
            case .noBytes: break
            case .preWrite, .cancelAfterCommit: break
            }
        } catch {
            throw .ambiguousAppend(fault.stage)
        }
        throw .ambiguousAppend(fault.stage)
    }

    /// A counter-controlled failure proves recovery does not publish indices before its barrier.
    func synchronize(at fileURL: URL) throws(JournalFileIOFailure) {
        if probe.beginBarrier() { throw .unavailable(.synchronize) }
        try base.synchronize(at: fileURL)
    }
}

/// Owns exactly one newly allocated temporary directory. Cleanup never selects a default/live URL.
private struct JournalScratch {
    let directory: URL
    let file: URL
    let seed: PersistedEvent
    let originalBytes: Data

    /// Creates an independent valid seed oracle with typed Codable, not the code under test.
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "journal-fixture-\(UUID().uuidString)")
        file = directory.appending(path: "\(journalDiagnosticMarker).jsonl")
        seed = PersistedEvent(sequenceNumber: 1, idempotencyKey: IdempotencyKey(rawValue: journalDiagnosticMarker), envelope: journalEnvelope(1))
        originalBytes = try journalLine(seed)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try originalBytes.write(to: file)
    }

    /// Removes only this fixture's UUID-scoped directory; no product cleanup behavior is exercised.
    func removeOwnedFixture() { try? FileManager.default.removeItem(at: directory) }
}

/// Produces deterministic IDs, timestamps, provenance and full scope to detect identity loss.
private func journalEnvelope(_ index: Int, detail: String = journalDiagnosticMarker) -> EventEnvelope<CanonicalEventPayload> {
    let identity = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
    return EventEnvelope(
        id: EventID(rawValue: identity), correlationID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        occurredAt: Date(timeIntervalSince1970: 1_720_000_000),
        source: EventSource(subsystem: "tests", actor: "journal", scope: EventScope(
            projectID: ProjectID(rawValue: identity), memoryID: MemoryID(rawValue: identity),
            repositoryID: RepositoryID(rawValue: identity), sessionID: SessionID(rawValue: identity),
            checkpointID: CheckpointID(rawValue: identity), leaseID: LeaseID(rawValue: identity),
            environmentID: EnvironmentID(rawValue: identity), userID: UserID(rawValue: identity),
            teamID: TeamID(rawValue: identity), organizationID: OrganizationID(rawValue: identity)
        )),
        payload: .runtimeHeartbeat(RuntimeHeartbeatPayload(detail: detail))
    )
}

/// Encodes valid independent fixture bytes with the existing JSONL persisted record schema.
private func journalLine(_ record: PersistedEvent) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var bytes = try encoder.encode(record)
    bytes.append(0x0A)
    return bytes
}

enum JournalDiagnosticFixture: Sendable, CaseIterable {
    case malformed, invalidUTF8, unterminated, duplicateKey, sequenceGap, unsupportedSchema

    /// Maps intentionally invalid fixture bytes to the closed expected failure category.
    var failure: JournalFailure {
        switch self {
        case .malformed: .corrupted(.malformedRecord)
        case .invalidUTF8: .corrupted(.invalidUTF8)
        case .unterminated: .corrupted(.unterminatedRecord)
        case .duplicateKey: .corrupted(.duplicateIdempotencyKey)
        case .sequenceGap: .corrupted(.sequenceMismatch)
        case .unsupportedSchema: .unsupportedSchemaVersion
        }
    }

    /// Uses typed encoders for valid records; only malformed/UTF-8/framing cases use raw bytes.
    func bytes(seed: PersistedEvent) throws -> Data {
        switch self {
        case .malformed: return Data("{\(journalDiagnosticMarker)\n".utf8)
        case .invalidUTF8: return Data([0xFF, 0x0A])
        case .unterminated: return Data(try journalLine(seed).dropLast())
        case .duplicateKey:
            return try journalLine(seed) + journalLine(PersistedEvent(
                sequenceNumber: 2, idempotencyKey: seed.idempotencyKey, envelope: journalEnvelope(2)
            ))
        case .sequenceGap:
            return try journalLine(seed) + journalLine(PersistedEvent(
                sequenceNumber: 7, idempotencyKey: "next-key", envelope: journalEnvelope(2)
            ))
        case .unsupportedSchema:
            let original = seed.envelope
            let unsupported = EventEnvelope(
                id: original.id, correlationID: original.correlationID, occurredAt: original.occurredAt,
                source: original.source, payload: original.payload, schemaVersion: 99
            )
            return try journalLine(PersistedEvent(sequenceNumber: 1, idempotencyKey: seed.idempotencyKey, envelope: unsupported))
        }
    }
}
