import Foundation
import SwiftData

/// Closed failures cross the capability boundary; provider diagnostics and paths never do.
public enum MemoryV1InstalledFailure: String, Error, Codable, Sendable {
    case notReady, unauthorized, invalidRequest, identityMismatch, receiptMismatch
    case existingMemoryMissing, restartNotObserved, busy, stopped, cancelled
    case storageUnavailable, ambiguousWrite, unsupportedVersion
}

/// Build provenance must be injected from a trusted build/launch authority, never Git at read time.
public struct MemoryV1RunningBuild: Codable, Equatable, Sendable {
    public let binarySHA256: String
    public let revision: String

    /// Validates only representation. This initializer does not authenticate build provenance.
    public init(binarySHA256: String, revision: String) throws {
        guard Self.isHex(binarySHA256, lengths: [64]), Self.isHex(revision, lengths: [40, 64]) else {
            throw MemoryV1InstalledFailure.invalidRequest
        }
        self.binarySHA256 = binarySHA256
        self.revision = revision
    }

    /// Decoding must enforce the same finite identity vocabulary as native construction.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            binarySHA256: values.decode(String.self, forKey: .binarySHA256),
            revision: values.decode(String.self, forKey: .revision)
        )
    }

    /// Bounds identity strings and rejects unclassified arbitrary text in receipts.
    private static func isHex(_ value: String, lengths: Set<Int>) -> Bool {
        lengths.contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// An opaque store token is persisted and resolved by the app's store owner, not derived from a path.
public struct MemoryV1InstalledPin: Codable, Equatable, Sendable {
    public let build: MemoryV1RunningBuild
    public let storeID: UUID

    /// Carries an independently trusted build/store expectation across the capability curtain.
    public init(build: MemoryV1RunningBuild, storeID: UUID) {
        self.build = build
        self.storeID = storeID
    }
}

/// The launch token changes once per visible app lifecycle; it is not a store identity.
public struct MemoryV1InstalledIdentity: Codable, Equatable, Sendable {
    public let pin: MemoryV1InstalledPin
    public let launchID: UUID

    /// Accepts actual running-app identity from composition; no default or checkout fallback exists.
    public init(pin: MemoryV1InstalledPin, launchID: UUID) {
        self.pin = pin
        self.launchID = launchID
    }
}

/// A trusted authenticated session is deliberately not Codable or accepted in a request body.
public struct MemoryV1InstalledSession: Equatable, Sendable {
    public enum Grant: Equatable, Sendable { case existingReadOnly, syntheticExercise }
    public let principalID: UUID
    public let grant: Grant

    /// Only trusted app/transport composition may mint this session, after principal authorization.
    public init(authenticatedPrincipalID: UUID, grant: Grant) {
        self.principalID = authenticatedPrincipalID
        self.grant = grant
    }
}

/// Immutable continuity evidence. No narrative, attribution, path, or provider metadata is exported.
public struct MemoryV1InstalledReceipt: Codable, Equatable, Sendable {
    public let version: Int
    public let originalMemoryID: UUID
    public let idempotencyKey: UUID
    public let originalPin: MemoryV1InstalledPin
    public let originalLaunchID: UUID

    /// Creates versioned identity evidence only after the authority has acknowledged persistence.
    public init(originalMemoryID: UUID, idempotencyKey: UUID, originalPin: MemoryV1InstalledPin,
                originalLaunchID: UUID) {
        version = 1
        self.originalMemoryID = originalMemoryID
        self.idempotencyKey = idempotencyKey
        self.originalPin = originalPin
        self.originalLaunchID = originalLaunchID
    }
}

/// Only these two bounded operations are exposed; existing-read has no write/replay options.
public enum MemoryV1InstalledOperation: String, Codable, Sendable { case exercise, verifyExisting }

/// Existing-field write encoding for synthetic installed exercises (provenance + tags only).
///
/// No SwiftData property is added. Missing wire `encoding` decodes as `.capabilityCheck`
/// so historical request bytes remain valid.
public enum MemoryV1InstalledEncoding: String, Codable, Sendable, Equatable, CaseIterable {
    /// Default installed check: provenance `memory.store/installed-check-v1`.
    case capabilityCheck
    /// Deprecated alias parity: provenance `infer.write` and tag `infer-write`.
    case inferAliasDeprecated
}

public struct MemoryV1InstalledRequest: Codable, Sendable {
    public let version: Int
    public let operation: MemoryV1InstalledOperation
    public let expected: MemoryV1InstalledPin
    public let idempotencyKey: UUID
    public let original: MemoryV1InstalledReceipt?
    public let previousLaunchID: UUID?
    public let allowReplay: Bool
    /// Exercise-only write encoding. Existing-read ignores this and trusts the durable row.
    public let encoding: MemoryV1InstalledEncoding

    /// Explicit keys — custom Codable does not synthesize `CodingKeys`.
    private enum CodingKeys: String, CodingKey {
        case version, operation, expected, idempotencyKey, original, previousLaunchID, allowReplay, encoding
    }

    /// Exercise admits one synthetic private write and, only if requested, one same-key replay.
    public static func exercise(
        expected: MemoryV1InstalledPin,
        key: UUID,
        allowReplay: Bool = false,
        encoding: MemoryV1InstalledEncoding = .capabilityCheck
    ) -> Self {
        Self(version: 1, operation: .exercise, expected: expected, idempotencyKey: key,
             original: nil, previousLaunchID: nil, allowReplay: allowReplay, encoding: encoding)
    }

    /// Existing-read requires the immutable original receipt and a distinct observed app launch.
    public static func verifyExisting(original: MemoryV1InstalledReceipt, previousLaunchID: UUID) -> Self {
        Self(version: 1, operation: .verifyExisting, expected: original.originalPin,
             idempotencyKey: original.idempotencyKey, original: original,
             previousLaunchID: previousLaunchID, allowReplay: false, encoding: .capabilityCheck)
    }

    /// Rejects unknown versions and ambiguous operation combinations before authority access.
    public func validate() throws {
        guard version == 1 else { throw MemoryV1InstalledFailure.unsupportedVersion }
        switch operation {
        case .exercise:
            guard original == nil, previousLaunchID == nil else { throw MemoryV1InstalledFailure.invalidRequest }
        case .verifyExisting:
            guard !allowReplay, let original, previousLaunchID != nil,
                  original.version == 1, original.originalPin == expected,
                  previousLaunchID == original.originalLaunchID,
                  original.idempotencyKey == idempotencyKey else {
                throw MemoryV1InstalledFailure.invalidRequest
            }
        }
    }

    /// Missing `encoding` defaults to the historical capability-check contract.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        operation = try values.decode(MemoryV1InstalledOperation.self, forKey: .operation)
        expected = try values.decode(MemoryV1InstalledPin.self, forKey: .expected)
        idempotencyKey = try values.decode(UUID.self, forKey: .idempotencyKey)
        original = try values.decodeIfPresent(MemoryV1InstalledReceipt.self, forKey: .original)
        previousLaunchID = try values.decodeIfPresent(UUID.self, forKey: .previousLaunchID)
        allowReplay = try values.decode(Bool.self, forKey: .allowReplay)
        encoding = try values.decodeIfPresent(MemoryV1InstalledEncoding.self, forKey: .encoding) ?? .capabilityCheck
    }

    /// Emits every field, including encoding, so new clients round-trip explicitly.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(operation, forKey: .operation)
        try values.encode(expected, forKey: .expected)
        try values.encode(idempotencyKey, forKey: .idempotencyKey)
        try values.encodeIfPresent(original, forKey: .original)
        try values.encodeIfPresent(previousLaunchID, forKey: .previousLaunchID)
        try values.encode(allowReplay, forKey: .allowReplay)
        try values.encode(encoding, forKey: .encoding)
    }

    /// Memberwise construction for factories and fixtures.
    public init(
        version: Int,
        operation: MemoryV1InstalledOperation,
        expected: MemoryV1InstalledPin,
        idempotencyKey: UUID,
        original: MemoryV1InstalledReceipt?,
        previousLaunchID: UUID?,
        allowReplay: Bool,
        encoding: MemoryV1InstalledEncoding
    ) {
        self.version = version
        self.operation = operation
        self.expected = expected
        self.idempotencyKey = idempotencyKey
        self.original = original
        self.previousLaunchID = previousLaunchID
        self.allowReplay = allowReplay
        self.encoding = encoding
    }
}

public struct MemoryV1InstalledObservation: Codable, Equatable, Sendable {
    public let identity: MemoryV1InstalledIdentity
    public let original: MemoryV1InstalledReceipt
    public let replayVerified: Bool

    /// Packages only checked identity continuity and durable original identity, not memory content.
    public init(identity: MemoryV1InstalledIdentity, original: MemoryV1InstalledReceipt, replayVerified: Bool) {
        self.identity = identity
        self.original = original
        self.replayVerified = replayVerified
    }
}

/// Authority implementations must be actual app-owned sessions, never script-created stores.
/// Calls are finite/cooperative, perform no fanout, and must preserve cancellation before commit.
public protocol MemoryV1InstalledAuthority: Sendable {
    /// Observes the actual app-owned build, store and launch without opening another authority.
    func identity(session: MemoryV1InstalledSession) async throws -> MemoryV1InstalledIdentity
    /// Accepts at most one same-key synthetic private record and returns its durable original ID.
    /// `encoding` selects existing-field provenance/tags; it never opens a second store or fanout.
    func retainSynthetic(
        key: UUID,
        session: MemoryV1InstalledSession,
        encoding: MemoryV1InstalledEncoding
    ) async throws -> MemoryV1InstalledReceipt
    /// Reads the original ID only; implementations must never repair or re-store on a miss.
    func containsOriginal(_ receipt: MemoryV1InstalledReceipt, session: MemoryV1InstalledSession) async throws -> Bool
}

/// A finite authenticated app-session transport can implement this same protocol for the CLI.
public protocol MemoryV1InstalledClient: Sendable {
    /// Executes exactly the supplied bounded operation against the actual app-owned capability.
    func perform(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation
}

/// Finite event vocabulary excludes receipts, UUIDs, digests, paths and user content.
public struct MemoryV1InstalledEvent: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable { case completed, cancelled, failed(MemoryV1InstalledFailure) }
    public let operation: MemoryV1InstalledOperation
    public let outcome: Outcome
}

/// One visible app-owned capability. No task, listener, restart, or store is launched here.
public actor MemoryV1InstalledCapability: MemoryV1InstalledClient {
    public enum Status: String, Codable, Sendable { case ready, operating, stopped }
    private let authority: any MemoryV1InstalledAuthority
    private let session: MemoryV1InstalledSession
    private let trustedIdentity: MemoryV1InstalledPin
    private let telemetry: @Sendable (MemoryV1InstalledEvent) -> Void
    private var active = false
    private var stopped = false
    public private(set) var lastEvent: MemoryV1InstalledEvent?

    /// Requires an authenticated actual app session and an independently trusted identity pin.
    public init(authority: any MemoryV1InstalledAuthority, session: MemoryV1InstalledSession,
                trustedIdentity: MemoryV1InstalledPin,
                telemetry: @escaping @Sendable (MemoryV1InstalledEvent) -> Void = { _ in }) {
        self.authority = authority
        self.session = session
        self.trustedIdentity = trustedIdentity
        self.telemetry = telemetry
    }

    /// Exposes lifecycle state for the existing visible app's status and controls.
    public func status() -> Status { stopped ? .stopped : (active ? .operating : .ready) }

    /// Stops admission explicitly. An already accepted durable commit is never called cancelled.
    /// The lifecycle owner must cancel/join its own request tasks before releasing the authority.
    public func shutdown() { stopped = true }

    /// Performs a single bounded protocol transaction; no internal retries or background tasks.
    public func perform(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation {
        do {
            let observation = try await performAuthorized(request)
            emit(request.operation, outcome: .completed)
            return observation
        } catch is CancellationError {
            emit(request.operation, outcome: .cancelled)
            throw CancellationError()
        } catch let failure as MemoryV1InstalledFailure {
            emit(request.operation, outcome: .failed(failure))
            throw failure
        } catch {
            emit(request.operation, outcome: .failed(.storageUnavailable))
            throw MemoryV1InstalledFailure.storageUnavailable
        }
    }

    /// Exposes only a finite last outcome plus an injected count/category telemetry event.
    private func emit(_ operation: MemoryV1InstalledOperation, outcome: MemoryV1InstalledEvent.Outcome) {
        let event = MemoryV1InstalledEvent(operation: operation, outcome: outcome)
        lastEvent = event
        telemetry(event)
    }

    /// Owns admission across suspension and never forwards an injected provider diagnostic.
    private func performAuthorized(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation {
        try request.validate()
        guard !stopped else { throw MemoryV1InstalledFailure.stopped }
        guard !active else { throw MemoryV1InstalledFailure.busy }
        guard request.expected == trustedIdentity else { throw MemoryV1InstalledFailure.identityMismatch }
        if request.operation == .exercise, session.grant != .syntheticExercise {
            throw MemoryV1InstalledFailure.unauthorized
        }
        try Task.checkCancellation()
        active = true
        defer { active = false }
        let before = try await authority.identity(session: session)
        guard before.pin == trustedIdentity else { throw MemoryV1InstalledFailure.identityMismatch }
        try checkAdmission()
        let original: MemoryV1InstalledReceipt
        var replayVerified = false
        switch request.operation {
        case .exercise:
            original = try await authority.retainSynthetic(
                key: request.idempotencyKey, session: session, encoding: request.encoding
            )
            try validate(original, key: request.idempotencyKey)
            // Do not check cancellation after commit merely to negate an accepted write. A later
            // read/replay can still fail or be cancelled; the durable original remains recoverable.
            guard try await authority.containsOriginal(original, session: session) else {
                throw MemoryV1InstalledFailure.existingMemoryMissing
            }
            if request.allowReplay {
                try checkAdmission()
                let replay = try await authority.retainSynthetic(
                    key: request.idempotencyKey, session: session, encoding: request.encoding
                )
                guard replay == original else { throw MemoryV1InstalledFailure.receiptMismatch }
                replayVerified = true
            }
        case .verifyExisting:
            guard let existing = request.original, let previousLaunchID = request.previousLaunchID else {
                throw MemoryV1InstalledFailure.invalidRequest
            }
            guard before.launchID != previousLaunchID else { throw MemoryV1InstalledFailure.restartNotObserved }
            original = existing
            try validate(original, key: request.idempotencyKey)
            // This branch invokes only identity and ID-specific read. A miss can never call retain.
            guard try await authority.containsOriginal(original, session: session) else {
                throw MemoryV1InstalledFailure.existingMemoryMissing
            }
        }
        let after = try await authority.identity(session: session)
        guard after == before else { throw MemoryV1InstalledFailure.identityMismatch }
        return MemoryV1InstalledObservation(identity: after, original: original, replayVerified: replayVerified)
    }

    /// Rechecks lifecycle/cancellation across suspension before any new mutation admission.
    private func checkAdmission() throws {
        try Task.checkCancellation()
        guard !stopped else { throw MemoryV1InstalledFailure.stopped }
    }

    /// Pins durable identity; a replay is not allowed to replace the original memory or store.
    private func validate(_ receipt: MemoryV1InstalledReceipt, key: UUID) throws {
        guard receipt.version == 1, receipt.originalPin == trustedIdentity, receipt.idempotencyKey == key else {
            throw MemoryV1InstalledFailure.receiptMismatch
        }
    }
}

/// Native authority over an already-owned on-disk SwiftData container. This type never opens a store.
/// The app owner must supply a persisted store UUID and verified running-build provenance; merely
/// constructing an identity DTO is not attestation. See the installed-identity ADR for activation gates.
@available(macOS 14.0, iOS 17.0, *)
public actor MemoryV1SwiftDataAuthority: MemoryV1InstalledAuthority {
    private let container: SwiftDataContainer
    private let capture: CaptureService
    private let running: MemoryV1InstalledIdentity
    private let authorizedSession: MemoryV1InstalledSession
    private let makeID: @Sendable () -> UUID
    /// Replaces only the content-hash read that happens before `storeMemory`. Production passes nil.
    private let preStoreContentHashFetch: (@Sendable (String) async throws -> AnimaEpisodicRecordSnapshot?)?

    /// Binds only an existing disk authority and session; ephemeral containers are rejected.
    public init(appOwnedContainer: SwiftDataContainer, runningIdentity: MemoryV1InstalledIdentity,
                session: MemoryV1InstalledSession, makeID: @escaping @Sendable () -> UUID = { UUID() }) throws {
        try self.init(appOwnedContainer: appOwnedContainer, runningIdentity: runningIdentity, session: session,
                      makeID: makeID, preStoreContentHashFetch: nil)
    }

    /// Same disk binding as the public initializer. The fetch closure exists so a test can fail the
    /// pre-write read without damaging the store. Production construction passes nil and uses the container.
    init(appOwnedContainer: SwiftDataContainer, runningIdentity: MemoryV1InstalledIdentity,
         session: MemoryV1InstalledSession, makeID: @escaping @Sendable () -> UUID = { UUID() },
         preStoreContentHashFetch: (@Sendable (String) async throws -> AnimaEpisodicRecordSnapshot?)?) throws {
        let configurations = appOwnedContainer.modelContainer.configurations
        guard !configurations.isEmpty, configurations.allSatisfy({ !$0.isStoredInMemoryOnly }) else {
            throw MemoryV1InstalledFailure.notReady
        }
        container = appOwnedContainer
        capture = CaptureService(container: appOwnedContainer, ledger: nil)
        running = runningIdentity
        authorizedSession = session
        self.makeID = makeID
        self.preStoreContentHashFetch = preStoreContentHashFetch
    }

    /// Returns injected running-app identity only for the authenticated app session.
    public func identity(session: MemoryV1InstalledSession) throws -> MemoryV1InstalledIdentity {
        try authorize(session, writing: false)
        return running
    }

    /// Stores one deterministic synthetic private narrative, or reads its immutable prior winner.
    /// Receipt fields live in the same existing episodic row as its memory ID, not a sidecar ack.
    /// Encoding selects provenance/tags only; capture never projects, syncs, or fans out.
    public func retainSynthetic(
        key: UUID,
        session: MemoryV1InstalledSession,
        encoding: MemoryV1InstalledEncoding
    ) async throws -> MemoryV1InstalledReceipt {
        try authorize(session, writing: true)
        try Task.checkCancellation()
        let narrative = Self.narrative(key)
        let hash = CaptureService.contentHash(for: narrative)
        let write = try Self.writeFields(encoding: encoding)
        // Reads before storeMemory have not committed anything. A failed fetch is storageUnavailable,
        // not ambiguousWrite. Cancellation and an already-classified failure pass through.
        let prior: AnimaEpisodicRecordSnapshot?
        let freshID: UUID
        do {
            if let preStoreContentHashFetch {
                prior = try await preStoreContentHashFetch(hash)
            } else {
                prior = try await container.fetchByContentHash(hash)
            }
            if let prior {
                freshID = prior.id
            } else {
                let id = makeID()
                // Never upsert an ID already in use, even if the injected ID source is defective.
                guard try await container.fetch(id: id) == nil else {
                    throw MemoryV1InstalledFailure.receiptMismatch
                }
                freshID = id
            }
        } catch is CancellationError { throw CancellationError() }
        catch let failure as MemoryV1InstalledFailure { throw failure }
        catch { throw MemoryV1InstalledFailure.storageUnavailable }
        if let prior {
            return try receipt(for: prior, key: key)
        }
        do {
            try await capture.storeMemory(
                narrative: narrative, project: Self.scope, agent: Self.scope,
                provenance: write.provenance, visibility: VisibilityClass.private.rawValue,
                tags: tags(key, originalLaunchID: running.launchID, encoding: encoding), id: freshID
            )
        } catch CaptureServiceError.storage(.duplicateContentHash) {
            // A competing same-key admission may have won. Only read/validate that winner.
            // A miss or a failed reread stays ambiguous: the write may already have landed.
            do {
                guard let winner = try await container.fetchByContentHash(hash) else {
                    throw MemoryV1InstalledFailure.ambiguousWrite
                }
                return try receipt(for: winner, key: key)
            } catch is CancellationError { throw CancellationError() }
            catch let failure as MemoryV1InstalledFailure { throw failure }
            catch { throw MemoryV1InstalledFailure.ambiguousWrite }
        } catch is CancellationError { throw CancellationError() }
        catch let failure as MemoryV1InstalledFailure { throw failure }
        catch { throw MemoryV1InstalledFailure.ambiguousWrite }
        // No postcommit cancellation check: the acknowledged original ID is immutable.
        return MemoryV1InstalledReceipt(originalMemoryID: freshID, idempotencyKey: key, originalPin: running.pin,
                                        originalLaunchID: running.launchID)
    }

    /// Performs exactly one ID-specific fetch; no creation, content lookup fallback or repair.
    public func containsOriginal(_ original: MemoryV1InstalledReceipt,
                                 session: MemoryV1InstalledSession) async throws -> Bool {
        try authorize(session, writing: false)
        try Task.checkCancellation()
        guard original.version == 1, original.originalPin == running.pin else {
            throw MemoryV1InstalledFailure.receiptMismatch
        }
        do {
            guard let row = try await container.fetch(id: original.originalMemoryID) else { return false }
            return try receipt(for: row, key: original.idempotencyKey) == original
        } catch is CancellationError { throw CancellationError() }
        catch let failure as MemoryV1InstalledFailure { throw failure }
        catch { throw MemoryV1InstalledFailure.storageUnavailable }
    }

    /// Session authority is never derived from agent attribution or serialized caller data.
    private func authorize(_ session: MemoryV1InstalledSession, writing: Bool) throws {
        guard session == authorizedSession, !writing || session.grant == .syntheticExercise else {
            throw MemoryV1InstalledFailure.unauthorized
        }
    }

    /// Validates the complete durable synthetic contract before exposing a receipt.
    private func receipt(for row: AnimaEpisodicRecordSnapshot, key: UUID) throws -> MemoryV1InstalledReceipt {
        let encoding = try Self.encoding(for: row)
        // Launch continuity lives in the last tag for both encodings; infer-alias prepends `infer-write`.
        guard let launchTag = row.tags.last, launchTag.hasPrefix("launch:"),
              let originalLaunchID = UUID(uuidString: String(launchTag.dropFirst(7))) else {
            throw MemoryV1InstalledFailure.receiptMismatch
        }
        let write = try Self.writeFields(encoding: encoding)
        guard row.narrative == Self.narrative(key), row.contentHash == CaptureService.contentHash(for: row.narrative),
              row.project == Self.scope, row.agent == Self.scope, row.provenance == write.provenance,
              row.visibility == VisibilityClass.private.rawValue,
              row.tags == tags(key, originalLaunchID: originalLaunchID, encoding: encoding),
              row.materializedPath == nil else { throw MemoryV1InstalledFailure.receiptMismatch }
        return MemoryV1InstalledReceipt(originalMemoryID: row.id, idempotencyKey: key, originalPin: running.pin,
                                        originalLaunchID: originalLaunchID)
    }

    private static let scope = "memory-capability-check"
    private static let capabilityCheckProvenance = "memory.store/installed-check-v1"

    /// Existing-field provenance/tag prefixes for each installed encoding.
    private static func writeFields(encoding: MemoryV1InstalledEncoding) throws -> (provenance: String, kindTags: [String]) {
        switch encoding {
        case .capabilityCheck:
            return (capabilityCheckProvenance, [])
        case .inferAliasDeprecated:
            guard let semantics = MemoryClientWriteSemantics(capabilityID: MemoryCompatibilityAlias.inferWrite.rawValue),
                  semantics.kind == .inferAliasDeprecated else {
                throw MemoryV1InstalledFailure.invalidRequest
            }
            return (semantics.provenance, semantics.tags)
        }
    }

    /// Infers encoding from durable provenance; unknown provenance fails closed.
    private static func encoding(for row: AnimaEpisodicRecordSnapshot) throws -> MemoryV1InstalledEncoding {
        if row.provenance == capabilityCheckProvenance { return .capabilityCheck }
        if row.provenance == MemoryCompatibilityAlias.inferWrite.rawValue,
           row.tags.first == "infer-write" {
            return .inferAliasDeprecated
        }
        throw MemoryV1InstalledFailure.receiptMismatch
    }

    /// Uses only a synthetic UUID; no user text or discovered operational information enters this row.
    private static func narrative(_ key: UUID) -> String { "Synthetic private memory capability check \(key.uuidString)." }

    /// Versioned existing-field encoding is explicit in the ADR; it never changes the model schema.
    private func tags(_ key: UUID, originalLaunchID: UUID, encoding: MemoryV1InstalledEncoding) -> [String] {
        let continuity = [
            "memory-capability-check-v1", "key:\(key.uuidString)", "store:\(running.pin.storeID.uuidString)",
            "binary:\(running.pin.build.binarySHA256)", "revision:\(running.pin.build.revision)",
            "launch:\(originalLaunchID.uuidString)",
        ]
        switch encoding {
        case .capabilityCheck:
            return continuity
        case .inferAliasDeprecated:
            return ["infer-write"] + continuity
        }
    }
}
