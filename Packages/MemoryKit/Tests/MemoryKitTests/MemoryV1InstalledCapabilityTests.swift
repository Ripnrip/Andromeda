import Foundation
import Testing
@testable import MemoryKit

/// All identities below are synthetic. Protocol spies and scratch reopen tests are not installed
/// app, build-attestation, restart, power-loss durability, replication, or live-store evidence.
@Suite("Memory v1 installed capability protocol")
struct MemoryV1InstalledCapabilityTests {
    private static let key = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    private static let memory = UUID(uuidString: "20000000-0000-4000-8000-000000000001")!
    private static let store = UUID(uuidString: "30000000-0000-4000-8000-000000000001")!
    private static let launch = UUID(uuidString: "40000000-0000-4000-8000-000000000001")!
    private static let nextLaunch = UUID(uuidString: "50000000-0000-4000-8000-000000000001")!
    private static let principal = UUID(uuidString: "60000000-0000-4000-8000-000000000001")!

    /// Supplies deterministic validated representation, explicitly not trusted build provenance.
    private static func pin() throws -> MemoryV1InstalledPin {
        .init(build: try .init(binarySHA256: String(repeating: "a", count: 64),
                              revision: String(repeating: "b", count: 40)), storeID: store)
    }

    /// Makes trusted-composition fixtures without allowing session authority in wire input.
    private static func session(_ grant: MemoryV1InstalledSession.Grant = .syntheticExercise) -> MemoryV1InstalledSession {
        .init(authenticatedPrincipalID: principal, grant: grant)
    }

    /// Preserves one immutable original ID across protocol calls and scratch reopen fixtures.
    private static func receipt() throws -> MemoryV1InstalledReceipt {
        .init(originalMemoryID: memory, idempotencyKey: key, originalPin: try pin(), originalLaunchID: launch)
    }

    /// A full exercise performs one capture, one ID-read, and only the explicitly authorized replay.
    /// The assertions pin resource counts as well as immutable original memory/build/store identity.
    @Test func exerciseKeepsOriginalAndBoundsReplay() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        let observation = try await capability.perform(.exercise(expected: Self.pin(), key: Self.key, allowReplay: true))
        #expect(observation.original == (try Self.receipt()))
        #expect(observation.replayVerified)
        #expect(await spy.calls() == Calls(identities: 2, retains: 2, reads: 1))
        #expect(await capability.status() == .ready)
    }

    /// Existing verification uses a new synthetic launch and a read-only trusted grant. The spy
    /// counts prove no retain/replay is reachable from this operation, even when the row exists.
    @Test func existingReadHasNoWritePath() async throws {
        let original = try Self.receipt()
        let spy = Authority(original: original, launchID: Self.nextLaunch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(.existingReadOnly), trustedIdentity: Self.pin())
        let observed = try await capability.perform(.verifyExisting(original: original, previousLaunchID: Self.launch))
        #expect(observed.original == original)
        #expect(!observed.replayVerified)
        #expect(await spy.calls() == Calls(identities: 2, retains: 0, reads: 1))
    }

    /// A missing original must remain a miss: the spy offers a working retain implementation,
    /// so zero calls to it demonstrates the service does not manufacture a pass by repairing.
    @Test func existingMissNeverRepairs() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.nextLaunch, found: false)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(.existingReadOnly), trustedIdentity: Self.pin())
        await #expect(throws: MemoryV1InstalledFailure.existingMemoryMissing) {
            try await capability.perform(.verifyExisting(original: Self.receipt(), previousLaunchID: Self.launch))
        }
        #expect(await spy.calls() == Calls(identities: 1, retains: 0, reads: 1))
    }

    /// An operator's restart assertion is not sufficient: the actual launch token must differ.
    /// The refusal occurs before even the original-ID lookup, and cannot initiate a restart.
    @Test func sameLaunchIsNotRestartEvidence() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        await #expect(throws: MemoryV1InstalledFailure.restartNotObserved) {
            try await capability.perform(.verifyExisting(original: Self.receipt(), previousLaunchID: Self.launch))
        }
        #expect(await spy.calls() == Calls(identities: 1, retains: 0, reads: 0))
    }

    /// A forged report can change both its previous-launch field and receipt launch, but cannot
    /// change the durable authority's original. Verification still reads once and never repairs.
    @Test func reportedLaunchCannotReplaceDurableOriginal() async throws {
        let original = try Self.receipt()
        let forged = MemoryV1InstalledReceipt(originalMemoryID: original.originalMemoryID,
                                              idempotencyKey: original.idempotencyKey,
                                              originalPin: original.originalPin, originalLaunchID: Self.key)
        let spy = Authority(original: original, launchID: Self.nextLaunch)
        let capability = MemoryV1InstalledCapability(authority: spy, session: Self.session(.existingReadOnly),
                                                     trustedIdentity: original.originalPin)
        await #expect(throws: MemoryV1InstalledFailure.existingMemoryMissing) {
            try await capability.perform(.verifyExisting(original: forged, previousLaunchID: Self.key))
        }
        #expect(await spy.calls() == Calls(identities: 1, retains: 0, reads: 1))
    }

    /// Caller opt-in and expected pin cannot elevate an authenticated read-only session to write.
    /// No authority methods should run when the trusted session lacks the synthetic-write grant.
    @Test func readOnlyGrantCannotExercise() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(.existingReadOnly), trustedIdentity: Self.pin())
        await #expect(throws: MemoryV1InstalledFailure.unauthorized) {
            try await capability.perform(.exercise(expected: Self.pin(), key: Self.key))
        }
        #expect(await spy.calls() == Calls())
    }

    /// Request identity is only an expectation, never the source of trusted store authority.
    /// A different store UUID fails before observation, capture, or read calls.
    @Test func requestCannotSelectAnotherStore() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch)
        let pin = try Self.pin()
        let changed = MemoryV1InstalledPin(build: pin.build, storeID: Self.key)
        let capability = MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: pin)
        await #expect(throws: MemoryV1InstalledFailure.identityMismatch) {
            try await capability.perform(.exercise(expected: changed, key: Self.key))
        }
        #expect(await spy.calls() == Calls())
    }

    /// A same-key replay that returns another memory ID is not idempotency, even if build and
    /// store strings are identical. The service rejects it rather than replacing the original.
    @Test func replayCannotReplaceOriginalID() async throws {
        let original = try Self.receipt()
        let other = MemoryV1InstalledReceipt(originalMemoryID: Self.store, idempotencyKey: Self.key,
                                             originalPin: original.originalPin, originalLaunchID: Self.launch)
        let spy = Authority(original: original, launchID: Self.launch, replay: other)
        let capability = MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: original.originalPin)
        await #expect(throws: MemoryV1InstalledFailure.receiptMismatch) {
            try await capability.perform(.exercise(expected: original.originalPin, key: Self.key, allowReplay: true))
        }
        #expect(await spy.calls() == Calls(identities: 1, retains: 2, reads: 1))
    }

    /// Identity is re-observed after suspension; a changed launch during one operation cannot be
    /// accepted as a coherent running authority. The test changes only the second identity call.
    @Test func identityCannotChangeMidOperation() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch, finalLaunch: Self.nextLaunch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        await #expect(throws: MemoryV1InstalledFailure.identityMismatch) {
            try await capability.perform(.exercise(expected: Self.pin(), key: Self.key))
        }
    }

    /// Continuation-driven suspension (not timing sleeps) proves actor reentrancy cannot admit
    /// concurrent requests. Explicit shutdown blocks subsequent mutation after the identity await.
    @Test func boundedAdmissionAndShutdown() async throws {
        let gate = Gate()
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch, gate: gate)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        let request = try MemoryV1InstalledRequest.exercise(expected: Self.pin(), key: Self.key)
        let first = Task { try await capability.perform(request) }
        await gate.waitUntilEntered()
        #expect(await capability.status() == .operating)
        await #expect(throws: MemoryV1InstalledFailure.busy) { try await capability.perform(request) }
        await capability.shutdown()
        await gate.release()
        await #expect(throws: MemoryV1InstalledFailure.stopped) { try await first.value }
        await #expect(throws: MemoryV1InstalledFailure.stopped) { try await capability.perform(request) }
        #expect(await spy.calls() == Calls(identities: 1, retains: 0, reads: 0))
        #expect(await capability.status() == .stopped)
    }

    /// Cancellation is injected before service admission. A controllable gate guarantees the
    /// task is cancelled before it reaches the capability, with no scheduling/sleep assumption.
    @Test func preCancelledRequestHasNoAuthorityEffects() async throws {
        let gate = Gate()
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        let request = try MemoryV1InstalledRequest.exercise(expected: Self.pin(), key: Self.key)
        let operation = Task { await gate.enter(); return try await capability.perform(request) }
        await gate.waitUntilEntered()
        operation.cancel()
        await gate.release()
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(await spy.calls() == Calls())
    }

    /// A malicious provider error contains a synthetic diagnostic marker. The public service
    /// must throw a finite failure category, not carry this arbitrary string across the curtain.
    @Test func injectedDiagnosticsAreFinite() async throws {
        let spy = try Authority(original: Self.receipt(), launchID: Self.launch, failIdentity: true)
        let capability = try MemoryV1InstalledCapability(authority: spy, session: Self.session(), trustedIdentity: Self.pin())
        await #expect(throws: MemoryV1InstalledFailure.storageUnavailable) {
            try await capability.perform(.exercise(expected: Self.pin(), key: Self.key))
        }
        #expect(await spy.calls() == Calls(identities: 1, retains: 0, reads: 0))
    }

    /// A fetch that fails before storeMemory has not committed a row. That must stay storageUnavailable.
    /// Cancellation from the same pre-write read must stay cancellation. Neither path may insert.
    @Test func preStoreFetchFailureIsNotAmbiguous() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memory-prestore-fetch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Scratch pre-store fetch fixture cleanup failed.") }
        }
        let container = try SwiftDataContainer.createOnDisk(at: directory.appendingPathComponent("fixture.store"))
        let identity = try MemoryV1InstalledIdentity(pin: Self.pin(), launchID: Self.launch)
        let session = Self.session()
        let failed = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: container, runningIdentity: identity, session: session,
            preStoreContentHashFetch: { _ in throw PreStoreFetchFailure() }
        )
        await #expect(throws: MemoryV1InstalledFailure.storageUnavailable) {
            try await failed.retainSynthetic(key: Self.key, session: session, encoding: .capabilityCheck)
        }
        let cancelled = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: container, runningIdentity: identity, session: session,
            preStoreContentHashFetch: { _ in throw CancellationError() }
        )
        await #expect(throws: CancellationError.self) {
            try await cancelled.retainSynthetic(key: Self.key, session: session, encoding: .capabilityCheck)
        }
        #expect(try await container.count() == 0)
    }

    /// Both native construction and wire decoding reject arbitrary revision/error strings.
    /// The versioned request is decoded from typed fixture bytes, not assembled JSON text.
    @Test func malformedIdentityAndFutureRequestFailClosed() throws {
        #expect(throws: MemoryV1InstalledFailure.invalidRequest) {
            try MemoryV1RunningBuild(binarySHA256: "diagnostic-marker", revision: "working-tree")
        }
        let badBuild = InvalidBuild(binarySHA256: String(repeating: "a", count: 64), revision: "synthetic-marker")
        let bytes = try JSONEncoder().encode(badBuild)
        #expect(throws: MemoryV1InstalledFailure.invalidRequest) { try JSONDecoder().decode(MemoryV1RunningBuild.self, from: bytes) }
        let fixture = InvalidRequest(version: 2, operation: .exercise, expected: try Self.pin(), idempotencyKey: Self.key,
                                     original: nil, previousLaunchID: nil, allowReplay: false)
        let decoded = try JSONDecoder().decode(MemoryV1InstalledRequest.self, from: JSONEncoder().encode(fixture))
        #expect(throws: MemoryV1InstalledFailure.unsupportedVersion) { try decoded.validate() }
        let invalidRead = InvalidRequest(version: 1, operation: .verifyExisting, expected: try Self.pin(),
                                        idempotencyKey: Self.key, original: try Self.receipt(), previousLaunchID: Self.launch, allowReplay: true)
        let read = try JSONDecoder().decode(MemoryV1InstalledRequest.self, from: JSONEncoder().encode(invalidRead))
        #expect(throws: MemoryV1InstalledFailure.invalidRequest) { try read.validate() }
    }

    /// This is a scratch SwiftData reopen test, not installed acceptance. One existing app-owned
    /// container is injected; after reopen the read-only capability finds exactly the original ID.
    /// A separately permitted same-key exercise returns that ID without inserting another row.
    @Test func scratchReopenPreservesDurableOriginalReceipt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memory-installed-protocol-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Scratch installed-protocol fixture cleanup failed.") }
        }
        let url = directory.appendingPathComponent("fixture.store")
        let pin = try Self.pin()
        let initial = try await Self.captureScratch(at: url, pin: pin)
        let reopened = try SwiftDataContainer.createOnDisk(at: url)
        let session = Self.session(.existingReadOnly)
        let identity = MemoryV1InstalledIdentity(pin: pin, launchID: Self.nextLaunch)
        let authority = try MemoryV1SwiftDataAuthority(appOwnedContainer: reopened, runningIdentity: identity, session: session)
        let capability = MemoryV1InstalledCapability(authority: authority, session: session, trustedIdentity: pin)
        let read = try await capability.perform(.verifyExisting(original: initial.original, previousLaunchID: initial.identity.launchID))
        #expect(read.original == initial.original)
        #expect(try await reopened.count() == 1)
        let row = try #require(try await reopened.fetch(id: initial.original.originalMemoryID))
        #expect(row.visibility == VisibilityClass.private.rawValue)
        #expect(row.materializedPath == nil)
        let writer = Self.session()
        let writerAuthority = try MemoryV1SwiftDataAuthority(appOwnedContainer: reopened, runningIdentity: identity, session: writer,
                                                            makeID: { Self.store })
        let replayed = try await writerAuthority.retainSynthetic(
            key: Self.key, session: writer, encoding: .capabilityCheck
        )
        #expect(replayed == initial.original)
        #expect(try await reopened.count() == 1)
    }

    /// Installed alias encoding persists ADR provenance/tags, stays private, and never fans out.
    /// Scratch reopen + verify-existing proves the durable row survives a distinct launch ID.
    @Test func inferAliasEncodingSurvivesScratchReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memory-infer-alias-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Scratch infer-alias fixture cleanup failed.") }
        }
        let url = directory.appendingPathComponent("fixture.store")
        let pin = try Self.pin()
        let container = try SwiftDataContainer.createOnDisk(at: url)
        let writerSession = Self.session()
        let writerIdentity = MemoryV1InstalledIdentity(pin: pin, launchID: Self.launch)
        let writer = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: container, runningIdentity: writerIdentity, session: writerSession,
            makeID: { Self.memory }
        )
        let capability = MemoryV1InstalledCapability(
            authority: writer, session: writerSession, trustedIdentity: pin
        )
        let written = try await capability.perform(
            .exercise(expected: pin, key: Self.key, allowReplay: false, encoding: .inferAliasDeprecated)
        )
        #expect(try await container.count() == 1)
        let row = try #require(try await container.fetch(id: written.original.originalMemoryID))
        #expect(row.provenance == "infer.write")
        #expect(row.tags.first == "infer-write")
        #expect(row.visibility == VisibilityClass.private.rawValue)
        #expect(row.materializedPath == nil)

        let reopened = try SwiftDataContainer.createOnDisk(at: url)
        let readerSession = Self.session(.existingReadOnly)
        let readerIdentity = MemoryV1InstalledIdentity(pin: pin, launchID: Self.nextLaunch)
        let reader = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: reopened, runningIdentity: readerIdentity, session: readerSession
        )
        let readerCapability = MemoryV1InstalledCapability(
            authority: reader, session: readerSession, trustedIdentity: pin
        )
        let verified = try await readerCapability.perform(
            .verifyExisting(original: written.original, previousLaunchID: Self.launch)
        )
        #expect(verified.original == written.original)
        let reread = try #require(try await reopened.fetch(id: written.original.originalMemoryID))
        #expect(reread.provenance == "infer.write")
        #expect(reread.tags.first == "infer-write")
        #expect(reread.materializedPath == nil)
    }

    /// Historical request bytes without `encoding` still decode as the capability-check contract.
    @Test func missingEncodingDefaultsToCapabilityCheck() throws {
        let legacy = InvalidRequest(
            version: 1, operation: .exercise, expected: try Self.pin(), idempotencyKey: Self.key,
            original: nil, previousLaunchID: nil, allowReplay: false
        )
        let decoded = try JSONDecoder().decode(
            MemoryV1InstalledRequest.self, from: JSONEncoder().encode(legacy)
        )
        #expect(decoded.encoding == .capabilityCheck)
        try decoded.validate()
    }

    /// An ephemeral memory-chain-style authority cannot be promoted into this native installed
    /// adapter, even with syntactically valid synthetic build/store identity DTOs.
    @Test func ephemeralContainerCannotMasqueradeAsDiskAuthority() throws {
        let container = try SwiftDataContainer.createInMemory()
        let identity = try MemoryV1InstalledIdentity(pin: Self.pin(), launchID: Self.launch)
        #expect(throws: MemoryV1InstalledFailure.notReady) {
            try MemoryV1SwiftDataAuthority(appOwnedContainer: container, runningIdentity: identity, session: Self.session())
        }
    }

    /// Writer references are scoped separately from the reader; no default path factory is used.
    private static func captureScratch(at url: URL, pin: MemoryV1InstalledPin) async throws -> MemoryV1InstalledObservation {
        let container = try SwiftDataContainer.createOnDisk(at: url)
        let session = Self.session()
        let identity = MemoryV1InstalledIdentity(pin: pin, launchID: launch)
        let authority = try MemoryV1SwiftDataAuthority(appOwnedContainer: container, runningIdentity: identity, session: session,
                                                      makeID: { memory })
        let capability = MemoryV1InstalledCapability(authority: authority, session: session, trustedIdentity: pin)
        return try await capability.perform(.exercise(expected: pin, key: key, allowReplay: true))
    }

    private struct InvalidBuild: Encodable { let binarySHA256: String; let revision: String }
    private struct InvalidRequest: Encodable {
        let version: Int
        let operation: MemoryV1InstalledOperation
        let expected: MemoryV1InstalledPin
        let idempotencyKey: UUID
        let original: MemoryV1InstalledReceipt?
        let previousLaunchID: UUID?
        let allowReplay: Bool
    }
    private struct Calls: Equatable, Sendable {
        var identities = 0
        var retains = 0
        var reads = 0
    }
    private struct Diagnostic: Error { let marker = "synthetic-private-diagnostic-marker" }
    private struct PreStoreFetchFailure: Error, Sendable {}

    /// Actor spy has no persistence, transport, provider, environment or default-store access.
    private actor Authority: MemoryV1InstalledAuthority {
        let original: MemoryV1InstalledReceipt
        let launchID: UUID
        let found: Bool
        let replay: MemoryV1InstalledReceipt?
        let finalLaunch: UUID?
        let gate: Gate?
        let failIdentity: Bool
        var counts = Calls()

        /// Injects every change in authority behavior rather than consulting live state.
        init(original: MemoryV1InstalledReceipt, launchID: UUID, found: Bool = true,
             replay: MemoryV1InstalledReceipt? = nil, finalLaunch: UUID? = nil, gate: Gate? = nil,
             failIdentity: Bool = false) {
            self.original = original; self.launchID = launchID; self.found = found
            self.replay = replay; self.finalLaunch = finalLaunch; self.gate = gate; self.failIdentity = failIdentity
        }

        /// Suspends only at an explicit deterministic gate; payload errors are synthetic.
        func identity(session: MemoryV1InstalledSession) async throws -> MemoryV1InstalledIdentity {
            counts.identities += 1
            if failIdentity { throw Diagnostic() }
            if let gate { await gate.enter() }
            return .init(pin: original.originalPin, launchID: counts.identities > 1 ? (finalLaunch ?? launchID) : launchID)
        }

        /// Counts mutation attempts; deliberately offers a different replay ID for one negative case.
        func retainSynthetic(
            key: UUID,
            session: MemoryV1InstalledSession,
            encoding: MemoryV1InstalledEncoding
        ) -> MemoryV1InstalledReceipt {
            _ = encoding
            counts.retains += 1
            return counts.retains > 1 ? (replay ?? original) : original
        }

        /// Simulates only an original-ID lookup; the service must not call retain on false.
        func containsOriginal(_ receipt: MemoryV1InstalledReceipt, session: MemoryV1InstalledSession) -> Bool {
            counts.reads += 1
            return found && receipt == original
        }

        /// Returns bounded value counters without exposing fixture payloads.
        func calls() -> Calls { counts }
    }

    /// A one-shot continuation gate supplies deterministic ordering without sleeps or a timer.
    private actor Gate {
        var entered = false
        var released = false
        var waiter: CheckedContinuation<Void, Never>?
        var observer: CheckedContinuation<Void, Never>?

        /// Signals entry before suspending; a released gate is a no-op on subsequent calls.
        func enter() async {
            entered = true
            observer?.resume(); observer = nil
            guard !released else { return }
            await withCheckedContinuation { waiter = $0 }
        }

        /// Lets the test wait for the exact protocol suspension point, not elapsed time.
        func waitUntilEntered() async {
            guard !entered else { return }
            await withCheckedContinuation { observer = $0 }
        }

        /// Releases the owned suspended task once; no unstructured continuation remains.
        func release() { released = true; waiter?.resume(); waiter = nil }
    }
}
