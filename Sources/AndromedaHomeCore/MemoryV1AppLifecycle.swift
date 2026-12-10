import Foundation
import MemoryKit
import Observation
import OSLog

/// Trusted composition input, never decoded from CLI arguments, attribution, or environment.
/// DTO validity is not attestation: build provenance, persisted store identity, and authentication
/// must be independently established before supplying this value. No default identity exists.
public struct MemoryV1AppActivation: Sendable {
    public let runningIdentity: MemoryV1InstalledIdentity
    public let session: MemoryV1InstalledSession
    public let telemetry: @Sendable (MemoryV1InstalledEvent) -> Void

    /// Supplies existing launch/store authority without provisioning or opening a store.
    public init(runningIdentity: MemoryV1InstalledIdentity, session: MemoryV1InstalledSession,
                telemetry: @escaping @Sendable (MemoryV1InstalledEvent) -> Void) {
        self.runningIdentity = runningIdentity
        self.session = session
        self.telemetry = telemetry
    }
}

/// Runtime composition policy for binding an attested installed Home bundle to its local transport.
/// Tests omit this configuration (`nil`) so no security check or Unix socket is started implicitly.
public struct MemoryV1AppTransportConfiguration: Sendable {
    public let expectedBundleIdentifier: String?
    public let endpoint: MemoryV1TransportEndpoint?
    public let resolveStoreID: @Sendable (URL) throws -> UUID?
    public let resolveRunningBuild: @Sendable () throws -> MemoryV1RunningBuild
    public let makeLaunchID: @Sendable () -> UUID

    public init(
        expectedBundleIdentifier: String? = "com.andromeda.home",
        endpoint: MemoryV1TransportEndpoint? = MemoryV1TransportEndpoint.defaultForCurrentUser(),
        resolveStoreID: (@Sendable (URL) throws -> UUID?)? = nil,
        resolveRunningBuild: (@Sendable () throws -> MemoryV1RunningBuild)? = nil,
        makeLaunchID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.endpoint = endpoint
        self.resolveStoreID = resolveStoreID ?? { storeURL in
            try MemoryV1StoreIdentityStore.load(for: storeURL)
        }
        self.resolveRunningBuild = resolveRunningBuild ?? {
            try MemoryV1BuildAttestation.currentRunningBuild(expectedBundleIdentifier: expectedBundleIdentifier)
        }
        self.makeLaunchID = makeLaunchID
    }
}

/// Visible Home owner for installed admission and request lifetime, not a transport or second store.
@MainActor
@Observable
public final class MemoryV1AppLifecycle: MemoryV1InstalledClient {
    public enum State: Sendable, Equatable { case notReady, ready, operating, stopped }
    public private(set) var state: State = .notReady
    public private(set) var lastEvent: MemoryV1InstalledEvent?
    @ObservationIgnored private var capability: MemoryV1InstalledCapability?
    @ObservationIgnored private var requestTask: Task<MemoryV1InstalledObservation, any Error>?
    @ObservationIgnored private var stopAdmission: (@Sendable () async -> Void)?
    private static let logger = Logger(subsystem: "com.andromeda.home", category: "memory-capability")

    /// Starts inert; construction cannot select a store, authenticate a caller, or enable transport.
    public init() {}

    /// Finite client-safe status for the existing visible status/control surface.
    public var statusLabel: String {
        switch state {
        case .notReady: "Memory check: NOT READY — trusted identity and app transport required"
        case .ready: "Memory check: READY — app-owned authority; transport not implied"
        case .operating: "Memory check: OPERATING"
        case .stopped: "Memory check: STOPPED"
        }
    }

    /// Last operation evidence is separate from readiness and cannot expose row/build/store IDs.
    public var lastOutcomeLabel: String {
        guard let lastEvent else { return "No memory check performed" }
        switch lastEvent.outcome {
        case .completed: return "Last memory check completed"
        case .cancelled: return "Last memory check cancelled"
        case .failed(let failure): return "Last memory check failed: \(failure.rawValue)"
        }
    }

    /// Binds once to the session's exact already-open disk actor after trusted composition is ready.
    /// Missing inputs remain notReady; no fallback, metadata migration, or authority substitution occurs.
    public func activate(appOwnedContainer: SwiftDataContainer?, trusted: MemoryV1AppActivation?) throws {
        guard state == .notReady else { throw MemoryV1InstalledFailure.stopped }
        guard let appOwnedContainer, let trusted else { return }
        let authority = try MemoryV1SwiftDataAuthority(
            appOwnedContainer: appOwnedContainer, runningIdentity: trusted.runningIdentity, session: trusted.session
        )
        capability = MemoryV1InstalledCapability(
            authority: authority, session: trusted.session, trustedIdentity: trusted.runningIdentity.pin,
            telemetry: trusted.telemetry
        )
        state = .ready
        Self.logger.info("memory_check state=ready")
    }

    /// Owns a single admitted request task; callers cannot gain a raw authority or bypass shutdown.
    /// A future authenticated finite transport must delegate here and stop its own admission first.
    public func perform(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation {
        guard state != .stopped else { throw MemoryV1InstalledFailure.stopped }
        guard requestTask == nil else { throw MemoryV1InstalledFailure.busy }
        guard let capability, state == .ready else { throw MemoryV1InstalledFailure.notReady }
        try Task.checkCancellation()
        state = .operating
        let task = Task { try await capability.perform(request) }
        requestTask = task
        defer {
            requestTask = nil
            if state != .stopped { state = .ready }
        }
        do {
            let observation = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            lastEvent = await capability.lastEvent
            Self.logger.info("memory_check outcome=completed")
            return observation
        } catch {
            lastEvent = await capability.lastEvent
            Self.logger.info("memory_check outcome=not_completed")
            throw error
        }
    }

    /// Registers a transport admission-stop closure invoked before capability teardown on shutdown.
    public func attachTransportStop(_ stop: @escaping @Sendable () async -> Void) {
        guard state != .stopped else {
            Task { await stop() }
            return
        }
        stopAdmission = stop
    }

    /// Closes admission before suspension, stops transport admission, stops capability admission,
    /// cancels and joins owned work, then releases authority. No timeout pretends a noncooperative
    /// dependency has terminated.
    public func shutdown() async {
        state = .stopped
        let transportStop = stopAdmission
        stopAdmission = nil
        if let transportStop {
            await transportStop()
        }
        let active = requestTask
        await capability?.shutdown()
        active?.cancel()
        if let active { _ = await active.result }
        requestTask = nil
        capability = nil
        Self.logger.info("memory_check state=stopped")
    }
}
