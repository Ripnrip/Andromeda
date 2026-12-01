import Foundation
import MemoryKit
import Testing
@testable import AndromedaHUDCore

/// Tests the real submit pipeline using injected memory/project capabilities; no UI, defaults, or installed access.
@Suite("Memory v1 HUD client semantics")
@MainActor
struct MemoryV1HUDClientSemanticsTests {
    /// Drives submit → parse → executeCommand → store, with independent expected kinds and persisted-field values.
    @Test("HUD dispatch preserves write-kind encoding", arguments: [
        "journal", "memory.journal", "session dump", "sessiondump", "session_dump", "memory.session_dump",
        "infer", "infer.write", "store", "memory.store", "memory_store", "retain", "memory_retain"
    ])
    func dispatchedKinds(_ alias: String) async throws {
        let recorder = HUDClientRecorder()
        let model = makeModel(client: recorder.client)
        await model.submitQuery("\(alias) fixture body", recordRecent: false)
        let request = try #require(await recorder.writes().first)
        switch alias {
        case "journal", "memory.journal":
            #expect(request.semantics.kind == .journal)
            #expect(request.semantics.provenance == "memory.journal")
            #expect(request.semantics.tags == ["journal"])
        case "session dump", "sessiondump", "session_dump", "memory.session_dump":
            #expect(request.semantics.kind == .sessionDump)
            #expect(request.semantics.provenance == "memory.session_dump")
            #expect(request.semantics.tags == ["journal", "session-dump"])
        case "infer", "infer.write":
            #expect(request.semantics.kind == .inferAliasDeprecated)
            #expect(request.semantics.provenance == "infer.write")
            #expect(request.semantics.tags == ["infer-write"])
        default:
            #expect(request.semantics.kind == .episodic)
        }
        #expect(request.narrative == "fixture body")
        #expect(request.visibility == "private")
        #expect(await recorder.writes().count == 1)
        model.shutdown()
    }

    /// Proves the production capture adapter persists distinct metadata after real model dispatch, not just parsing.
    @Test("HUD persists journal and dump in existing fields")
    func captureEncoding() async throws {
        let container = try SwiftDataContainer.createInMemory()
        let capture = CaptureService(container: container, ledger: nil)
        let retrieval = RetrievalService(
            container: container, vaultURL: nil, processRunner: HUDNoProcess(), ladybugSearch: HUDNoSemantic()
        )
        let model = makeModel(client: MemoryClientSession(capture: capture, retrieval: retrieval))
        model.attachMemoryServices(container: container, capture: capture, retrieval: retrieval)
        await model.submitQuery("memory.journal fixture journal", recordRecent: false)
        await model.submitQuery("memory.session_dump fixture dump", recordRecent: false)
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
        #expect(try await container.fetchAll().count == 2)
    }

    /// Injected time pins both empty-body narratives independently without any wall-clock dependence.
    @Test("HUD empty journal and dump retain distinct default bodies")
    func emptyBodies() async throws {
        let recorder = HUDClientRecorder()
        let model = makeModel(client: recorder.client)
        await model.submitQuery("journal", recordRecent: false)
        await model.submitQuery("memory.session_dump", recordRecent: false)
        let requests = await recorder.writes()
        try #require(requests.count == 2)
        #expect(requests[0].narrative.hasPrefix("Journal entry 1970-01-01T00:00:00Z"))
        #expect(requests[0].semantics.kind == .journal)
        #expect(requests[1].narrative.hasPrefix("Session dump 1970-01-01T00:00:00Z"))
        #expect(requests[1].semantics.kind == .sessionDump)
        model.shutdown()
    }

    /// Each source is varied independently: completed empty is distinct from skipped, degraded, and legacy unknown.
    @Test("HUD zero-hit outcomes retain both stage statuses", arguments: [
        RecallStageStatus.completed, .skipped(.disabled), .skipped(.noText),
        .degraded(.scopeUnavailable), .degraded(.semanticUnavailable), .unreported
    ])
    func emptyStatuses(_ status: RecallStageStatus) async throws {
        for semantic in [false, true] {
            let result = hudResult(vault: semantic ? .completed : status, semantic: semantic ? status : .completed)
            let recorder = HUDClientRecorder(result: result)
            let model = makeModel(client: recorder.client)
            await model.submitQuery("memory.recall fixture needle", recordRecent: false)
            let outcome = try #require(model.lastRecall)
            #expect(outcome.status.vault == MemoryClientStageStatus(result.vaultStatus))
            #expect(outcome.status.semantic == MemoryClientStageStatus(result.semanticStatus))
            guard case .empty(let message) = model.lastOutcome else { Issue.record("Expected empty projection"); return }
            #expect(message == outcome.status.emptyMessage)
            if outcome.status.isDegraded { #expect(!message.contains("No memories matched")) }
            #expect(!message.contains(HUDMarkerFailure.marker))
            model.shutdown()
        }
    }

    /// A useful hot hit cannot hide optional-source failure; the existing model feedback also carries safe copy.
    @Test("HUD hit outcomes retain semantic degradation")
    func hitsRetainDegradation() async throws {
        let hit = MemoryHit(narrative: "fixture hit", source: .hotStore, score: 1)
        let recorder = HUDClientRecorder(result: hudResult(hits: [hit], vault: .completed, semantic: .degraded(.semanticUnavailable)))
        let model = makeModel(client: recorder.client)
        await model.submitQuery("recall fixture", recordRecent: false)
        guard case .recalled(let hits) = model.lastOutcome else { Issue.record("Expected recalled hits"); return }
        #expect(hits.count == 1)
        #expect(model.lastRecall?.status.semantic == .degraded)
        #expect(model.activationFeedback == "Vault: completed. Semantic: degraded.")
        model.dismissResults()
        #expect(model.lastRecall == nil)
        #expect(model.activationFeedback == nil)
        model.shutdown()
    }

    /// Underlying diagnostics deliberately contain a marker; neither capture nor recall exposes it to clients.
    @Test("HUD memory failures use finite copy")
    func finiteErrors() async {
        let client = MemoryClientSession(store: { _ in throw HUDMarkerFailure() }, recall: { _ in throw HUDMarkerFailure() })
        let model = makeModel(client: client)
        await model.submitQuery("store fixture", recordRecent: false)
        #expect(model.lastOutcome == .failed(message: "Memory capture unavailable"))
        await model.submitQuery("recall fixture", recordRecent: false)
        #expect(model.lastOutcome == .failed(message: "Memory recall unavailable"))
        #expect(model.lastRecall == nil)
        model.shutdown()
    }

    /// Cancelling before MainActor dispatch must not call capture or leave the HUD working indefinitely.
    @Test("HUD pre-cancelled write is not dispatched")
    func preCancelledWrite() async {
        let recorder = HUDClientRecorder()
        let model = makeModel(client: recorder.client)
        let task = Task { @MainActor in await model.submitQuery("journal fixture", recordRecent: false) }
        task.cancel()
        await task.value
        #expect(await recorder.writes().isEmpty)
        #expect(model.lastOutcome == .idle)
        model.shutdown()
    }

    /// A service's cancellation must not leave `.syncing` or be turned into an unavailable-storage message.
    @Test("HUD service cancellation settles without failure")
    func serviceCancellation() async {
        let client = MemoryClientSession(store: { _ in throw CancellationError() }, recall: { _ in throw CancellationError() })
        let model = makeModel(client: client)
        await model.submitQuery("store fixture", recordRecent: false)
        #expect(model.lastOutcome == .idle)
        await model.submitQuery("recall fixture", recordRecent: false)
        #expect(model.lastOutcome == .idle)
        #expect(model.lastRecall == nil)
        model.shutdown()
    }

    /// Start short-circuits on the injected session, so no installed store or live fleet probe is selected.
    @Test("HUD injected lifecycle never opens another authority")
    func injectedLifecycle() async {
        let recorder = HUDClientRecorder()
        let model = makeModel(client: recorder.client)
        await model.start()
        #expect(model.isReady)
        #expect(model.appOwnedMemoryAuthority == nil)
        model.shutdown()
        await model.submitQuery("memory.session_dump fixture", recordRecent: false)
        #expect(await recorder.writes().isEmpty)
        #expect(model.lastOutcome == .failed(message: "Memory session not ready"))
    }

    /// Supplies every dependency touched by these tests and suppresses UserDefaults writes/history reads.
    private func makeModel(client: MemoryClientSession) -> HUDModel {
        HUDModel(
            projectSurface: InMemoryProjectStateStore(),
            chainHealthProvider: { throw MemoryClientFailure.unavailable },
            recentQueries: [], memoryClient: client, now: { Date(timeIntervalSince1970: 0) }
        )
    }
}

/// Emits explicit stage evidence plus poisoned legacy diagnostics to detect accidental free-form forwarding.
private func hudResult(hits: [MemoryHit] = [], vault: RecallStageStatus = .completed, semantic: RecallStageStatus = .completed) -> RecallResult {
    RecallResult(hits: hits, hotHitCount: hits.count, vaultHitCount: 0, vaultDegraded: false,
                 degradationReason: HUDMarkerFailure.marker, semanticDegradationReason: HUDMarkerFailure.marker,
                 vaultStatus: vault, semanticStatus: semantic)
}

/// Actor-bound recorder, with no live filesystem/network/process fallback in either injected operation.
private actor HUDClientRecorder {
    private var recorded: [MemoryClientWrite] = []
    private let result: RecallResult
    /// Pins immutable fixtures without selecting production probes.
    init(result: RecallResult = hudResult()) { self.result = result }
    nonisolated var client: MemoryClientSession {
        MemoryClientSession(store: { request in await self.store(request) }, recall: { _ in await self.response() })
    }
    /// Captures the complete typed request sent by actual model dispatch.
    private func store(_ request: MemoryClientWrite) -> UUID { recorded.append(request); return UUID() }
    /// Returns only the immutable injected result.
    private func response() -> RecallResult { result }
    /// Returns a Sendable copy for assertions.
    func writes() -> [MemoryClientWrite] { recorded }
}

private struct HUDMarkerFailure: Error, LocalizedError {
    static let marker = "synthetic-provider-diagnostic-marker"
    var errorDescription: String? { Self.marker }
}

private struct HUDNoProcess: ProcessRunning {
    /// Store-only persistence fixtures must not invoke a child process.
    func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
        Issue.record("Unexpected process request")
        throw MemoryClientFailure.unavailable
    }
}

private struct HUDNoSemantic: LadybugVectorSearching {
    /// Store-only persistence fixtures must not probe an optional semantic source.
    func search(text: String, k: Int) async -> LadybugSearchOutcome {
        Issue.record("Unexpected semantic request")
        return LadybugSearchOutcome(hits: [], degraded: true)
    }
}
