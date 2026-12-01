import CryptoKit
import Foundation
import OSLog

/// The durable identity returned after a successful local capture.
public typealias MemoryID = UUID

/// Finite capture failures; cancellation remains distinct control flow.
public enum CaptureServiceError: Error, LocalizedError, Sendable {
    case emptyNarrative
    case storage(AnimaStorageError)

    /// Exposes only the storage boundary's sanitized categories, never raw diagnostics.
    public var errorDescription: String? {
        switch self {
        case .emptyNarrative:
            return "Cannot capture an empty narrative."
        case .storage(let underlying):
            return underlying.errorDescription
        }
    }
}

/// Transactional local capture. No projection, process, or remote transport is invoked.
@available(macOS 14.0, iOS 17.0, *)
public actor CaptureService {
    private let container: SwiftDataContainer
    private var ledger: AnimaLedger?
    public private(set) var latestSeal: String?

    /// A closed diagnostic vocabulary cannot accept record identities or payload-derived values.
    enum Diagnostic: String, CaseIterable, Sendable {
        case emptyNarrative, cancelled, storageRejected, storageFailed, committedSealed, committedUnsealed

        /// Every emission describes one operation using finite categories and a fixed count.
        var attributes: [String: String] { ["outcome": rawValue, "operation_count": "1"] }
    }

    private static let logger = Logger(subsystem: "Andromeda.MemoryKit", category: "Capture")

    /// Binds the existing app-owned store and optional local integrity ledger.
    public init(container: SwiftDataContainer, ledger: AnimaLedger? = AnimaLedger()) {
        self.container = container
        self.ledger = ledger
        self.latestSeal = ledger?.latestSeal
    }

    /// Computes the stable local join key; hashes are never diagnostic attributes.
    public nonisolated static func contentHash(for narrative: String) -> String {
        let digest = SHA256.hash(data: Data(narrative.utf8))
        return "sha256:\(digest.hexLowercase)"
    }

    /// Persists a classified snapshot, optionally seals it, then returns its durable identity.
    ///
    /// Credential/cloak forcing precedes persistence even under an explicit exportable suggestion.
    /// Unknown visibility remains private. Cancellation is honored before the local commit and
    /// preserved across the storage boundary. There is deliberately no cancellation check or
    /// throwing/suspending work after a successful insert: an accepted commit is not negated.
    /// Existing tags/provenance are preserved locally; no model schema or write-kind is added.
    @discardableResult
    public func storeMemory(
        narrative: String,
        project: String,
        agent: String,
        provenance: String,
        visibility: String = VisibilityClass.private.rawValue,
        tags: [String] = [],
        id: UUID = UUID()
    ) async throws -> MemoryID {
        do {
            try Task.checkCancellation()
        } catch is CancellationError {
            Self.log(.cancelled)
            throw CancellationError()
        }

        let trimmedNarrative = narrative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNarrative.isEmpty else {
            Self.log(.emptyNarrative)
            throw CaptureServiceError.emptyNarrative
        }

        // Metadata is local-only, but credential/cloak markers there must not lower the floor.
        let resolvedVisibility = VisibilityFilter.determineVisibility(
            for: [trimmedNarrative, project, agent, provenance].joined(separator: "\n"),
            suggestedVisibility: visibility,
            tags: tags
        )
        let contentHash = Self.contentHash(for: trimmedNarrative)
        let snapshot = AnimaEpisodicRecordSnapshot(
            id: id,
            contentHash: contentHash,
            createdAt: Date(),
            project: project,
            agent: agent,
            narrative: trimmedNarrative,
            visibility: resolvedVisibility,
            provenance: provenance,
            tags: tags,
            materializedPath: nil
        )

        do {
            try Task.checkCancellation()
            try await container.insert(snapshot, checkUniqueHash: true)
        } catch is CancellationError {
            Self.log(.cancelled)
            throw CancellationError()
        } catch let storageError as AnimaStorageError {
            Self.log(.storageRejected)
            throw CaptureServiceError.storage(storageError)
        } catch {
            Self.log(.storageFailed)
            throw CaptureServiceError.storage(.sanitizedMutationFailure(error))
        }

        if var activeLedger = ledger {
            let block = activeLedger.append(contentHash: contentHash, id: id)
            ledger = activeLedger
            latestSeal = block.seal
            Self.log(.committedSealed)
        } else {
            latestSeal = nil
            Self.log(.committedUnsealed)
        }
        return id
    }

    /// Returns a value copy of the optional local seal chain.
    public func currentLedger() -> AnimaLedger? { ledger }

    /// Verifies the configured local chain without exposing its values through telemetry.
    public func verifySealChain() -> Result<Void, AnimaSeal.ValidationError>? { ledger?.verify() }

    /// Logs only a closed category and operation count; stdout remains free of capture evidence.
    private static func log(_ diagnostic: Diagnostic) {
        switch diagnostic {
        case .storageRejected, .storageFailed:
            logger.warning("Capture outcome=\(diagnostic.rawValue, privacy: .public) operation_count=1")
        case .emptyNarrative, .cancelled, .committedSealed, .committedUnsealed:
            logger.info("Capture outcome=\(diagnostic.rawValue, privacy: .public) operation_count=1")
        }
    }
}
