import Foundation
import MemoryKit
import Testing
@testable import AndromedaHomeCore

/// These are source-authored scratch/protocol checks, not installed or restart acceptance.
@Suite("Memory app-owned capability lifecycle")
@MainActor
struct MemoryV1AppLifecycleTests {
    /// Missing trust/container must not open an authority or turn syntax-valid DTOs into readiness.
    @Test func missingActivationRemainsNotReady() async throws {
        let lifecycle = MemoryV1AppLifecycle()
        try lifecycle.activate(appOwnedContainer: nil, trusted: nil)
        #expect(lifecycle.state == .notReady)
        await #expect(throws: MemoryV1InstalledFailure.notReady) {
            try await lifecycle.perform(.exercise(expected: Self.identity().pin, key: UUID()))
        }
        await lifecycle.shutdown()
        #expect(lifecycle.state == .stopped)
    }

    /// A container already supplied by a client cannot bypass the native adapter's disk-only gate.
    @Test func ephemeralActivationIsRejected() throws {
        let lifecycle = MemoryV1AppLifecycle()
        let container = try SwiftDataContainer.createInMemory()
        #expect(throws: MemoryV1InstalledFailure.notReady) {
            try lifecycle.activate(appOwnedContainer: container, trusted: Self.activation())
        }
        #expect(lifecycle.state == .notReady)
    }

    /// Bind the exact explicit scratch actor, perform a missing-original read, and stop. No capture,
    /// repair, replay or second factory is available to turn this miss into a successful observation.
    @Test func existingMissIsReadOnlyAndStopRejectsAdmission() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try SwiftDataContainer.createOnDisk(at: directory.appendingPathComponent("scratch.store"))
        let lifecycle = MemoryV1AppLifecycle()
        try lifecycle.activate(appOwnedContainer: container, trusted: Self.activation())
        let original = MemoryV1InstalledReceipt(
            originalMemoryID: UUID(), idempotencyKey: UUID(), originalPin: try Self.identity().pin,
            originalLaunchID: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        )
        let request = MemoryV1InstalledRequest.verifyExisting(original: original, previousLaunchID: original.originalLaunchID)
        #expect(lifecycle.state == .ready)
        await #expect(throws: MemoryV1InstalledFailure.existingMemoryMissing) { try await lifecycle.perform(request) }
        #expect(try await container.count() == 0)
        #expect(lifecycle.state == .ready)
        #expect(lifecycle.lastEvent?.outcome == .failed(.existingMemoryMissing))
        await lifecycle.shutdown()
        #expect(lifecycle.state == .stopped)
        await #expect(throws: MemoryV1InstalledFailure.stopped) { try await lifecycle.perform(request) }
        #expect(try await container.count() == 0)
    }

    /// Synthetic syntax only: this helper deliberately provides no installed build/store attestation.
    private static func identity() throws -> MemoryV1InstalledIdentity {
        let build = try MemoryV1RunningBuild(binarySHA256: String(repeating: "a", count: 64), revision: String(repeating: "b", count: 40))
        return MemoryV1InstalledIdentity(
            pin: MemoryV1InstalledPin(build: build, storeID: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!),
            launchID: UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        )
    }

    /// Tests explicitly inject a synthetic read-only session and inert telemetry, not app credentials.
    private static func activation() throws -> MemoryV1AppActivation {
        MemoryV1AppActivation(
            runningIdentity: try identity(),
            session: MemoryV1InstalledSession(authenticatedPrincipalID: UUID(), grant: .existingReadOnly),
            telemetry: { _ in }
        )
    }

    /// Runtime composition stays inert (`notReady`) and starts no Unix socket when the store is unprovisioned.
    @Test func runtimeTransportStaysNotReadyWhenStoreUnprovisioned() async throws {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("home-mv1-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("unprovisioned-scratch.store")
        let endpoint = MemoryV1TransportEndpoint(directory: dir.appendingPathComponent("mv1", isDirectory: true))
        let fixedBuild = try Self.identity().pin.build
        let config = MemoryV1AppTransportConfiguration(
            expectedBundleIdentifier: "com.andromeda.home",
            endpoint: endpoint,
            resolveStoreID: { _ in nil },
            resolveRunningBuild: { fixedBuild }
        )
        let model = AndromedaHomeModel(runtimeInstalledTransport: config)
        model.memory = AndromedaMemorySession(storePath: storeURL.path)
        await model.bootstrap()

        #expect(model.installedMemory.state == .notReady)
        #expect(!FileManager.default.fileExists(atPath: endpoint.socketURL.path))
        #expect(!FileManager.default.fileExists(atPath: endpoint.tokenURL.path))
        await model.shutdown()
    }

    /// When store identity and running build resolve, `AndromedaHomeModel` activates its local Unix
    /// transport, serves an authenticated read-only miss without mutating the store, and tears down
    /// the transport files during `shutdown()`.
    @Test func runtimeTransportActivatesServesClientAndShutdownRemovesSocket() async throws {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("home-mv1-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("home-scratch.store")
        let endpoint = MemoryV1TransportEndpoint(directory: dir.appendingPathComponent("mv1", isDirectory: true))
        let fixedIdentity = try Self.identity()

        let config = MemoryV1AppTransportConfiguration(
            expectedBundleIdentifier: "com.andromeda.home",
            endpoint: endpoint,
            resolveStoreID: { _ in fixedIdentity.pin.storeID },
            resolveRunningBuild: { fixedIdentity.pin.build },
            makeLaunchID: { fixedIdentity.launchID }
        )
        let model = AndromedaHomeModel(runtimeInstalledTransport: config)
        model.memory = AndromedaMemorySession(storePath: storeURL.path)
        await model.bootstrap()

        #expect(model.installedMemory.state == .ready)
        #expect(FileManager.default.fileExists(atPath: endpoint.socketURL.path))
        #expect(FileManager.default.fileExists(atPath: endpoint.tokenURL.path))

        let client = MemoryV1UnixClient(endpoint: endpoint)
        let receipt = MemoryV1InstalledReceipt(
            originalMemoryID: UUID(),
            idempotencyKey: UUID(),
            originalPin: fixedIdentity.pin,
            originalLaunchID: UUID()
        )
        await #expect(throws: MemoryV1InstalledFailure.existingMemoryMissing) {
            try await client.perform(.verifyExisting(original: receipt, previousLaunchID: receipt.originalLaunchID))
        }

        await model.shutdown()
        #expect(model.installedMemory.state == .stopped)
        #expect(!FileManager.default.fileExists(atPath: endpoint.socketURL.path))
        #expect(!FileManager.default.fileExists(atPath: endpoint.tokenURL.path))
    }
}
