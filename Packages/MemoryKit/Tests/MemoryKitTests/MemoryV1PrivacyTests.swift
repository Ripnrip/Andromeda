import CloudKit
import Foundation
import SwiftData
import Testing
@testable import MemoryKit

@Suite("Memory privacy defaults and export boundary")
@MainActor
struct MemoryV1PrivacyTests {
    /// Enumerate every serialized text field so metadata receives the same policy as narrative.
    enum TextField: Sendable, Equatable, CaseIterable {
        case contentHash, project, agent, narrative, provenance, tags, materializedPath
    }

    /// Synthetic values exercise detection shapes only; none represents an actual credential.
    struct RestrictedContent: Sendable {
        let narrative: String
        var tags: [String] = []
    }

    nonisolated static var restrictedContent: [RestrictedContent] {
        [
            .init(narrative: "Keep this [cloak] note local"),
            .init(narrative: "Keep this #CLOAK note local"),
            .init(narrative: "Keep this [secrets] note local"),
            .init(narrative: "Keep this #secret note local"),
            .init(narrative: "Keep this [credentials] note local"),
            .init(narrative: "Keep this #credential note local"),
            .init(narrative: "Ordinary note", tags: [" CLOAK "]),
            .init(narrative: "Ordinary note", tags: ["[secrets]"]),
            .init(narrative: "Ordinary note", tags: ["#CREDENTIALS"]),
            .init(narrative: "Ordinary note", tags: ["password=fixture-only"]),
            .init(narrative: "AKIA" + String(repeating: "0", count: 16)),
            .init(narrative: "aws_secret_access_key"),
            .init(narrative: "sk-" + String(repeating: "x", count: 24)),
            .init(narrative: "xoxb-" + String(repeating: "x", count: 12)),
            .init(narrative: "-----BEGIN PRIVATE KEY-----"),
            .init(narrative: "api_key=fixture-only"),
            .init(narrative: "password='fixture with spaces'"),
            .init(narrative: #"{"client_secret":"fixture with spaces"}"#)
        ]
    }

    /// Missing inputs are represented by existing initializer defaults, not a storage migration.
    @Test("Omitted visibility stays private in classification and both memory models")
    func omittedVisibilityDefaultsToPrivate() {
        let record = AnimaEpisodicRecord(
            contentHash: "default-visibility-fixture",
            project: "Privacy fixture",
            agent: "test-agent",
            provenance: "test-source"
        )
        let snapshot = AnimaEpisodicRecordSnapshot(
            contentHash: "default-snapshot-fixture",
            project: "Privacy fixture",
            agent: "test-agent",
            provenance: "test-source"
        )
        #expect(VisibilityFilter.determineVisibility(for: "Ordinary note") == VisibilityClass.private.rawValue)
        #expect(VisibilityFilter.prepareForEgress(narrative: "Ordinary note").visibility == VisibilityClass.private.rawValue)
        #expect(record.visibility == VisibilityClass.private.rawValue)
        #expect(snapshot.visibility == VisibilityClass.private.rawValue)
    }

    /// Unknown labels must remain available locally but never become external authorization.
    @Test("Unknown and empty visibility fail closed for every target", arguments: ["", " \n\t ", "future-scope", "public,friends"])
    func unknownVisibilityDefaultsToPrivate(_ raw: String) {
        #expect(VisibilityClass.parse(raw) == nil)
        #expect(VisibilityFilter.determineVisibility(for: "Ordinary note", suggestedVisibility: raw) == VisibilityClass.private.rawValue)
        for target in PipelineTarget.allCases {
            let local = target == .ladybugIndex || target == .localMaterialization
            #expect(VisibilityFilter.isAllowed(visibility: raw, target: target) == local)
        }
    }

    /// Independently enumerate allowed destinations for each class, including every alias.
    /// CaseIterable ensures a newly added destination must receive an explicit policy decision.
    @Test("Every visibility class obeys the complete local and external target matrix", arguments: PipelineTarget.allCases)
    func targetMatrix(_ target: PipelineTarget) {
        for visibility in VisibilityClass.allCases {
            let allowed: [PipelineTarget]
            switch visibility {
            case .public:
                allowed = PipelineTarget.allCases
            case .friends:
                allowed = [.externalReplication, .cloudKit, .vectorUpload, .friendsExport, .export, .ladybugIndex, .localMaterialization]
            case .private, .internal:
                allowed = [.ladybugIndex, .localMaterialization]
            }
            #expect(VisibilityFilter.isAllowed(visibility: visibility.rawValue, target: target) == allowed.contains(target))
            let normalizedInput = " \n" + visibility.rawValue.uppercased() + "\t "
            #expect(VisibilityFilter.isAllowed(visibility: normalizedInput, target: target) == allowed.contains(target))
        }

        let leavesDevice: Bool
        switch target {
        case .externalReplication, .cloudKit, .vectorUpload, .friendsExport, .export, .publicShare, .share:
            leavesDevice = true
        case .ladybugIndex, .localMaterialization:
            leavesDevice = false
        }
        #expect(VisibilityFilter.leavesDevice(target) == leavesDevice)
    }

    /// Forced classification must beat even explicit public/friends input; redaction is not consent.
    @Test("Cloak and credential payloads stay internal across every suggested class", arguments: restrictedContent)
    func restrictedContentOverridesVisibility(_ content: RestrictedContent) {
        for suggestion in VisibilityClass.allCases.map(\.rawValue) + ["", "future-scope"] {
            let prepared = VisibilityFilter.prepareForEgress(
                narrative: content.narrative,
                suggestedVisibility: suggestion,
                tags: content.tags
            )
            #expect(prepared.visibility == VisibilityClass.internal.rawValue)
            for target in PipelineTarget.allCases {
                #expect(VisibilityFilter.isAllowed(visibility: prepared.visibility, target: target) == !VisibilityFilter.leavesDevice(target))
            }
        }
    }

    /// Quoted values and JSON-style keys previously bypassed assignment matching.
    /// Repeating beyond the former 64-replacement limit also pins complete, idempotent scrubbing.
    @Test("Credential assignment redaction handles quotes and all occurrences")
    func quotedCredentialRedactionIsCompleteAndIdempotent() {
        let assignments = [
            "password='synthetic value with spaces'",
            #""api_key":"synthetic value with spaces""#,
            "client_secret=synthetic-value"
        ]
        let narrative = Array(repeating: assignments.joined(separator: "\n"), count: 24).joined(separator: "\n")
        let prepared = VisibilityFilter.prepareForEgress(narrative: narrative, suggestedVisibility: VisibilityClass.public.rawValue)
        #expect(prepared.visibility == VisibilityClass.internal.rawValue)
        #expect(!prepared.redactedNarrative.contains("synthetic"))
        #expect(VisibilityFilter.redactSensitiveData(in: prepared.redactedNarrative) == prepared.redactedNarrative)
    }

    /// These ordinary configuration prefixes were recognized by the baseline suffix matcher.
    /// Include mixed casing and quoted keys/values; every payload here is synthetic.
    nonisolated static var prefixedCredentialAssignments: [String] {
        [
            "DATABASE_PASSWORD=fixture-only",
            "SERVICE_API_KEY=fixture-only",
            "OAUTH_CLIENT_SECRET=fixture-only",
            "database_password='fixture-only with spaces'",
            #""service_api_key":"fixture-only with spaces""#,
            "oauth_client_secret=fixture-only",
            "DATABASE_PASSWD=fixture-only",
            "OAUTH_CLIENT_ID=fixture-only"
        ]
    }

    /// Exercise both exportable suggestions and both policy inputs, rather than relying on
    /// a caller-selected private label. Redaction must consume the whole identifier and value.
    @Test("Prefixed credentials force internal classification and complete redaction", arguments: prefixedCredentialAssignments)
    func prefixedCredentialClassificationAndRedaction(_ assignment: String) {
        for visibility in [VisibilityClass.public, .friends] {
            for inTags in [false, true] {
                let prepared = VisibilityFilter.prepareForEgress(
                    narrative: inTags ? "Ordinary note" : assignment,
                    suggestedVisibility: visibility.rawValue,
                    tags: inTags ? [assignment] : []
                )
                #expect(prepared.visibility == VisibilityClass.internal.rawValue)
                #expect(!VisibilityFilter.isAllowed(visibility: prepared.visibility, target: .cloudKit))
            }
        }
        let redacted = VisibilityFilter.redactSensitiveData(in: assignment)
        #expect(!redacted.contains("fixture-only"))
        #expect(!redacted.lowercased().contains("database_"))
        #expect(!redacted.lowercased().contains("service_"))
        #expect(!redacted.lowercased().contains("oauth_"))
        #expect(VisibilityFilter.redactSensitiveData(in: redacted) == redacted)
    }

    /// These shapes are not assignment keys. An explicit public or friends label must still become
    /// internal, and the token text must not survive redaction. The word Bearer alone stays public.
    @Test("GitHub and bearer tokens stay internal for every exportable suggestion")
    func gitHubAndBearerTokensCannotEgress() {
        let payloads = [
            "ghp_" + String(repeating: "a", count: 16),
            "github_pat_" + String(repeating: "a", count: 16),
            "Bearer " + String(repeating: "a", count: 16),
        ]
        for payload in payloads {
            for visibility in [VisibilityClass.public, .friends] {
                let prepared = VisibilityFilter.prepareForEgress(
                    narrative: payload, suggestedVisibility: visibility.rawValue
                )
                #expect(prepared.visibility == VisibilityClass.internal.rawValue)
                #expect(!VisibilityFilter.isAllowed(visibility: prepared.visibility, target: .cloudKit))
                #expect(!VisibilityFilter.isAllowed(visibility: prepared.visibility, target: .export))
                #expect(!prepared.redactedNarrative.contains("ghp_"))
                #expect(!prepared.redactedNarrative.contains("github_pat_"))
                #expect(!prepared.redactedNarrative.contains("Bearer "))
                #expect(!prepared.redactedNarrative.contains(String(repeating: "a", count: 16)))
            }
        }
        let tagged = VisibilityFilter.prepareForEgress(
            narrative: "Ordinary note",
            suggestedVisibility: VisibilityClass.public.rawValue,
            tags: ["github_pat_" + String(repeating: "a", count: 16)]
        )
        #expect(tagged.visibility == VisibilityClass.internal.rawValue)
        let ordinary = VisibilityFilter.prepareForEgress(
            narrative: "Bearer of an ordinary note.",
            suggestedVisibility: VisibilityClass.public.rawValue
        )
        #expect(ordinary.visibility == VisibilityClass.public.rawValue)
    }

    /// Prove the actual export boundary refuses stale public/friends labels before lookup
    /// or save. The injected actor has no account/network; SwiftData is explicitly in memory.
    @Test("Prefixed credentials block CloudKit before transport", arguments: [VisibilityClass.public, .friends])
    func prefixedCredentialsBlockCloudKit(_ visibility: VisibilityClass) async throws {
        let records = Self.prefixedCredentialAssignments.flatMap { assignment in
            [
                snapshot(visibility: visibility.rawValue, narrative: assignment),
                snapshot(visibility: visibility.rawValue, tags: [assignment])
            ]
        }
        let (container, _) = try store(records)
        let transport = PrivacyTestDatabase()
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing()
        )
        #expect(try await engine.sync() == .completed(uploaded: 0, skippedVisibility: records.count))
        let observation = await transport.observation()
        #expect(observation.lookupIDs.isEmpty)
        #expect(observation.saveAttempts == 0)
        #expect(observation.savedIDs.isEmpty)
        #expect(observation.queryAttempts == 0)
        #expect(observation.deleteAttempts == 0)
    }

    /// Exercise the collection helper independently so callers cannot bypass the per-target policy.
    @Test("Batch filtering preserves local records and restricts external aliases", arguments: PipelineTarget.allCases)
    func collectionFilteringUsesTheSamePolicy(_ target: PipelineTarget) {
        let records = VisibilityClass.allCases.map { snapshot(visibility: $0.rawValue) } + [snapshot(visibility: "")]
        let filtered = VisibilityFilter.filterRecords(records, visibilityKeyPath: \.visibility, target: target)
        let expected: Int
        switch target {
        case .ladybugIndex, .localMaterialization:
            expected = 5
        case .publicShare, .share:
            expected = 1
        case .externalReplication, .cloudKit, .vectorUpload, .friendsExport, .export:
            expected = 2
        }
        #expect(filtered.count == expected)
    }

    /// The in-memory transport proves stale labels are rechecked before even a record lookup.
    /// Two pushes retain the same remote IDs and never mutate or pull into local SwiftData.
    @Test("CloudKit reclassifies stale labels before transport and remains one-way on replay")
    func cloudKitBoundaryBlocksRestrictedPayloadsAndPreservesLocalStore() async throws {
        let ordinary = [
            snapshot(visibility: VisibilityClass.public.rawValue),
            snapshot(visibility: VisibilityClass.friends.rawValue),
            snapshot(visibility: VisibilityClass.private.rawValue),
            snapshot(visibility: VisibilityClass.internal.rawValue),
            snapshot(visibility: ""),
            snapshot(visibility: "future-scope")
        ]
        let staleLabels = Self.restrictedContent.enumerated().map { index, content in
            snapshot(
                visibility: index.isMultiple(of: 2) ? VisibilityClass.public.rawValue : VisibilityClass.friends.rawValue,
                narrative: content.narrative,
                tags: content.tags
            )
        }
        let records = ordinary + staleLabels
        let (container, context) = try store(records)
        let transport = PrivacyTestDatabase()
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing()
        )
        let expected = SyncResult.completed(uploaded: 2, skippedVisibility: records.count - 2)
        #expect(try await engine.sync() == expected)
        #expect(try await engine.sync() == expected)

        let observation = await transport.observation()
        let expectedIDs = Set(ordinary.prefix(2).map { $0.id.uuidString })
        #expect(Set(observation.lookupIDs) == expectedIDs)
        #expect(Set(observation.savedIDs) == expectedIDs)
        #expect(observation.savedIDs.count == 4)
        #expect(observation.queryAttempts == 0)
        #expect(observation.deleteAttempts == 0)
        let local = try context.fetch(FetchDescriptor<AnimaEpisodicRecord>()).map(\.toSnapshot)
        #expect(local.count == records.count)
        #expect(Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) }))
    }

    /// Every textual CloudKit field is policy input, not just narrative; test both exportable labels.
    @Test("Credentials in any serialized field block CloudKit before transport", arguments: TextField.allCases, [VisibilityClass.public, .friends])
    func cloudKitRechecksSerializedMetadata(_ field: TextField, _ visibility: VisibilityClass) async throws {
        let restricted = "password='synthetic metadata'"
        let record = AnimaEpisodicRecordSnapshot(
            contentHash: field == .contentHash ? restricted : "metadata-fixture",
            project: field == .project ? restricted : "Privacy fixture",
            agent: field == .agent ? restricted : "test-agent",
            narrative: field == .narrative ? restricted : "Ordinary note",
            visibility: visibility.rawValue,
            provenance: field == .provenance ? restricted : "test-source",
            tags: field == .tags ? [restricted] : [],
            materializedPath: field == .materializedPath ? restricted : nil
        )
        let (container, _) = try store([record])
        let transport = PrivacyTestDatabase()
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing()
        )
        #expect(try await engine.sync() == .completed(uploaded: 0, skippedVisibility: 1))
        let observation = await transport.observation()
        #expect(observation.lookupIDs.isEmpty)
        #expect(observation.savedIDs.isEmpty)
    }

    /// The disabled prerequisite remains ahead of all transport, even for otherwise public content.
    @Test("Disabled sync cannot reach the injected transport")
    func disabledSyncPerformsNoTransport() async throws {
        let (container, _) = try store([snapshot(visibility: VisibilityClass.public.rawValue)])
        let transport = PrivacyTestDatabase()
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing(isSyncEnabled: false)
        )
        await #expect(throws: SyncError.syncDisabled) { try await engine.sync() }
        let observation = await transport.observation()
        #expect(observation.lookupIDs.isEmpty)
        #expect(observation.savedIDs.isEmpty)
    }

    /// Raw provider errors can contain echoed user data. Neither observable result nor telemetry
    /// should need that payload; retries are bounded and lookup failure must never become a save.
    @Test("Transport failures expose a constant reason and retain bounded retries", arguments: [PrivacyTestDatabase.Behavior.failLookup, .failSave])
    func transportFailureDoesNotExposePayload(_ behavior: PrivacyTestDatabase.Behavior) async throws {
        let (container, _) = try store([snapshot(visibility: VisibilityClass.public.rawValue)])
        let transport = PrivacyTestDatabase(behavior: behavior)
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing(maxRetryAttempts: 2, retryDelay: 0)
        )
        let result = try await engine.sync()
        #expect(result == .failedOpen(attempts: 2, reason: "CloudKit transport operation failed"))
        #expect(await engine.lastSyncResult == result)
        #expect(await engine.isCloudDirty)
        let observation = await transport.observation()
        #expect(observation.lookupIDs.count == 2)
        #expect(observation.saveAttempts == (behavior == .failLookup ? 0 : 2))
    }

    /// Cancellation from either transport operation is control flow, not a retryable outage.
    /// Cancellation after a lookup has returned also prevents the following save.
    /// A completed save cannot be undone; cancellation there must still avoid false success/retry.
    @Test("Cancellation never falls through to a new write or a transport retry", arguments: [PrivacyTestDatabase.Behavior.cancelLookup, .cancelAfterLookup, .cancelSave, .cancelAfterSave])
    func cancellationDoesNotRetry(_ behavior: PrivacyTestDatabase.Behavior) async throws {
        let (container, _) = try store([snapshot(visibility: VisibilityClass.public.rawValue)])
        let transport = PrivacyTestDatabase(behavior: behavior)
        let engine = CloudKitSyncEngine(
            modelContainer: container,
            ckDatabase: transport,
            deviceMonitor: PrivacyTestDeviceMonitor(),
            syncConfig: .testing(maxRetryAttempts: 3, retryDelay: 0)
        )
        // Keep the synthetic cancellation inside an owned task, not the test runner's task.
        let task = Task { try await engine.sync() }
        await #expect(throws: CancellationError.self) { try await task.value }
        let observation = await transport.observation()
        #expect(observation.lookupIDs.count == 1)
        let reachedSave = behavior == .cancelSave || behavior == .cancelAfterSave
        #expect(observation.saveAttempts == (reachedSave ? 1 : 0))
        #expect(observation.savedIDs.count == (behavior == .cancelAfterSave ? 1 : 0))
        #expect(await engine.lastSyncResult == nil)
        #expect(await engine.isSyncingInProgress == false)
    }

    /// Build a typed fixture without changing the persisted or wire formats.
    private func snapshot(
        visibility: String,
        narrative: String = "Ordinary note",
        tags: [String] = []
    ) -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            contentHash: UUID().uuidString,
            createdAt: Date(timeIntervalSince1970: 0),
            project: "Privacy fixture",
            agent: "test-agent",
            narrative: narrative,
            visibility: visibility,
            provenance: "test-source",
            tags: tags
        )
    }

    /// Use only in-memory SwiftData with implicit CloudKit explicitly disabled. No real transport,
    /// persistent store, account, credentials, or system device monitor is constructed by this suite.
    private func store(_ snapshots: [AnimaEpisodicRecordSnapshot]) throws -> (ModelContainer, ModelContext) {
        let schema = Schema([AnimaEpisodicRecord.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: configuration)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for snapshot in snapshots {
            context.insert(AnimaEpisodicRecord(snapshot: snapshot))
        }
        try context.save()
        return (container, context)
    }
}

/// Immutable fake prerequisites ensure tests never inspect live network or power state.
private struct PrivacyTestDeviceMonitor: DeviceStateMonitoring {
    /// Supply a stable, synthetic power prerequisite.
    func currentBatteryState() -> BatteryState { .full }

    /// Supply a stable, synthetic network prerequisite without network access.
    func currentConnectionStatus() -> ConnectionStatus { .wifi }
}

/// A scripted actor, not a CloudKit container: only Sendable counters and IDs are retained.
/// It never contacts an account or returns a live store object across isolation boundaries.
actor PrivacyTestDatabase: CloudKitDatabase {
    enum Behavior: Sendable, Equatable {
        case succeed, failLookup, failSave, cancelLookup, cancelAfterLookup, cancelSave, cancelAfterSave
    }

    struct Observation: Sendable {
        let lookupIDs: [String]
        let savedIDs: [String]
        let saveAttempts: Int
        let queryAttempts: Int
        let deleteAttempts: Int
    }

    private struct SyntheticTransportError: Error, LocalizedError {
        var errorDescription: String? { "SYNTHETIC-PRIVATE-TRANSPORT-PAYLOAD" }
    }

    private let behavior: Behavior
    private var lookupIDs: [String] = []
    private var savedIDs: [String] = []
    private var saveAttempts = 0
    private var queryAttempts = 0
    private var deleteAttempts = 0

    /// Choose deterministic behavior; no real CloudKit database is created.
    init(behavior: Behavior = .succeed) {
        self.behavior = behavior
    }

    /// Record attempted saves without retaining mutable CKRecord instances.
    func save(_ record: CKRecord) async throws -> CKRecord {
        saveAttempts += 1
        if behavior == .cancelSave { throw CancellationError() }
        if behavior == .failSave { throw SyntheticTransportError() }
        savedIDs.append(record.recordID.recordName)
        if behavior == .cancelAfterSave {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        return record
    }

    /// Supply only scripted misses or empty records with stable identity for replay testing.
    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        lookupIDs.append(recordID.recordName)
        if behavior == .cancelLookup { throw CancellationError() }
        if behavior == .failLookup { throw SyntheticTransportError() }
        if behavior == .cancelAfterLookup {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        guard savedIDs.contains(recordID.recordName) else { throw CKError(.unknownItem) }
        return CKRecord(recordType: CloudKitSyncEngine.recordType, recordID: recordID)
    }

    /// Count forbidden remote deletion calls so the one-way proof detects accidental expansion.
    func deleteRecord(withID recordID: CKRecord.ID) async throws -> CKRecord.ID {
        deleteAttempts += 1
        return recordID
    }

    /// Count forbidden remote queries; no remote content is fabricated or merged locally.
    func records(
        matching query: CKQuery,
        inZoneWith zoneID: CKRecordZone.ID?,
        desiredKeys: [CKRecord.FieldKey]?,
        resultsLimit: Int
    ) async throws -> (matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)], queryCursor: CKQueryOperation.Cursor?) {
        queryAttempts += 1
        return ([], nil)
    }

    /// Return value-only evidence for assertions after the engine has completed.
    func observation() -> Observation {
        Observation(
            lookupIDs: lookupIDs,
            savedIDs: savedIDs,
            saveAttempts: saveAttempts,
            queryAttempts: queryAttempts,
            deleteAttempts: deleteAttempts
        )
    }
}
