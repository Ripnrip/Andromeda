import Foundation
import SwiftData
import Testing
@testable import MemoryKit

/// These fixtures exercise the real service and operation-local storage contexts, not a fake
/// acknowledgement. Scratch reopen is source-level persistence evidence, never installed proof.
@Suite("Memory v1 capture boundary")
struct MemoryV1CaptureBoundaryTests {
    enum SensitiveField: CaseIterable, Sendable {
        case narrative, tags, project, agent, provenance
    }

    /// Every value is deliberately synthetic; prefixed names pin the established recognizer.
    static let restrictedValues = [
        "Keep [cloak] local",
        "#credentials",
        "DATABASE_PASSWORD=fixture-only",
        "SERVICE_API_KEY=fixture-only",
        "OAUTH_CLIENT_SECRET=fixture-only",
        "database_password='fixture-only with spaces'",
        #""service_api_key":"fixture-only with spaces""#
    ]

    /// A caller cancelled before entry must receive CancellationError, not saveFailed. Compare
    /// exact same-actor AND freshly reopened snapshots, ID/hash lookup, count and ledger state;
    /// count-only checks would miss rejected edits or a cached SwiftData ghost model.
    @Test("Pre-cancelled capture leaves scratch store and seal chain unchanged", arguments: [false, true])
    func preCancelledCapturePreservesState(_ withLedger: Bool) async throws {
        let fixture = try ScratchStore()
        defer { fixture.remove() }
        let container = try fixture.open()
        let original = Self.originalSnapshot()
        try await container.insert(original, checkUniqueHash: true)
        let capture = CaptureService(container: container, ledger: withLedger ? AnimaLedger() : nil)
        let beforeLedger = await capture.currentLedger()
        let beforeSeal = await capture.latestSeal
        let rejectedID = UUID()
        let rejectedNarrative = "Cancelled capture must not persist"
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await capture.storeMemory(
                narrative: rejectedNarrative,
                project: "Fixture",
                agent: "fixture-agent",
                provenance: "fixture://cancelled",
                id: rejectedID
            )
        }
        switch await task.result {
        case .success:
            Issue.record("Pre-cancelled capture unexpectedly committed.")
        case .failure(let error):
            #expect(error is CancellationError)
            #expect(!(error is CaptureServiceError))
        }

        #expect(try await container.fetchAll() == [original])
        #expect(try await container.count() == 1)
        #expect(try await container.fetch(id: original.id) == original)
        #expect(try await container.fetchByContentHash(original.contentHash) == original)
        #expect(try await container.fetch(id: rejectedID) == nil)
        #expect(try await container.fetchByContentHash(CaptureService.contentHash(for: rejectedNarrative)) == nil)
        #expect(await capture.currentLedger() == beforeLedger)
        #expect(await capture.latestSeal == beforeSeal)
        let reopened = try fixture.open()
        #expect(try await reopened.fetchAll() == [original])

        // An ordinary subsequent capture uses the same service and actor. It must create only
        // its own row and one optional seal, proving cancellation did not leave pending work.
        let acceptedID = try await capture.storeMemory(
            narrative: "Subsequent accepted capture",
            project: "Fixture",
            agent: "fixture-agent",
            provenance: "fixture://accepted"
        )
        #expect(try await container.fetch(id: acceptedID) != nil)
        #expect(try await container.count() == 2)
        #expect(try await container.fetch(id: rejectedID) == nil)
        #expect(await capture.currentLedger()?.blocks.count == (withLedger ? 1 : nil))
    }

    /// Use both explicitly exportable suggestions against every persisted sensitive text field.
    /// Persisting internal (rather than redacting a public copy) preserves local evidence and
    /// prevents other consumers from treating an ingress-selected label as continuing consent.
    @Test("Capture forces sensitive narrative and metadata internal", arguments: SensitiveField.allCases, [VisibilityClass.public, .friends])
    func sensitiveFieldsOverrideExportableSuggestions(_ field: SensitiveField, _ suggestion: VisibilityClass) async throws {
        let container = try Self.inMemoryStore()
        let capture = CaptureService(container: container, ledger: nil)
        for (index, restricted) in Self.restrictedValues.enumerated() {
            let narrative = field == .narrative ? restricted : "Ordinary fixture note \(index)"
            let tags = field == .tags ? [restricted] : ["fixture"]
            let project = field == .project ? restricted : "Fixture"
            let agent = field == .agent ? restricted : "fixture-agent"
            let provenance = field == .provenance ? restricted : "fixture://capture"
            let id = try await capture.storeMemory(
                narrative: narrative,
                project: project,
                agent: agent,
                provenance: provenance,
                visibility: suggestion.rawValue,
                tags: tags
            )
            let row = try #require(try await container.fetch(id: id))
            #expect(row.visibility == VisibilityClass.internal.rawValue)
            #expect(row.narrative == narrative)
            #expect(row.tags == tags)
            #expect(row.project == project)
            #expect(row.agent == agent)
            #expect(row.provenance == provenance)
            #expect(!VisibilityFilter.isAllowed(visibility: row.visibility, target: .cloudKit))
        }
    }

    /// Defaults and unknown suggestions stay private, while ordinary explicit exportable input
    /// keeps its label. Existing kind/provenance tags must survive unchanged without a schema field.
    @Test("Capture preserves local metadata and default-private compatibility")
    func ordinaryCaptureCompatibility() async throws {
        let container = try Self.inMemoryStore()
        let capture = CaptureService(container: container, ledger: nil)
        for (index, suggestion) in ["", "future-scope", "private", "public", "friends"].enumerated() {
            let tags = ["journal", "session-dump", "infer-write"]
            let id = try await capture.storeMemory(
                narrative: "Ordinary note \(index)",
                project: "Fixture",
                agent: "fixture-agent",
                provenance: "fixture://write-kind",
                visibility: suggestion,
                tags: tags
            )
            let row = try #require(try await container.fetch(id: id))
            #expect(row.visibility == (VisibilityClass.parse(suggestion) ?? .private).rawValue)
            #expect(row.tags == tags)
            #expect(row.provenance == "fixture://write-kind")
        }
        let defaultID = try await capture.storeMemory(
            narrative: "No visibility supplied", project: "Fixture", agent: "fixture-agent", provenance: "fixture://default"
        )
        #expect(try await container.fetch(id: defaultID)?.visibility == VisibilityClass.private.rawValue)
    }

    /// A real scratch read-only commit refusal exercises the capture storage catch. The initial
    /// proven rollback suite remains intact; this adds the service wrapper, not weakened checks.
    @Test("Rejected capture save is finite and does not advance seals")
    func rejectedSavePreservesState() async throws {
        let fixture = try ScratchStore()
        defer { fixture.remove() }
        let original = Self.originalSnapshot()
        do {
            let writer = try fixture.open()
            try await writer.insert(original)
        }
        let configuration = ModelConfiguration(url: fixture.url, allowsSave: false, cloudKitDatabase: .none)
        let model = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: configuration)
        let readOnly = SwiftDataContainer(modelContainer: model)
        let capture = CaptureService(container: readOnly)
        let initialLedger = await capture.currentLedger()
        do {
            try await capture.storeMemory(
                narrative: "Rejected scratch save", project: "Fixture", agent: "fixture-agent", provenance: "fixture://rejected"
            )
            Issue.record("Read-only capture unexpectedly committed.")
        } catch let error as CaptureServiceError {
            guard case .storage(.saveFailed(let reason)) = error else {
                Issue.record("Capture did not preserve the typed save refusal.")
                return
            }
            #expect(reason == "The local transaction could not be committed.")
        }
        #expect(try await readOnly.fetchAll() == [original])
        #expect(await capture.currentLedger() == initialLedger)
        let reopened = try fixture.open()
        #expect(try await reopened.fetchAll() == [original])
    }

    /// The exact helper used by every remaining fetch/mutation bridge discards diagnostic
    /// content. Public LocalizedError rendering also ignores legacy arbitrary string payloads.
    @Test("Storage diagnostic bridges reject synthetic private markers")
    func storageDiagnosticsAreFinite() {
        let marker = "SYNTHETIC-PRIVATE-DIAGNOSTIC-MARKER"
        let source = SyntheticDiagnostic(message: marker)
        let fetched = AnimaStorageError.sanitizedFetchFailure(source)
        let mutated = AnimaStorageError.sanitizedMutationFailure(source)
        #expect(fetched == .fetchFailed("The local fetch could not be completed."))
        #expect(mutated == .saveFailed("The local transaction could not be committed."))
        for error in [fetched, mutated] {
            #expect(!String(describing: error).contains(marker))
            #expect(!error.localizedDescription.contains(marker))
            #expect(!CaptureServiceError.storage(error).localizedDescription.contains(marker))
        }
        for legacy in [AnimaStorageError.fetchFailed(marker), .saveFailed(marker)] {
            #expect(!legacy.localizedDescription.contains(marker))
            #expect(!CaptureServiceError.storage(legacy).localizedDescription.contains(marker))
        }
    }

    /// The actual logger accepts only this finite enum, never IDs/hashes/seals/content. Pin its
    /// attribute shape independently; these assertions do not claim an installed log audit.
    @Test("Capture diagnostic vocabulary is category and count only")
    func captureDiagnosticVocabularyIsFinite() {
        for diagnostic in CaptureService.Diagnostic.allCases {
            #expect(Set(diagnostic.attributes.keys) == ["outcome", "operation_count"])
            #expect(diagnostic.attributes["outcome"] == diagnostic.rawValue)
            #expect(diagnostic.attributes["operation_count"] == "1")
        }
    }

    /// Creates only an in-memory authority with implicit replication explicitly disabled.
    private static func inMemoryStore() throws -> SwiftDataContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let model = try ModelContainer(for: AnimaEpisodicRecord.self, configurations: config)
        return SwiftDataContainer(modelContainer: model)
    }

    /// Builds a stable value for exact same-actor and reopened comparisons.
    private static func originalSnapshot() -> AnimaEpisodicRecordSnapshot {
        AnimaEpisodicRecordSnapshot(
            contentHash: "sha256:capture-original-fixture",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            project: "Fixture", agent: "fixture-agent", narrative: "Original scratch state",
            provenance: "fixture://original", tags: ["fixture"]
        )
    }

    private struct SyntheticDiagnostic: Error, LocalizedError {
        let message: String
        /// Supplies deliberately private text only to the production sanitization helper.
        var errorDescription: String? { message }
    }

    /// Owns only a unique temporary directory and its SQLite sidecars, never a default store.
    private struct ScratchStore: Sendable {
        let directory: URL
        let url: URL

        /// Creates a new namespace without replacing or selecting existing data.
        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("memory-capture-\(UUID())", isDirectory: true)
            url = directory.appendingPathComponent("fixture.store")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }

        /// Opens the explicit scratch URL with all implicit CloudKit behavior disabled.
        func open() throws -> SwiftDataContainer {
            let configuration = ModelConfiguration(url: url, cloudKitDatabase: .none)
            return SwiftDataContainer(modelContainer: try ModelContainer(for: AnimaEpisodicRecord.self, configurations: configuration))
        }

        /// Removes only files this fixture owns; cleanup failure is visible to the runner.
        func remove() {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Could not remove the scratch capture fixture.") }
        }
    }
}
