import Foundation
import Testing
@testable import MemoryKit

/// Boundary tests use only a disposable JSON authority and explicit no-provider adapters.
@Suite("Memory curtain entry bounds")
struct MemoryV1CurtainBoundsTests {
    /// Each case owns its directory and never opens the default authority or hot store.
    private func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("curtain-bounds-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Every intent traverses the actual facade, not just RankFusion's lower-level guard.
    /// A matching authority row makes the old negative-prefix crash reachable, while
    /// fail-if-called adapters establish that invalid and zero requests never begin routing.
    @Test("Invalid and zero limits stop before any route", arguments: [Int.min, -1, 0, 201, Int.max], RecallQueryIntent.allCases)
    func invalidAndZeroEntryBounds(_ limit: Int, _ intent: RecallQueryIntent) async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let authority = try JSONOutboxAuthority(directoryURL: directory)
        _ = try await authority.retain(narrative: "needle matching durable row", project: "fixture", agent: "fixture",
                                       provenance: "scratch-fixture")
        let hot = ForbiddenCurtainHotSource()
        let adapters = [RecallBackendRoute.longDocumentIndex, .codeGraph, .synthesis].map { ForbiddenCurtainAdapter(route: $0) }
        let curtain = MemoryComplexityCurtain(outbox: authority, projection: NullOutboxLiveProjection(),
                                             hotWorking: hot, adapters: adapters)

        let result = await curtain.recall(query: "needle", intentHint: intent, limit: limit)

        #expect(result.outcome == (limit == 0 ? .skipped(.zeroLimit) : .invalidLimit))
        #expect(result.hits.isEmpty)
        #expect(result.plan.steps.isEmpty)
        #expect(await hot.callCount() == 0)
        for adapter in adapters { #expect(await adapter.callCount() == 0) }
        #expect(await authority.allRecords().count == 1)
    }

    /// Empty and precancelled requests have explicit non-success outcomes and never touch adapters.
    @Test("Empty or cancelled curtain work is typed skipped")
    func skippedEntryWork() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let hot = ForbiddenCurtainHotSource()
        let curtain = MemoryComplexityCurtain(outbox: try JSONOutboxAuthority(directoryURL: directory),
                                             projection: NullOutboxLiveProjection(), hotWorking: hot)
        let empty = await curtain.recall(query: " \n ", limit: 1)
        #expect(empty.outcome == .skipped(.emptyQuery))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await curtain.recall(query: "needle", limit: 1)
        }
        let cancelled = await task.value
        #expect(cancelled.outcome == .skipped(.cancelled))
        #expect(cancelled.hits.isEmpty && cancelled.plan.steps.isEmpty)
        #expect(await hot.callCount() == 0)
    }

    /// The valid maximum is forwarded exactly and adapters cannot overfill fusion input.
    /// This checks the curtain's actual adapter boundary rather than pure fusion alone.
    @Test("Valid maximum bounds overproducing hot adapter")
    func maximumEntryBudget() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let maximum = MemoryComplexityCurtain.maximumRecallLimit
        let hot = RecordingCurtainHotSource(hits: (0..<(maximum + 5)).map { index in
            RawRecallHit(id: UUID(), title: "fixture \(index)", body: "needle", route: .hotWorking,
                         score: Double(maximum + 5 - index), createdAt: Date(timeIntervalSince1970: 1))
        })
        let curtain = MemoryComplexityCurtain(outbox: try JSONOutboxAuthority(directoryURL: directory),
                                             projection: NullOutboxLiveProjection(), hotWorking: hot)

        let result = await curtain.recall(query: "needle", intentHint: .exact, limit: maximum)

        #expect(result.outcome == .completed)
        #expect(result.hits.count == maximum)
        #expect(await hot.limits() == [maximum])
    }

    /// Valid bounded recall must still suppress authority tombstones across every route.
    /// Inject a stale hot hit for the forgotten ID to prove suppression is not source-specific.
    @Test("Entry validation preserves tombstone suppression")
    func tombstonesSurviveBoundaryValidation() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let authority = try JSONOutboxAuthority(directoryURL: directory)
        let gone = try await authority.retain(narrative: "needle gone", project: "fixture", agent: "fixture",
                                              provenance: "scratch-fixture")
        let kept = try await authority.retain(narrative: "needle kept", project: "fixture", agent: "fixture",
                                              provenance: "scratch-fixture")
        _ = try await authority.forget(targetMemoryID: gone.id, reason: "synthetic removal", agent: "fixture", project: "fixture")
        let hot = RecordingCurtainHotSource(hits: [
            RawRecallHit(id: gone.id, title: "stale", body: "needle gone", route: .hotWorking, score: 10),
            RawRecallHit(id: kept.id, title: "kept", body: "needle kept", route: .hotWorking, score: 1)
        ])
        let curtain = MemoryComplexityCurtain(outbox: authority, projection: NullOutboxLiveProjection(), hotWorking: hot)

        let result = await curtain.recall(query: "needle", intentHint: .exact, limit: 2)

        #expect(result.outcome == .completed)
        #expect(result.hits.map(\.id) == [kept.id])
        #expect(await hot.limits() == [2])
        #expect(await authority.allRecords().count == 3)
    }
}

/// Invalid input is forbidden from reaching even an installed optional hot adapter.
private actor ForbiddenCurtainHotSource: HotWorkingRecallSource {
    private var calls = 0

    /// Record a concrete test failure if boundary validation starts backend work.
    func search(query: String, limit: Int) async -> [RawRecallHit] {
        calls += 1
        Issue.record("Invalid/skipped curtain recall must not invoke hot adapter")
        return []
    }

    /// Snapshot invocation count without exposing query payloads.
    func callCount() -> Int { calls }
}

/// Supply every optional route so nil fallback cannot hide an invalid adapter invocation.
private actor ForbiddenCurtainAdapter: CurtainRecallAdapter {
    nonisolated let route: RecallBackendRoute
    private var calls = 0

    /// Bind only a finite route identifier; no actual provider is constructed.
    init(route: RecallBackendRoute) { self.route = route }

    /// Fail immediately on any probe for a rejected or zero-work request.
    func search(query: String, limit: Int) async -> [RawRecallHit] {
        calls += 1
        Issue.record("Invalid/skipped curtain recall must not invoke optional adapter")
        return []
    }

    /// Return count-only evidence to the test actor.
    func callCount() -> Int { calls }
}

/// An overproducing pure fixture verifies budgets at the real hot-adapter ingress.
private actor RecordingCurtainHotSource: HotWorkingRecallSource {
    private let hits: [RawRecallHit]
    private var requestedLimits: [Int] = []

    /// Preserve a fixed synthetic result list, independent of clocks and services.
    init(hits: [RawRecallHit]) { self.hits = hits }

    /// Deliberately ignore the requested cap; the curtain must apply its own accepted cap.
    func search(query: String, limit: Int) async -> [RawRecallHit] {
        requestedLimits.append(limit)
        return hits
    }

    /// Return only budget values; no query or hit payload is needed for assertions.
    func limits() -> [Int] { requestedLimits }
}
