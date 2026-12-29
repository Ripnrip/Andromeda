import AndromedaDomain
import AndromedaJournal
import AndromedaMemory
import Foundation
import Testing

@Suite("AndromedaMemory.MemoryV1Policy")
struct MemoryV1PolicyTests {
    /// The additive enum case must round-trip without changing old labels. A representative old
    /// closed decoder rejects internal rather than interpreting it as public/project; this is a
    /// compatibility fixture, not proof that an installed older application has been upgraded.
    @Test("internal is additive, strictest and fails closed in older closed decoders")
    func internalCompatibility() throws {
        #expect(PrivacyLevel.internal.rawValue == "internal")
        #expect(PrivacyLevel.public < .project)
        #expect(PrivacyLevel.project < .private)
        #expect(PrivacyLevel.private < .internal)
        let data = try JSONEncoder().encode(PrivacyLevel.internal)
        #expect(try JSONDecoder().decode(PrivacyLevel.self, from: data) == .internal)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(PolicyLegacyPrivacy.self, from: data) }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PrivacyLevel.self, from: Data("\"unrecognized-fixture\"".utf8))
        }
        for privacy in PolicyLegacyPrivacy.allCases {
            let encoded = try JSONEncoder().encode(privacy)
            #expect(try JSONDecoder().decode(PrivacyLevel.self, from: encoded).rawValue == privacy.rawValue)
        }
    }

    /// Optional ingress parsing and Swift initializers default private. Generic Codable remains
    /// closed/fail-closed on unknown labels, while actual HTTP missing-field dispatch belongs to
    /// the ingress test suite; this test deliberately makes no HTTP or installed acceptance claim.
    @Test("missing and unknown privacy defaults private")
    func defaultPrivacy() {
        let labels: [String?] = [nil, "", "unknown-fixture", " "]
        for label in labels {
            #expect(PrivacyLevel.parse(label) == .private)
        }
        #expect(PrivacyLevel.parse(" PUBLIC ") == .public)
        #expect(PrivacyLevel.parse("project") == .project)
        #expect(PrivacyLevel.parse("internal") == .internal)
        let intent = RememberIntent(
            scope: policyScope,
            source: policySource,
            content: "Ordinary fixture.",
            kind: .note,
            idempotencyKey: "default-fixture"
        )
        #expect(intent.privacyLevel == .private)
        #expect(RecallRequest(query: "fixture", scope: policyScope).privacyCeiling == .private)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .private)
    }

    /// Synthetic assignments mirror the shared visibility regression vocabulary, including
    /// prefixed uppercase/lowercase keys, quoting, cloak tags and split metadata assignments.
    /// Both exportable suggestions must be overridden in raw intents and old mislabeled records.
    @Test("sensitive fields override exportable suggestions", arguments: policySensitiveFixtures, [PrivacyLevel.public, .project])
    func sensitiveFieldParity(fixture: PolicySensitiveFixture, suggested: PrivacyLevel) throws {
        let intent = policyIntent(fixture: fixture, privacy: suggested)
        let record = try policyRecord(intent: intent)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .internal)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: record) == .internal)
        #expect(!MemoryPrivacyPolicy.isExportable(record))
        #expect(record.privacyLevel == suggested)
        #expect(record.content == intent.content)
    }

    /// Clean records keep their explicit classification; public/project are not equated with
    /// MemoryKit's separate friends label. Merely passing the pure policy never exports anything.
    @Test("clean data retains its privacy lower bound", arguments: PrivacyLevel.allCases)
    func cleanPrivacyIsPreserved(privacy: PrivacyLevel) throws {
        let intent = policyIntent(privacy: privacy)
        let record = try policyRecord(intent: intent)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == privacy)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: record) == privacy)
        #expect(MemoryPrivacyPolicy.isExportable(record) == (privacy == .public || privacy == .project))
    }

    /// Word edges are spelled out in the pattern, so check that they still exclude longer words.
    @Test("longer words that contain a marker stay ordinary", arguments: [
        "UNCLOAKED", "cloaks: two", "cloak_room", "#secretary", "passwords: two",
    ])
    func markerInsideWord(text: String) {
        let intent = policyIntent(fixture: .init(content: text), privacy: .public)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .public)
    }

    /// Inspection has explicit byte/field ceilings. Oversize data fails closed as internal instead
    /// of truncating the scan and accidentally authorizing a credential hidden beyond the budget.
    @Test("privacy inspection is bounded and fails closed")
    func inspectionBudgetsFailClosed() throws {
        let oversized = policyIntent(fixture: .init(content: String(repeating: "a", count: 65_537)), privacy: .public)
        let excessiveFields = policyIntent(fixture: .init(tags: Array(repeating: "ordinary", count: 513)), privacy: .project)
        for intent in [oversized, excessiveFields] {
            #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .internal)
            #expect(!MemoryPrivacyPolicy.isExportable(try policyRecord(intent: intent)))
        }
    }

    /// An injected classifier deliberately erases tags and metadata. Original forcing evidence must
    /// still determine the canonical label before append; a permissive unannotated sink receives
    /// nothing, whereas an explicitly local sink gets the identity-preserving internal record.
    @Test("raw policy forcing survives injected classifier normalization", arguments: policySensitiveFixtures)
    func forcingPrecedesCanonicalAppend(fixture: PolicySensitiveFixture) async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let exporter = PolicyExportSink()
        let local = PolicyLocalSink()
        let runtime = context.runtime(classifier: PolicyClassifier(mode: .erase), sinks: [exporter, local])
        let intent = policyIntent(fixture: fixture, privacy: .public)
        let first = try await runtime.remember(intent)
        let second = try await runtime.remember(intent)
        let events = try await context.journal.replay(after: nil)
        #expect(events.count == 1)
        guard case .memoryRemembered(let payload) = try #require(events.first).envelope.payload else {
            Issue.record("Expected synthetic canonical memory payload.")
            return
        }
        #expect(payload.privacyLevel == PrivacyLevel.internal.rawValue)
        #expect(payload.tags.isEmpty)
        #expect(payload.metadata.isEmpty)
        #expect(first.memoryID == second.memoryID)
        #expect(first.eventID == second.eventID)
        #expect(first.correlationID == second.correlationID)
        let stored = try #require(try await context.store.record(for: first.memoryID))
        #expect(stored.privacyLevel == .internal)
        #expect(stored.checksum == payload.checksum)
        #expect(await exporter.records.isEmpty)
        let attempts = await local.records
        #expect(attempts.count == 2)
        #expect(attempts.first == attempts.last)
    }

    /// Classifier injection remains real: custom non-sensitive normalization reaches persistence.
    /// If the injected output introduces a credential in summary, tags or metadata, that new field
    /// independently forces internal even though the original request itself was clean.
    @Test("classifier output is injectable but cannot lower the privacy floor", arguments: PolicyClassifier.Mode.allCases)
    func classifierOutputsAreRechecked(mode: PolicyClassifier.Mode) async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let exporter = PolicyExportSink()
        let response = try await context.runtime(classifier: PolicyClassifier(mode: mode), sinks: [exporter])
            .remember(policyIntent(privacy: .public))
        let stored = try #require(try await context.store.record(for: response.memoryID))
        #expect(stored.summary == PolicyClassifier(mode: mode).summary)
        switch mode {
        case .erase:
            #expect(stored.privacyLevel == .public)
            #expect(await exporter.records.count == 1)
        case .sensitiveSummary, .sensitiveTag, .sensitiveMetadata:
            #expect(stored.privacyLevel == .internal)
            #expect(await exporter.records.isEmpty)
        }
    }

    /// Each raw/derived field fits individually, but their normalized persisted aggregate exceeds
    /// the inspection budget. The canonical label must already be internal, not merely upgraded
    /// later by the materializer, and the exporter must remain uncalled.
    @Test("combined normalized payload budget is enforced before append")
    func normalizedBudgetPrecedesAppend() async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let exporter = PolicyExportSink()
        let intent = policyIntent(fixture: .init(content: String(repeating: "a", count: 40_000)), privacy: .public)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .public)
        _ = try await context.runtime(classifier: PolicyCombinedBudgetClassifier(), sinks: [exporter]).remember(intent)
        let event = try #require(try await context.journal.replay(after: nil).first)
        guard case .memoryRemembered(let payload) = event.envelope.payload else {
            Issue.record("Expected synthetic canonical memory payload.")
            return
        }
        #expect(payload.privacyLevel == PrivacyLevel.internal.rawValue)
        #expect(await exporter.records.isEmpty)
    }

    /// Internal requires explicit opt-in and every recorded owner dimension. Exact session alone,
    /// user alone, project alone and a default-private ceiling must not casually reveal it. Scope
    /// values here are injected fixture authority, not a claim that runtime scope checks authenticate.
    @Test("internal recall requires explicit ceiling and complete owner scope")
    func internalRecallOwnership() async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let runtime = context.runtime()
        _ = try await runtime.remember(policyIntent(fixture: .init(content: "Ownership fixture [cloak]."), privacy: .public))
        let requests = [
            RecallRequest(query: "fixture", scope: policyScope),
            RecallRequest(query: "fixture", scope: EventScope(projectID: policyScope.projectID), privacyCeiling: .internal),
            RecallRequest(query: "fixture", scope: EventScope(projectID: policyScope.projectID, sessionID: policyScope.sessionID), privacyCeiling: .internal),
            RecallRequest(query: "fixture", scope: EventScope(projectID: policyScope.projectID, userID: policyScope.userID), privacyCeiling: .internal),
            RecallRequest(query: "fixture", scope: EventScope(projectID: policyScope.projectID, sessionID: SessionID(rawValue: policyUUID(99)), userID: policyScope.userID), privacyCeiling: .internal),
        ]
        for request in requests {
            #expect(try await runtime.recall(request).records.isEmpty)
        }
        let authorized = try await runtime.recall(RecallRequest(query: "fixture", scope: policyScope, privacyCeiling: .internal))
        #expect(authorized.records.count == 1)
        #expect(authorized.records.first?.record.privacyLevel == .internal)
    }

    /// Legacy canonical project data containing a credential must become internal on read,
    /// reconciliation and same-key recovery, while journal bytes, IDs, checksum and scope stay
    /// unchanged. Reading first must not silently repair stored rows to manufacture this result.
    @Test("historical reclassification preserves canonical bytes and replay identity")
    func historicalPolicyRecheck() async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let intent = policyIntent(fixture: .init(content: "Legacy fixture DATABASE_PASSWORD=fixture-only"), privacy: .project)
        let historical = try policyRecord(intent: intent)
        try await context.seedCanonical(historical, key: intent.idempotencyKey)
        try await context.store.upsert(historical)
        let journalBefore = try Data(contentsOf: context.journalURL)
        let exporter = PolicyExportSink()
        let local = PolicyLocalSink()
        let runtime = context.runtime(sinks: [exporter, local])
        #expect(try await runtime.recall(RecallRequest(query: "fixture", scope: policyScope)).records.isEmpty)
        #expect(try await context.store.record(for: historical.memoryID)?.privacyLevel == .project)
        let explicit = try await runtime.recall(RecallRequest(query: "fixture", scope: policyScope, privacyCeiling: .internal))
        #expect(explicit.records.first?.record.privacyLevel == .internal)
        #expect(explicit.records.first?.record.checksum == historical.checksum)
        #expect(try await runtime.rebuildOperationalStoreFromJournal() == 1)
        let rebuilt = try #require(try await context.store.record(for: historical.memoryID))
        #expect(rebuilt.privacyLevel == .internal)
        #expect(rebuilt.checksum == historical.checksum)
        #expect(rebuilt.scope == historical.scope)
        let replayed = try await runtime.remember(intent)
        #expect(replayed.memoryID == historical.memoryID)
        #expect(replayed.eventID == historical.eventID)
        #expect(replayed.correlationID == historical.correlationID)
        #expect(await exporter.records.isEmpty)
        #expect(await local.records.first == rebuilt)
        #expect(try Data(contentsOf: context.journalURL) == journalBefore)
        #expect(await context.store.resetAttempts == 0)
    }

    /// Unknown historical raw labels retain the proven private fallback, including malformed casing
    /// that older runtime reconstruction did not understand. No typo becomes fresh export consent.
    @Test("unknown historical privacy remains private", arguments: ["unknown-fixture", "", " PUBLIC "])
    func unknownHistoricalPrivacy(rawLabel: String) async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let historical = try policyRecord(intent: policyIntent(privacy: .project))
        try await context.seedCanonical(historical, key: "unknown-fixture", rawPrivacy: rawLabel)
        #expect(try await context.runtime().rebuildOperationalStoreFromJournal() == 1)
        let stored = try #require(try await context.store.record(for: historical.memoryID))
        #expect(stored.privacyLevel == .private)
        #expect(!MemoryPrivacyPolicy.isExportable(stored))
    }

    /// Mandatory internal normalization must not weaken the proven ordinary privacy-intent conflict
    /// check. A clean project-to-private same-key change is still rejected before a second upsert.
    @Test("ordinary privacy changes remain idempotency conflicts")
    func ordinaryPrivacyConflictIsPreserved() async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let runtime = context.runtime()
        _ = try await runtime.remember(policyIntent(privacy: .project))
        await #expect(throws: AndromedaRuntimeError.invalidRuntimeRequest(
            "Idempotency key was reused with a different memory intent."
        )) {
            _ = try await runtime.remember(policyIntent(privacy: .private))
        }
        #expect(try await context.journal.replay(after: nil).count == 1)
        #expect(await context.store.upsertAttempts == 1)
    }

    /// A matching row is preseeded so the old implementation would actually reach its overflowing
    /// predicate. Invalid requests must now fail with the finite typed case before any store read,
    /// not be clamped, return empty success, trigger multiplication, or mutate canonical state.
    @Test("invalid recency windows fail before store access", arguments: [-1, Int.min, Int.max, MemoryRuntime.maximumRecencyWindowDays + 1])
    func invalidRecencyIsTyped(days: Int) async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let stored = try policyRecord(intent: policyIntent(privacy: .public))
        try await context.store.upsert(stored)
        await #expect(throws: MemoryRecallValidationError.invalidRecencyWindow) {
            _ = try await context.runtime().recall(RecallRequest(query: "fixture", scope: policyScope, recencyWindowDays: days))
        }
        #expect(await context.store.fetchAttempts == 0)
        #expect(try await context.store.record(for: stored.memoryID) == stored)
        #expect(try await context.journal.replay(after: nil).isEmpty)
    }

    /// Nil, zero and the maximum accepted range are valid. Fixed-clock boundary rows make equality
    /// inclusive and distinguish no window from zero days without relying on real time or a process.
    @Test("valid recency boundaries use finite inclusive intervals", arguments: [0, 1, MemoryRuntime.maximumRecencyWindowDays])
    func validRecencyBoundaries(days: Int) async throws {
        let context = try PolicyContext()
        defer { context.removeTemporaryFiles() }
        let current = try policyRecord(intent: policyIntent(privacy: .public))
        let expired = try policyRecord(
            intent: policyIntent(privacy: .public),
            identitySuffix: 50,
            createdAt: policyDate.addingTimeInterval(-TimeInterval(days) * 86_400 - 1)
        )
        try await context.store.upsert(current)
        try await context.store.upsert(expired)
        let runtime = context.runtime()
        let bounded = try await runtime.recall(RecallRequest(query: "fixture", scope: policyScope, recencyWindowDays: days))
        let unlimited = try await runtime.recall(RecallRequest(query: "fixture", scope: policyScope))
        #expect(bounded.records.map(\.record.memoryID) == [current.memoryID])
        #expect(Set(unlimited.records.map(\.record.memoryID)) == [current.memoryID, expired.memoryID])
    }

    /// GitHub tokens and a bare bearer secret are not assignment-shaped. An explicit public or project
    /// label must still become internal, so the row cannot egress. The word Bearer alone stays public.
    @Test("github and bearer tokens force internal on exportable rows")
    func tokenSecretsForceInternal() throws {
        let payloads = [
            "ghp_" + String(repeating: "a", count: 16),
            "github_pat_" + String(repeating: "a", count: 16),
            "Bearer " + String(repeating: "a", count: 16),
        ]
        for payload in payloads {
            for privacy in [PrivacyLevel.public, PrivacyLevel.project] {
                let intent = policyIntent(fixture: .init(content: payload), privacy: privacy)
                let record = try policyRecord(intent: intent)
                #expect(MemoryPrivacyPolicy.effectivePrivacy(for: intent) == .internal)
                #expect(MemoryPrivacyPolicy.effectivePrivacy(for: record) == .internal)
                #expect(!MemoryPrivacyPolicy.isExportable(record))
            }
        }
        let tagged = policyIntent(
            fixture: .init(content: "Ordinary fixture.", tags: ["ghp_" + String(repeating: "a", count: 16)]),
            privacy: .public
        )
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: tagged) == .internal)
        let ordinary = policyIntent(fixture: .init(content: "Bearer of an ordinary note."), privacy: .public)
        #expect(MemoryPrivacyPolicy.effectivePrivacy(for: ordinary) == .public)
        #expect(MemoryPrivacyPolicy.isExportable(try policyRecord(intent: ordinary)))
    }
}

private enum PolicyLegacyPrivacy: String, Codable, CaseIterable, Sendable { case `public`, project, `private` }

struct PolicySensitiveFixture: Sendable {
    var content = "Ordinary fixture."
    var tags: [String] = []
    var metadata: [String: String] = [:]
}

private let policySensitiveFixtures: [PolicySensitiveFixture] = [
    .init(content: "DATABASE_PASSWORD=fixture-only"),
    .init(content: "database_password=fixture-only"),
    .init(content: "SERVICE_API_KEY=fixture-only"),
    .init(content: "service_api_key=fixture-only"),
    .init(content: "OAUTH_CLIENT_SECRET=fixture-only"),
    .init(content: #"{"SERVICE_API_KEY":"fixture only"}"#),
    .init(content: "Ordinary fixture [cloak]."),
    .init(content: "Ordinary fixture cloak:value"),
    .init(content: "Ordinary fixture #secret:value"),
    .init(content: "Ordinary fixture cloak.txt"),
    .init(content: "Ordinary fixture password:value"),
    .init(tags: ["#cloak"]),
    .init(tags: ["team-cloak"]),
    .init(tags: ["DATABASE_PASSWORD=fixture-only"]),
    .init(tags: [" credentials "]),
    .init(metadata: ["SERVICE_API_KEY": "fixture-only"]),
    .init(metadata: ["details": "OAUTH_CLIENT_SECRET=fixture-only"]),
    .init(metadata: ["classification": "[cloak]"]),
]

private let policyDate = Date(timeIntervalSince1970: 1_722_000_000)
private let policySource = MemorySource(subsystem: "tests", actor: "fixture", label: "policy")
private let policyScope = EventScope(
    projectID: ProjectID(rawValue: policyUUID(100)),
    sessionID: SessionID(rawValue: policyUUID(101)),
    userID: UserID(rawValue: policyUUID(102))
)

/// Builds deterministic test identity bytes without forced parsing or random canonical identity.
private func policyUUID(_ suffix: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, suffix))
}

/// Creates synthetic requests; none of these strings are real credentials or operational attribution.
private func policyIntent(fixture: PolicySensitiveFixture = .init(), privacy: PrivacyLevel = .private) -> RememberIntent {
    RememberIntent(
        scope: policyScope,
        source: policySource,
        content: fixture.content,
        kind: .note,
        privacyLevel: privacy,
        tags: fixture.tags,
        metadata: fixture.metadata,
        idempotencyKey: "policy-fixture"
    )
}

/// Represents an old record that has not yet received the new mandatory content floor.
private func policyRecord(
    intent: RememberIntent,
    identitySuffix: UInt8 = 1,
    createdAt: Date = policyDate
) throws -> MemoryRecord {
    let classification = try DefaultMemoryClassifier().classify(intent)
    return MemoryRecord(
        memoryID: MemoryID(rawValue: policyUUID(identitySuffix)),
        eventID: EventID(rawValue: policyUUID(identitySuffix + 1)),
        correlationID: policyUUID(identitySuffix + 2),
        scope: intent.scope,
        source: intent.source,
        kind: intent.kind,
        privacyLevel: intent.privacyLevel,
        summary: classification.summary,
        content: intent.content,
        tags: intent.tags,
        metadata: intent.metadata,
        relatedContext: intent.relatedContext,
        checksum: "sha256:historical-fixture",
        createdAt: createdAt
    )
}

private struct PolicyContext: Sendable {
    let directory: URL
    let journalURL: URL
    let journal: JSONLineEventJournal
    let store = PolicyStore()

    /// Allocates only an owned temporary journal; the operational authority is an injected actor.
    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        journalURL = directory.appending(path: "journal.jsonl")
        journal = try JSONLineEventJournal(fileURL: journalURL)
    }

    /// Injects deterministic time/IDs, local scratch authority and transport-free sink spies.
    func runtime(classifier: any MemoryClassifying = DefaultMemoryClassifier(), sinks: [any MemoryProjectionSink] = []) -> MemoryRuntime {
        MemoryRuntime(
            journal: journal,
            operationalStore: store,
            classifier: classifier,
            projectionSinks: sinks,
            clock: FixedClock(date: policyDate),
            uuidProvider: DeterministicUUIDProvider(values: (10...40).map { policyUUID(UInt8($0)) })
        )
    }

    /// Appends an intentionally historical label without invoking new ingress policy or changing bytes.
    func seedCanonical(_ record: MemoryRecord, key: IdempotencyKey, rawPrivacy: String? = nil) async throws {
        let payload = MemoryRememberedPayload(
            memoryID: record.memoryID,
            scope: record.scope,
            sourceSubsystem: record.source.subsystem,
            sourceActor: record.source.actor,
            sourceLabel: record.source.label,
            kind: record.kind.rawValue,
            privacyLevel: rawPrivacy ?? record.privacyLevel.rawValue,
            summary: record.summary,
            content: record.content,
            tags: record.tags,
            metadata: record.metadata,
            relatedContext: record.relatedContext,
            checksum: record.checksum,
            createdAt: record.createdAt
        )
        _ = try await journal.append(EventEnvelope(
            id: record.eventID,
            correlationID: record.correlationID,
            occurredAt: record.createdAt,
            source: EventSource(subsystem: record.source.subsystem, actor: record.source.actor, scope: record.scope),
            payload: CanonicalEventPayload.memoryRemembered(payload)
        ), idempotencyKey: key)
    }

    /// Removes only the UUID-scoped fixture directory and reports cleanup failure, never live data.
    func removeTemporaryFiles() {
        do { try FileManager.default.removeItem(at: directory) }
        catch { Issue.record("Temporary policy fixture cleanup failed.") }
    }
}

private enum PolicyFixtureError: Error { case unexpectedReset }

private actor PolicyStore: MemoryOperationalStore {
    private var records: [MemoryID: MemoryRecord] = [:]
    private(set) var fetchAttempts = 0
    private(set) var resetAttempts = 0
    private(set) var upsertAttempts = 0

    /// Stores immutable DTOs, preserving the complete scope and caller-provided canonical evidence.
    func upsert(_ record: MemoryRecord) async throws {
        upsertAttempts += 1
        records[record.memoryID] = record
    }

    /// Records reads so invalid-window tests prove rejection precedes hydration.
    func fetchAll() async throws -> [MemoryRecord] {
        fetchAttempts += 1
        return Array(records.values)
    }

    /// Returns a DTO without changing classification or repairing fixture data.
    func record(for memoryID: MemoryID) async throws -> MemoryRecord? { records[memoryID] }

    /// Fails if reconciliation regresses to a destructive reset; no row is ever cleared here.
    func reset() async throws {
        resetAttempts += 1
        throw PolicyFixtureError.unexpectedReset
    }

    /// Reports fixture cardinality without triggering a read or materialization pass.
    func recordCount() async throws -> Int { records.count }
}

struct PolicyClassifier: MemoryClassifying {
    enum Mode: CaseIterable, Equatable, Sendable { case erase, sensitiveSummary, sensitiveTag, sensitiveMetadata }
    let mode: Mode

    var summary: String { mode == .sensitiveSummary ? "SERVICE_API_KEY=fixture-only" : "Injected fixture summary." }

    /// Intentionally customizes or removes derived fields to test the independent mandatory floor.
    func classify(_ intent: RememberIntent) throws -> MemoryClassification {
        MemoryClassification(
            summary: summary,
            tags: mode == .sensitiveTag ? ["[cloak]"] : [],
            metadata: mode == .sensitiveMetadata ? ["DATABASE_PASSWORD": "fixture-only"] : [:],
            warnings: []
        )
    }
}

private struct PolicyCombinedBudgetClassifier: MemoryClassifying {
    /// Creates a bounded individual summary whose aggregate with the raw content exceeds policy limits.
    func classify(_ intent: RememberIntent) throws -> MemoryClassification {
        MemoryClassification(summary: String(repeating: "b", count: 30_000), tags: [], metadata: [:], warnings: [])
    }
}

/// A deliberately permissive exporter with no boundary override tests the conservative default.
private actor PolicyExportSink: MemoryProjectionSink {
    nonisolated let sinkID = "fixture.export"
    nonisolated let schemaVersion = "fixture.v1"
    private(set) var records: [MemoryRecord] = []

    /// Accepts anything to prove runtime policy, not cooperative sink filtering, blocks sensitive rows.
    nonisolated func accepts(_ record: MemoryRecord) -> Bool { true }

    /// Records an in-memory call only; it has no transport, endpoint, environment or credential lookup.
    func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        records.append(record)
        return MemoryWriteReceipt(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
                                  checksum: record.checksum, status: .committed, verification: .verified)
    }
}

private actor PolicyLocalSink: MemoryProjectionSink {
    nonisolated let sinkID = "fixture.local"
    nonisolated let schemaVersion = "fixture.v1"
    nonisolated let privacyBoundary: MemoryProjectionPrivacyBoundary = .local
    private(set) var records: [MemoryRecord] = []

    /// Allows local-only test materialization while leaving export consent separate.
    nonisolated func accepts(_ record: MemoryRecord) -> Bool { true }

    /// Records local delivery without I/O or any claim of installed or remote materialization proof.
    func write(record: MemoryRecord) async throws -> MemoryWriteReceipt {
        records.append(record)
        return MemoryWriteReceipt(memoryID: record.memoryID, sinkID: sinkID, schemaVersion: schemaVersion,
                                  checksum: record.checksum, status: .committed, verification: .verified)
    }
}
