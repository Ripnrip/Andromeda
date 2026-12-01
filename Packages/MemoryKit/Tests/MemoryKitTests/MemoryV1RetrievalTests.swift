import Foundation
import Testing
@testable import MemoryKit

/// Offline contract proofs: only an in-memory SwiftData store and injected probes are used.
@Suite("Memory scoped retrieval and observable degradation")
struct MemoryV1RetrievalTests {
    private static let marker = "diagnostic-payload-must-not-escape"

    /// Seed the implemented store directly so legacy visibility values can be tested without migration.
    private func seed(
        _ container: SwiftDataContainer,
        narrative: String = "needle survives optional failures",
        project: String = "sample",
        visibility: String = "private",
        tags: [String] = [],
        createdAt: Date = Date(timeIntervalSince1970: 1_000_000)
    ) async throws -> AnimaEpisodicRecordSnapshot {
        let snapshot = AnimaEpisodicRecordSnapshot(
            contentHash: UUID().uuidString,
            createdAt: createdAt,
            project: project,
            agent: "retrieval-fixture",
            narrative: narrative,
            visibility: visibility,
            provenance: "test-fixture",
            tags: tags
        )
        try await container.insert(snapshot)
        return snapshot
    }

    /// Create a disposable directory only; the injected runner never opens or launches a tool.
    private func makeVaultDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("recall-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Parse a fixed UTC fixture date rather than depending on the machine's calendar or clock.
    private func date(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }

    /// Encode valid process fixtures with the same documented event shape, not hand-escaped JSON.
    private func matchOutput(_ lines: [String]) throws -> String {
        let encoder = JSONEncoder()
        let events = [FixtureEvent(type: .begin)] + lines.map {
            FixtureEvent(type: .match, data: .init(path: .init(text: "note.md"), lines: .init(text: $0)))
        } + [FixtureEvent(type: .end), FixtureEvent(type: .summary)]
        return try events.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
            .joined(separator: "\n")
    }

    @Test("Every structured dimension blocks metadata-free vault fallback", arguments: MemoryV1ScopeDimension.allCases)
    func vaultCannotWidenScope(_ dimension: MemoryV1ScopeDimension) async throws {
        // A text match alone cannot prove even one structured constraint. The stage must
        // report that limitation and must not launch ripgrep or return an unscoped excerpt.
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = FixtureRunner(.result(.init(exitCode: 0, stdout: try matchOutput(["needle"]), stderr: "")))
        let semantic = FixtureSemantic()
        let service = RetrievalService(
            container: try SwiftDataContainer.createInMemory(),
            vaultURL: directory,
            processRunner: runner,
            ladybugSearch: semantic
        )
        var query = RecallQuery(text: "needle", includeSemanticFallback: false)
        switch dimension {
        case .project: query.project = "sample"
        case .visibility: query.visibility = "public"
        case .tags: query.tags = ["focus"]
        case .dateFrom: query.dateFrom = Date(timeIntervalSince1970: 0)
        case .dateTo: query.dateTo = Date(timeIntervalSince1970: 2_000_000)
        }

        let result = try await service.recallMemory(query)

        #expect(result.hits.isEmpty)
        #expect(result.vaultStatus == .degraded(.scopeUnavailable))
        #expect(result.vaultDegraded)
        #expect(result.degradationReason == RecallDegradationReason.scopeUnavailable.message)
        #expect(await runner.invocations().isEmpty)
        #expect(await semantic.limits().isEmpty)
    }

    @Test("Hot and semantic recall share conjunctive scope and inclusive dates")
    func structuredScopeAcrossAvailableStages() async throws {
        // Only the hot row and semantic neighbour meeting every constraint may survive.
        // Uppercase tags intentionally prove parity with the existing hot-store convention.
        let container = try SwiftDataContainer.createInMemory()
        let lower = try date("2026-01-15T00:00:00Z")
        let upper = try date("2026-01-16T00:00:00Z")
        let kept = try await seed(container, visibility: "public", tags: ["Focus", "recall"], createdAt: lower)
        _ = try await seed(container, project: "other", visibility: "public", tags: ["focus", "recall"], createdAt: lower)
        _ = try await seed(container, visibility: "public", tags: ["focus"], createdAt: lower)
        _ = try await seed(container, visibility: "public", tags: ["focus", "recall"], createdAt: upper.addingTimeInterval(1))
        let semantic = FixtureSemantic(outcome: .init(hits: [
            .init(contentHash: "kept-semantic", visibility: "public", project: "sample", title: "keeper", date: "2026-01-16", tags: ["FOCUS", "Recall"], distance: 0.1),
            .init(contentHash: "wrong-project", visibility: "public", project: "other", date: "2026-01-15", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "missing-project", visibility: "public", date: "2026-01-15", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "missing-visibility", project: "sample", date: "2026-01-15", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "missing-tag", visibility: "public", project: "sample", date: "2026-01-15", tags: ["focus"], distance: 0.1),
            .init(contentHash: "missing-date", visibility: "public", project: "sample", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "invalid-date", visibility: "public", project: "sample", date: "2026-02-30", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "before-window", visibility: "public", project: "sample", date: "2026-01-14", tags: ["focus", "recall"], distance: 0.1),
            .init(contentHash: "after-window", visibility: "public", project: "sample", date: "2026-01-17", tags: ["focus", "recall"], distance: 0.1),
        ], degraded: false))
        let service = RetrievalService(container: container, processRunner: FixtureRunner(), ladybugSearch: semantic)

        let result = try await service.recallMemory(.init(
            text: "needle", tags: ["focus", "RECALL"], project: "sample", visibility: "public",
            dateFrom: lower, dateTo: upper, includeVaultFallback: false
        ))

        #expect(result.hotHitCount == 1)
        #expect(result.semanticHitCount == 1)
        #expect(result.hits.count == 2)
        #expect(result.hits.first?.memoryID == kept.id)
        #expect(result.hits.contains { $0.contentHash == "kept-semantic" })
        #expect(result.semanticStatus == .completed)
    }

    @Test("Unknown visibility stays private and sensitive markers force internal")
    func effectiveVisibilityBeforeScopeFiltering() async throws {
        // Exercise legacy rows as well as thin semantic metadata. No read-side migration is
        // performed: returned classification changes, while persisted snapshots stay untouched.
        let container = try SwiftDataContainer.createInMemory()
        let unknown = try await seed(container, visibility: "unrecognized")
        let hidden = try await seed(container, narrative: "needle [cloak]", visibility: "public")
        let credential = try await seed(container, narrative: "needle api_key=synthetic-fixture", visibility: "public")
        let publicRow = try await seed(container, visibility: "public")
        let semantic = FixtureSemantic(outcome: .init(hits: [
            .init(contentHash: "unknown-semantic", visibility: nil, title: "unknown", distance: 0.1),
            .init(contentHash: "hidden-semantic", visibility: "public", title: "hidden", tags: ["cloak"], distance: 0.1),
        ], degraded: false))
        let service = RetrievalService(container: container, processRunner: FixtureRunner(), ladybugSearch: semantic)

        let privateResult = try await service.recallMemory(.init(text: "needle", visibility: "private", includeVaultFallback: false))
        let publicResult = try await service.recallMemory(.init(text: "needle", visibility: "public", includeVaultFallback: false))
        let internalResult = try await service.recallMemory(.init(text: "needle", visibility: "internal", includeVaultFallback: false))

        #expect(privateResult.hits.contains { $0.memoryID == unknown.id })
        #expect(privateResult.hits.contains { $0.contentHash == "unknown-semantic" })
        #expect(privateResult.hits.allSatisfy { $0.visibility == "private" })
        #expect(publicResult.hits.map(\.memoryID) == [publicRow.id])
        #expect(Set(internalResult.hits.compactMap(\.memoryID)) == [hidden.id, credential.id])
        #expect(internalResult.hits.contains { $0.contentHash == "hidden-semantic" })
        for hit in privateResult.hits + internalResult.hits {
            #expect(!VisibilityFilter.isAllowed(visibility: hit.visibility ?? "", target: .export))
        }
        #expect(try await container.fetch(id: unknown.id)?.visibility == "unrecognized")
        #expect(try await container.fetch(id: hidden.id)?.visibility == "public")
    }

    @Test("Intentional skips are distinct from completed empty probes")
    func skippedVersusHealthyEmpty() async throws {
        // A disabled stage, a filter-only query, and a satisfied hot budget must never
        // claim that an optional backend was contacted and successfully returned no matches.
        let container = try SwiftDataContainer.createInMemory()
        _ = try await seed(container, tags: ["focus"])
        let runner = FixtureRunner()
        let semantic = FixtureSemantic()
        let service = RetrievalService(container: container, processRunner: runner, ladybugSearch: semantic)

        let disabled = try await service.recallMemory(.init(text: "needle", includeVaultFallback: false, includeSemanticFallback: false))
        #expect(disabled.vaultStatus == .skipped(.disabled))
        #expect(disabled.semanticStatus == .skipped(.disabled))
        let filterOnly = try await service.recallMemory(.init(tags: ["focus"]))
        #expect(filterOnly.vaultStatus == .skipped(.noText))
        #expect(filterOnly.semanticStatus == .skipped(.noText))
        let satisfied = try await service.recallMemory(.init(text: "needle", limit: 1, includeSemanticFallback: false))
        #expect(satisfied.vaultStatus == .skipped(.sufficientHotHits))
        #expect(await runner.invocations().isEmpty)
        #expect(await semantic.limits().isEmpty)

        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let emptyService = RetrievalService(container: container, vaultURL: directory, processRunner: runner, ladybugSearch: semantic)
        let empty = try await emptyService.recallMemory(.init(text: "absent"))
        #expect(empty.hits.isEmpty)
        #expect(empty.vaultStatus == .completed)
        #expect(empty.semanticStatus == .completed)
        #expect(!empty.vaultDegraded && !empty.semanticDegraded)
        #expect(empty.degradationReason == nil && empty.semanticDegradationReason == nil)
        #expect(await runner.invocations().count == 1)
        #expect(await semantic.limits().count == 1)
    }

    @Test("Unavailable vaults retain hot results without disclosing paths")
    func unavailableVaults() async throws {
        // Missing configuration and a nonexistent directory are different operational
        // gaps. Both are fail-open and neither may include the directory in diagnostics.
        let container = try SwiftDataContainer.createInMemory()
        let kept = try await seed(container)
        let runner = FixtureRunner()
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nilService = RetrievalService(container: container, processRunner: runner, ladybugSearch: FixtureSemantic())
        let missingService = RetrievalService(container: container, vaultURL: absent, processRunner: runner, ladybugSearch: FixtureSemantic())

        let unconfigured = try await nilService.recallMemory(.init(text: "needle", includeSemanticFallback: false))
        let missing = try await missingService.recallMemory(.init(text: "needle", includeSemanticFallback: false))

        #expect(unconfigured.vaultStatus == .degraded(.vaultNotConfigured))
        #expect(missing.vaultStatus == .degraded(.vaultMissing))
        #expect(unconfigured.hits.first?.memoryID == kept.id)
        #expect(missing.hits.first?.memoryID == kept.id)
        #expect(missing.degradationReason?.contains(absent.path) == false)
        #expect(await runner.invocations().isEmpty)
    }

    @Test("Actual vault failures stay distinct from healthy empty recall", arguments: MemoryV1VaultFailure.allCases)
    func vaultFailuresAreObservable(_ failure: MemoryV1VaultFailure) async throws {
        // Every injected failure crosses the real recall orchestration path; this is not
        // a test of a detached classifier. Partial/malformed output contributes no hits.
        let container = try SwiftDataContainer.createInMemory()
        let kept = try await seed(container)
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let behavior: FixtureRunner.Behavior
        let expected: RecallDegradationReason
        switch failure {
        case .spawn:
            behavior = .failed
            expected = .processFailed
        case .timeout:
            behavior = .timedOut
            expected = .processTimedOut
        case .errorExit:
            behavior = .result(.init(exitCode: 2, stdout: try matchOutput(["needle"]), stderr: Self.marker))
            expected = .processFailed
        case .unexpectedExit:
            behavior = .result(.init(exitCode: 9, stdout: "", stderr: Self.marker))
            expected = .processFailed
        case .signalExit:
            behavior = .result(.init(exitCode: 15, stdout: "", stderr: Self.marker))
            expected = .processFailed
        case .malformed:
            behavior = .result(.init(exitCode: 0, stdout: "not-json", stderr: ""))
            expected = .malformedResponse
        case .malformedTail:
            // Fill the default hit budget before the invalid tail, so an early parser
            // exit cannot hide corruption after enough otherwise-valid matches.
            behavior = .result(.init(exitCode: 0, stdout: try matchOutput(Array(repeating: "needle", count: 20)) + "\n{", stderr: ""))
            expected = .malformedResponse
        case .missingMatchFields:
            // Deliberately malformed raw fixture: a declared match cannot omit its data.
            behavior = .result(.init(exitCode: 0, stdout: #"{"type":"match"}"#, stderr: ""))
            expected = .malformedResponse
        case .emptySuccess:
            behavior = .result(.init(exitCode: 0, stdout: "", stderr: ""))
            expected = .malformedResponse
        case .successWithoutMatches:
            behavior = .result(.init(exitCode: 0, stdout: try matchOutput([]), stderr: ""))
            expected = .malformedResponse
        }
        let runner = FixtureRunner(behavior)
        let service = RetrievalService(container: container, vaultURL: directory, processRunner: runner, ladybugSearch: FixtureSemantic())

        let result = try await service.recallMemory(.init(text: "needle", includeSemanticFallback: false))

        #expect(result.hits.map(\.memoryID) == [kept.id])
        #expect(result.vaultHitCount == 0)
        #expect(result.vaultStatus == .degraded(expected))
        #expect(result.vaultDegraded)
        #expect(result.degradationReason == expected.message)
        #expect(result.degradationReason?.contains(Self.marker) == false)
        #expect(await runner.invocations().count == 1)
    }

    @Test("Literal vault needles are argument-delimited and healthy matches are retained")
    func literalVaultTextAndTypedEvents() async throws {
        // A leading dash and regex syntax must stay one literal needle, not flags or a
        // different matching language. Known non-match events must not degrade the stage.
        let needle = "--needle[abc]"
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = FixtureRunner(.result(.init(exitCode: 0, stdout: try matchOutput([needle]), stderr: "")))
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), vaultURL: directory, processRunner: runner, ladybugSearch: FixtureSemantic())

        let result = try await service.recallMemory(.init(text: needle, includeSemanticFallback: false))

        #expect(result.vaultStatus == .completed)
        #expect(result.vaultHitCount == 1)
        #expect(result.hits.first?.narrative == needle)
        #expect(result.hits.first?.visibility == "private")
        let invocation = try #require(await runner.invocations().first)
        #expect(invocation.arguments.contains("--fixed-strings"))
        let delimiter = try #require(invocation.arguments.firstIndex(of: "--"))
        #expect(Array(invocation.arguments.suffix(from: delimiter + 1)) == [needle, directory.path])
    }

    /// Valid base64 byte fields carry non-UTF-8 data that the String hit model cannot
    /// represent safely. Skip that one match, preserving text hits on either side and
    /// validating the full stream even when a byte match follows a filled hit budget.
    @Test("Valid ripgrep byte fields preserve usable text matches", arguments: [true, false], [1, 3])
    func byteValuedVaultEventsPreserveTextHits(_ bytePath: Bool, _ limit: Int) async throws {
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let byteMatch = FixtureEvent(type: .match, data: .init(
            path: bytePath ? .init(bytes: Data([0xff, 0x2e, 0x6d, 0x64])) : .init(text: "byte-note.md"),
            lines: bytePath ? .init(text: "needle unsupported path") : .init(bytes: Data([0xff, 0x0a]))
        ))
        let events = [
            FixtureEvent(type: .begin),
            FixtureEvent(type: .match, data: .init(path: .init(text: "note.md"), lines: .init(text: "needle first"))),
            byteMatch,
            FixtureEvent(type: .match, data: .init(path: .init(text: "last.md"), lines: .init(text: "needle last"))),
            FixtureEvent(type: .end), FixtureEvent(type: .summary)
        ]
        let output = try events.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            .joined(separator: "\n")
        let runner = FixtureRunner(.result(.init(exitCode: 0, stdout: output, stderr: "")))
        let service = RetrievalService(
            container: try SwiftDataContainer.createInMemory(), vaultURL: directory,
            processRunner: runner, ladybugSearch: FixtureSemantic()
        )

        let result = try await service.recallMemory(.init(text: "needle", limit: limit, includeSemanticFallback: false))

        #expect(result.vaultStatus == .completed)
        #expect(!result.vaultDegraded)
        #expect(result.degradationReason == nil)
        #expect(result.vaultHitCount == (limit == 1 ? 1 : 2))
        #expect(Set(result.hits.map(\.narrative)) == (limit == 1 ? ["needle first"] : ["needle first", "needle last"]))
        #expect(Set(result.hits.compactMap(\.path)) == (limit == 1 ? ["note.md"] : ["note.md", "last.md"]))
        #expect(await runner.invocations().count == 1)
    }

    /// Legal but unrepresentable matches alone are not malformed protocol output.
    /// This pins the deliberate skip policy independently of retaining a neighboring text hit.
    @Test("Byte-only ripgrep matches complete without invented text hits")
    func byteOnlyVaultEventsAreNotMalformed() async throws {
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let event = FixtureEvent(type: .match, data: .init(
            path: .init(text: "byte-note.md"), lines: .init(bytes: Data([0xff]))
        ))
        let output = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        let service = RetrievalService(
            container: try SwiftDataContainer.createInMemory(), vaultURL: directory,
            processRunner: FixtureRunner(.result(.init(exitCode: 0, stdout: output, stderr: ""))),
            ladybugSearch: FixtureSemantic()
        )
        let result = try await service.recallMemory(.init(text: "needle", includeSemanticFallback: false))
        #expect(result.vaultStatus == .completed)
        #expect(result.vaultHitCount == 0)
        #expect(result.hits.isEmpty)
    }

    /// Supporting a legal variant must not make missing/dual representations or invalid
    /// base64 acceptable. Each malformed tail follows an already full result budget.
    @Test("Malformed ripgrep byte fields still reject the complete stream", arguments: [
        #"{"type":"match","data":{"path":{"bytes":"not base64!"},"lines":{"text":"needle"}}}"#,
        #"{"type":"match","data":{"path":{"text":"note.md","bytes":"/w=="},"lines":{"text":"needle"}}}"#,
        #"{"type":"match","data":{"path":{},"lines":{"text":"needle"}}}"#
    ])
    func malformedByteFieldsRemainDegraded(_ tail: String) async throws {
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = try matchOutput(["needle first"]) + "\n" + tail
        let service = RetrievalService(
            container: try SwiftDataContainer.createInMemory(), vaultURL: directory,
            processRunner: FixtureRunner(.result(.init(exitCode: 0, stdout: output, stderr: ""))),
            ladybugSearch: FixtureSemantic()
        )
        let result = try await service.recallMemory(.init(text: "needle", limit: 1, includeSemanticFallback: false))
        #expect(result.vaultStatus == .degraded(.malformedResponse))
        #expect(result.vaultHitCount == 0)
        #expect(result.hits.isEmpty)
    }

    @Test("Semantic degradation preserves hot hits and discards untrusted partial results")
    func semanticFailOpenIsNotHealthyEmpty() async throws {
        // A nonthrowing legacy probe can return a degraded envelope with partial hits.
        // Fail-open means retaining the authoritative hot answer, not trusting those hits.
        let container = try SwiftDataContainer.createInMemory()
        let kept = try await seed(container)
        let semantic = FixtureSemantic(outcome: .init(
            hits: [.init(title: "must not contribute", distance: 0)], degraded: true, reason: Self.marker
        ))
        let service = RetrievalService(container: container, processRunner: FixtureRunner(), ladybugSearch: semantic)

        let result = try await service.recallMemory(.init(text: "needle", includeVaultFallback: false))

        #expect(result.hits.map(\.memoryID) == [kept.id])
        #expect(result.semanticHitCount == 0)
        #expect(result.semanticStatus == .degraded(.semanticUnavailable))
        #expect(result.semanticDegraded)
        #expect(result.semanticDegradationReason == RecallDegradationReason.semanticUnavailable.message)
        #expect(result.semanticDegradationReason?.contains(Self.marker) == false)
    }

    @Test("Mutable query limits are revalidated at the recall boundary", arguments: [-1, 0])
    func lowerLimitBoundary(_ limit: Int) async throws {
        // Callers may mutate the public field after initialization. A negative prefix
        // must neither trap nor produce an unbounded backend request.
        let container = try SwiftDataContainer.createInMemory()
        _ = try await seed(container)
        _ = try await seed(container)
        let semantic = FixtureSemantic()
        let service = RetrievalService(container: container, processRunner: FixtureRunner(), ladybugSearch: semantic)
        var query = RecallQuery(text: "needle", includeVaultFallback: false)
        query.limit = limit

        let result = try await service.recallMemory(query)

        #expect(result.hits.count == 1)
        #expect(await semantic.limits() == [1])
    }

    @Test("Excessive result budgets and overproducing probes stay bounded")
    func upperLimitBoundary() async throws {
        // The service bounds both the request and the hits accepted from an adapter
        // that ignores k. The fixture exceeds the documented budget by one row.
        let hits = (0...RecallQuery.maximumLimit).map {
            LadybugSearchHit(contentHash: "fixture-\($0)", title: "neighbour", distance: 0.1)
        }
        let semantic = FixtureSemantic(outcome: .init(hits: hits, degraded: false))
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), processRunner: FixtureRunner(), ladybugSearch: semantic)
        var query = RecallQuery(text: "needle", includeVaultFallback: false)
        query.limit = Int.max

        let result = try await service.recallMemory(query)

        #expect(RecallQuery(limit: Int.max).limit == RecallQuery.maximumLimit)
        #expect(await semantic.limits() == [RecallQuery.maximumLimit])
        #expect(result.hits.count == RecallQuery.maximumLimit)
        #expect(result.semanticHitCount == RecallQuery.maximumLimit)
    }

    @Test("Precancelled recall never probes optional sources")
    func cancellationBeforeRecall() async throws {
        // Cancel the owned child before entering recall, without cancelling the test task
        // or depending on scheduler timing. Cancellation must remain a thrown outcome.
        let runner = FixtureRunner()
        let semantic = FixtureSemantic()
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), processRunner: runner, ladybugSearch: semantic)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.recallMemory(.init(text: "needle"))
        }

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await runner.invocations().isEmpty)
        #expect(await semantic.limits().isEmpty)
    }

    @Test("Vault cancellation is not translated into fail-open success")
    func cancellationFromVault() async throws {
        // The runner's cancellation must cross the optional-stage catch boundary;
        // semantic work must not start after the caller has abandoned the query.
        let directory = try makeVaultDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let semantic = FixtureSemantic()
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), vaultURL: directory, processRunner: FixtureRunner(.cancelled), ladybugSearch: semantic)

        await #expect(throws: CancellationError.self) {
            try await service.recallMemory(.init(text: "needle"))
        }
        #expect(await semantic.limits().isEmpty)
    }

    @Test("Nonthrowing semantic probes cannot swallow caller cancellation")
    func cancellationFromSemantic() async throws {
        // Model a legacy adapter that catches cancellation and returns degradation.
        // Recall rechecks the same task after suspension instead of inventing success.
        let semantic = FixtureSemantic(outcome: .init(hits: [], degraded: true), cancelCaller: true)
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), processRunner: FixtureRunner(), ladybugSearch: semantic)
        let task = Task { try await service.recallMemory(.init(text: "needle", includeVaultFallback: false)) }

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await semantic.limits().count == 1)
    }

    @Test("Fusion rejects invalid budgets without changing tombstone semantics")
    func fusionBoundaryProof() {
        // Existing tombstone suppression remains the contract; this proof adds only
        // bounds safety, not supersession policy, relevance tuning, or a new backend.
        let gone = UUID()
        let kept = UUID()
        let list = [
            RawRecallHit(id: gone, title: "gone", body: "removed", route: .hotWorking, score: 2),
            RawRecallHit(id: kept, title: "kept", body: "retained", route: .hotWorking, score: 1),
        ]
        #expect(RankFusion.fuse(lists: [list], limit: -1).isEmpty)
        #expect(RankFusion.fuse(lists: [list], limit: 0).isEmpty)
        for invalidK in [-1.0, Double.infinity, Double.nan] {
            #expect(RankFusion.fuse(lists: [list], k: invalidK).isEmpty)
        }
        let result = RankFusion.fuse(lists: [list], tombstones: [gone], limit: 1)
        #expect(result.map(\.id) == [kept])
        #expect(result.first?.fusedScore.isFinite == true)
    }

    @Test("Typed stage outcomes round-trip without encoding diagnostic payloads")
    func stageOutcomeCoding() throws {
        // These are additive in-memory result fields, not a new persisted schema.
        // Exercise every finite skip/failure case so the observable distinction is stable.
        let statuses: [RecallStageStatus] = [.unreported, .completed]
            + RecallStageSkipReason.allCases.map { .skipped($0) }
            + RecallDegradationReason.allCases.map { .degraded($0) }
        for status in statuses {
            let encoded = try JSONEncoder().encode(status)
            #expect(try JSONDecoder().decode(RecallStageStatus.self, from: encoded) == status)
        }
        let legacy = RecallResult(hits: [], hotHitCount: 0, vaultHitCount: 0, vaultDegraded: true)
        #expect(legacy.vaultStatus == .unreported)
        #expect(legacy.semanticStatus == .unreported)
        #expect(legacy.vaultDegraded)
    }
}

enum MemoryV1ScopeDimension: CaseIterable, Sendable {
    case project, visibility, tags, dateFrom, dateTo
}

enum MemoryV1VaultFailure: CaseIterable, Sendable {
    case spawn, timeout, errorExit, unexpectedExit, signalExit
    case malformed, malformedTail, missingMatchFields, emptySuccess, successWithoutMatches
}

/// Typed valid fixture events; malformed protocol cases deliberately use independent raw strings.
private struct FixtureEvent: Encodable {
    enum Kind: String, Encodable { case begin, match, end, summary }
    struct Text: Encodable {
        var text: String? = nil
        var bytes: Data? = nil
    }
    struct Match: Encodable { let path: Text; let lines: Text }
    let type: Kind
    var data: Match? = nil
}

/// Actor-isolated runner fixture records requests without ever spawning a subprocess.
private actor FixtureRunner: ProcessRunning {
    enum Behavior: Sendable {
        case result(ProcessRunResult)
        case failed
        case timedOut
        case cancelled
    }
    struct Invocation: Sendable {
        let arguments: [String]
    }
    enum Failure: Error, LocalizedError {
        case spawn
        var errorDescription: String? { "diagnostic-payload-must-not-escape" }
    }
    private let behavior: Behavior
    private var calls: [Invocation] = []

    /// Default to the documented no-match exit, not a synthetic malformed success.
    init(_ behavior: Behavior = .result(.init(exitCode: 1, stdout: "", stderr: ""))) {
        self.behavior = behavior
    }

    /// Record the exact argument vector and return or throw the selected deterministic outcome.
    func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
        calls.append(Invocation(arguments: arguments))
        switch behavior {
        case .result(let result): return result
        case .failed: throw Failure.spawn
        case .timedOut: throw LocalProcessRunnerError.timedOut(seconds: 2)
        case .cancelled: throw CancellationError()
        }
    }

    /// Return a Sendable snapshot for assertions across actor isolation.
    func invocations() -> [Invocation] { calls }
}

/// Nonthrowing semantic fixture can reproduce a probe that converts cancellation to degradation.
private actor FixtureSemantic: LadybugVectorSearching {
    private let outcome: LadybugSearchOutcome
    private let cancelCaller: Bool
    private var requestedLimits: [Int] = []

    /// Bind one fixed response and an optional cancellation injection; no live client is constructed.
    init(outcome: LadybugSearchOutcome = .init(hits: [], degraded: false), cancelCaller: Bool = false) {
        self.outcome = outcome
        self.cancelCaller = cancelCaller
    }

    /// Preserve the current task while optionally reproducing a cancellation-swallowing adapter.
    func search(text: String, k: Int) async -> LadybugSearchOutcome {
        requestedLimits.append(k)
        if cancelCaller { withUnsafeCurrentTask { $0?.cancel() } }
        return outcome
    }

    /// Expose only request limits; query contents are not needed for this contract proof.
    func limits() -> [Int] { requestedLimits }
}
