import Foundation
import MemoryKit
import Testing
@testable import AndromedaHomeCore

/// Model-level contracts only: injected clients or an explicitly in-memory authority; no UI or installed proof.
@Suite("Memory v1 Home client semantics")
@MainActor
struct MemoryV1HomeClientSemanticsTests {
    /// Drives parse → execute → injected store, so a correct standalone resolver cannot hide dispatch loss.
    @Test("Real Home dispatch preserves journal and dump kinds", arguments: [
        "journal", "memory.journal", " JOURNAL ",
        "session dump", "sessiondump", "session_dump", "memory.session_dump"
    ])
    func distinctWriteKinds(_ alias: String) async throws {
        let recorder = HomeClientRecorder()
        let model = AndromedaMemorySession(memoryClient: recorder.client)
        let command = try #require(AndromedaMemoryCommand.parse("\(alias.trimmingCharacters(in: .whitespaces)) fixture body"))
        await model.execute(command)
        let write = try #require(await recorder.writes().first)
        let isJournal = alias.trimmingCharacters(in: .whitespaces).lowercased().contains("journal")
        #expect(write.semantics.kind == (isJournal ? .journal : .sessionDump))
        #expect(write.semantics.provenance == (isJournal ? "memory.journal" : "memory.session_dump"))
        #expect(write.semantics.tags == (isJournal ? ["journal"] : ["journal", "session-dump"]))
        #expect(write.narrative == "fixture body")
        #expect(write.visibility == "private")
        guard case .journaled = model.lastOutcome else { Issue.record("Expected accepted journal-family write"); return }
    }

    /// Verifies the production adapter writes the agreed existing fields, not merely a fixture's typed request.
    @Test("Home capture adapter persists distinct existing-field encodings")
    func realCaptureEncoding() async throws {
        let container = try SwiftDataContainer.createInMemory()
        let capture = CaptureService(container: container, ledger: nil)
        let retrieval = RetrievalService(
            container: container, vaultURL: nil, processRunner: HomeNoProcess(), ladybugSearch: HomeNoSemantic()
        )
        let model = AndromedaMemorySession()
        model.attachMemoryServices(container: container, capture: capture, retrieval: retrieval)
        await model.execute(try #require(AndromedaMemoryCommand.parse("memory.journal fixture journal")))
        await model.execute(try #require(AndromedaMemoryCommand.parse("memory.session_dump fixture dump")))
        let rows = try await container.fetchAll()
        #expect(rows.count == 2)
        let journal = try #require(rows.first { $0.narrative == "fixture journal" })
        let dump = try #require(rows.first { $0.narrative == "fixture dump" })
        #expect(journal.provenance == "memory.journal")
        #expect(journal.tags == ["journal"])
        #expect(dump.provenance == "memory.session_dump")
        #expect(dump.tags == ["journal", "session-dump"])
        #expect(CurtainWriteKindResolver.resolve(capabilityAlias: journal.provenance) == .journal)
        #expect(CurtainWriteKindResolver.resolve(capabilityAlias: dump.provenance) == .sessionDump)
        #expect(model.appOwnedMemoryAuthority === container)
        model.shutdown()
        #expect(model.appOwnedMemoryAuthority == nil)
        #expect(!model.isReady)
        #expect(try await container.fetchAll().count == 2) // Shutdown is reference release, never cleanup.
    }

    /// Empty-body defaults use injected time and the correct capability-specific narrative/provenance.
    @Test("Empty Home journal and dump remain distinct")
    func emptyBodies() async throws {
        let recorder = HomeClientRecorder()
        let model = AndromedaMemorySession(memoryClient: recorder.client, now: { Date(timeIntervalSince1970: 0) })
        await model.execute(.journal(body: ""))
        await model.execute(.sessionDump(body: ""))
        let writes = await recorder.writes()
        try #require(writes.count == 2)
        #expect(writes[0].narrative.hasPrefix("Journal entry 1970-01-01T00:00:00Z"))
        #expect(writes[0].semantics.kind == .journal)
        #expect(writes[1].narrative.hasPrefix("Session dump 1970-01-01T00:00:00Z"))
        #expect(writes[1].semantics.kind == .sessionDump)
    }

    /// Every source is checked independently, including skipped and legacy-unreported evidence with zero hits.
    @Test("Home retains zero-hit stage evidence", arguments: [
        RecallStageStatus.completed, .skipped(.disabled), .skipped(.sufficientHotHits),
        .degraded(.vaultMissing), .degraded(.semanticUnavailable), .unreported
    ])
    func emptyRecallStatuses(_ stage: RecallStageStatus) async throws {
        for semantic in [false, true] {
            let result = homeResult(vault: semantic ? .completed : stage, semantic: semantic ? stage : .completed)
            let recorder = HomeClientRecorder(result: result)
            let model = AndromedaMemorySession(memoryClient: recorder.client)
            await model.execute(.recall(query: "fixture needle"))
            let recall = try #require(model.lastRecall)
            #expect(recall.status.vault == MemoryClientStageStatus(result.vaultStatus))
            #expect(recall.status.semantic == MemoryClientStageStatus(result.semanticStatus))
            #expect(recall.hits.isEmpty)
            guard case .empty(let message) = model.lastOutcome else { Issue.record("Expected empty presentation"); return }
            #expect(message == recall.status.emptyMessage)
            if recall.status.isDegraded { #expect(!message.contains("No memories matched")) }
            #expect(!message.contains(HomeMarkerFailure.marker))
        }
    }

    /// Nonempty hot hits must not erase semantic degradation, even when vault completed successfully.
    @Test("Home hot hits retain semantic degradation")
    func hitsPreserveStatus() async throws {
        let hit = MemoryHit(narrative: "fixture hit", source: .hotStore, score: 1)
        let recorder = HomeClientRecorder(result: homeResult(hits: [hit], vault: .completed, semantic: .degraded(.semanticUnavailable)))
        let model = AndromedaMemorySession(memoryClient: recorder.client)
        await model.execute(.recall(query: "fixture"))
        guard case .recalled(let hits, let degraded, let note) = model.lastOutcome else { Issue.record("Expected hits"); return }
        #expect(hits.count == 1)
        #expect(degraded)
        #expect(note == "Vault: completed. Semantic: degraded.")
        #expect(model.lastRecall?.status.semantic == .degraded)
    }

    /// Synthetic underlying diagnostics are rejected at both memory operation error bridges.
    @Test("Home client failures are finite")
    func finiteErrors() async {
        let client = MemoryClientSession(store: { _ in throw HomeMarkerFailure() }, recall: { _ in throw HomeMarkerFailure() })
        let model = AndromedaMemorySession(memoryClient: client)
        for command in [AndromedaMemoryCommand.store(narrative: "fixture"), .recall(query: "fixture")] {
            await model.execute(command)
            #expect(model.lastOutcome == .failed(message: "Memory operation unavailable"))
            #expect(model.lastRecall == nil)
        }
    }

    /// Pre-cancelled dispatch must not reach the write seam or convert cancellation into a storage failure.
    @Test("Home pre-cancellation performs no write")
    func preCancelledWrite() async {
        let recorder = HomeClientRecorder()
        let model = AndromedaMemorySession(memoryClient: recorder.client)
        let task = Task { @MainActor in await model.execute(.journal(body: "fixture")) }
        task.cancel()
        await task.value
        #expect(await recorder.writes().isEmpty)
        #expect(model.lastOutcome == .idle)
    }

    /// A suspended recall is released only after shutdown; awaiting the task proves its late result cannot apply.
    @Test("Home shutdown rejects a suspended old-session recall")
    func shutdownRejectsLateRecall() async {
        let gate = HomeRecallGate()
        let client = MemoryClientSession(
            store: { _ in throw MemoryClientFailure.unavailable },
            recall: { _ in await gate.response() }
        )
        let model = AndromedaMemorySession(memoryClient: client)
        let task = Task { @MainActor in await model.execute(.recall(query: "fixture")) }
        await gate.waitUntilEntered()
        model.shutdown()
        await gate.release()
        await task.value
        #expect(model.lastOutcome == .idle)
        #expect(model.lastRecall == nil)
        #expect(!model.isReady)
    }

    /// Capture and recall cancellation emitted by the service boundary remain control flow, not failure prose.
    @Test("Home service cancellation is not persistence failure")
    func serviceCancellation() async {
        let client = MemoryClientSession(store: { _ in throw CancellationError() }, recall: { _ in throw CancellationError() })
        let model = AndromedaMemorySession(memoryClient: client)
        await model.execute(.store(narrative: "fixture"))
        #expect(model.lastOutcome == .idle)
        await model.execute(.recall(query: "fixture"))
        #expect(model.lastOutcome == .idle)
        #expect(model.lastRecall == nil)
    }

    /// The same initialized capability seam handles boot without selecting an installed default store.
    @Test("Injected Home start never opens a default authority")
    func injectedStartAndEpisodicAliases() async throws {
        let recorder = HomeClientRecorder()
        let model = AndromedaMemorySession(memoryClient: recorder.client)
        await model.start()
        #expect(model.appOwnedMemoryAuthority == nil)
        for alias in ["store", "memory.store", "memory_store", "retain", "memory_retain"] {
            await model.execute(try #require(AndromedaMemoryCommand.parse("\(alias) fixture")))
        }
        #expect(await recorder.writes().allSatisfy { $0.semantics.kind == .episodic })
        #expect(await recorder.writes().count == 5)
        #expect(AndromedaMemoryCommand.parse("infer.write fixture") == nil)
        #expect(AndromedaMemoryCommand.parse("memory.session_dump_extra fixture") == nil)
    }
}

/// Produces typed stage evidence while poisoning legacy prose to prove clients never forward it.
private func homeResult(hits: [MemoryHit] = [], vault: RecallStageStatus = .completed, semantic: RecallStageStatus = .completed) -> RecallResult {
    RecallResult(hits: hits, hotHitCount: hits.count, vaultHitCount: 0, vaultDegraded: false,
                 degradationReason: HomeMarkerFailure.marker, semanticDegradationReason: HomeMarkerFailure.marker,
                 vaultStatus: vault, semanticStatus: semantic)
}

/// Serial recording capability with immutable response fixtures and no disk/network operations.
private actor HomeClientRecorder {
    private var recorded: [MemoryClientWrite] = []
    private let result: RecallResult
    /// Pins one immutable response without constructing any live optional adapter.
    init(result: RecallResult = homeResult()) { self.result = result }
    nonisolated var client: MemoryClientSession {
        MemoryClientSession(store: { request in await self.store(request) }, recall: { _ in await self.response() })
    }
    /// Records exactly what real model dispatch passes to capture.
    private func store(_ request: MemoryClientWrite) -> UUID { recorded.append(request); return UUID() }
    /// Returns only the injected outcome, with no optional live fallback.
    private func response() -> RecallResult { result }
    /// Copies requests for deterministic assertions outside actor isolation.
    func writes() -> [MemoryClientWrite] { recorded }
}

/// Two explicitly owned continuations stage shutdown-during-recall without timing assumptions or sleeps.
private actor HomeRecallGate {
    private var pending: CheckedContinuation<RecallResult, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    /// Suspends one recall until the test releases it; admission is signalled synchronously in actor isolation.
    func response() async -> RecallResult {
        await withCheckedContinuation { continuation in
            pending = continuation
            entered?.resume()
            entered = nil
        }
    }

    /// Waits for actual recall admission rather than assuming a newly created task has started.
    func waitUntilEntered() async {
        if pending != nil { return }
        await withCheckedContinuation { entered = $0 }
    }

    /// Completes the single suspended response; the test then joins the owning model task.
    func release() {
        let continuation = pending
        pending = nil
        continuation?.resume(returning: homeResult())
    }
}

private struct HomeMarkerFailure: Error, LocalizedError {
    static let marker = "synthetic-provider-diagnostic-marker"
    var errorDescription: String? { Self.marker }
}

private struct HomeNoProcess: ProcessRunning {
    /// Store-only adapter fixtures must never launch recall processes.
    func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
        Issue.record("Unexpected process request")
        throw MemoryClientFailure.unavailable
    }
}

private struct HomeNoSemantic: LadybugVectorSearching {
    /// Store-only adapter fixtures must never probe an optional semantic source.
    func search(text: String, k: Int) async -> LadybugSearchOutcome {
        Issue.record("Unexpected semantic request")
        return LadybugSearchOutcome(hits: [], degraded: true)
    }
}
