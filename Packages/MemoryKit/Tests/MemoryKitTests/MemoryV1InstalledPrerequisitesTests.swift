import CryptoKit
import Foundation
import Testing
@testable import MemoryKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Focused unit tests for the installed-memory activation prerequisites:
/// - `MemoryV1StoreIdentityStore` (NSStoreUUID-pinned explicit sidecar)
/// - `MemoryV1BuildAttestation` (signed bundle verification and tamper detection)
/// - `MemoryV1UnixServer` / `MemoryV1UnixClient` (same-user authenticated local transport)
@Suite("Memory v1 installed prerequisites")
struct MemoryV1InstalledPrerequisitesTests {
    private static let fixedBuild = try! MemoryV1RunningBuild(
        binarySHA256: String(repeating: "a", count: 64),
        revision: String(repeating: "b", count: 40)
    )
    private static let fixedStoreID = UUID(uuidString: "30000000-0000-4000-8000-000000000099")!
    private static let fixedLaunchID = UUID(uuidString: "40000000-0000-4000-8000-000000000099")!
    private static let fixedKey = UUID(uuidString: "10000000-0000-4000-8000-000000000099")!
    private static let fixedMemoryID = UUID(uuidString: "20000000-0000-4000-8000-000000000099")!

    private static func makeTempDir() throws -> URL {
        // Keep path short so Unix domain socket paths stay well under sun_path (104 bytes on Darwin).
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("mv1-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func samplePin() -> MemoryV1InstalledPin {
        MemoryV1InstalledPin(build: fixedBuild, storeID: fixedStoreID)
    }

    private static func sampleObservation() -> MemoryV1InstalledObservation {
        let pin = samplePin()
        return MemoryV1InstalledObservation(
            identity: MemoryV1InstalledIdentity(pin: pin, launchID: fixedLaunchID),
            original: MemoryV1InstalledReceipt(
                originalMemoryID: fixedMemoryID,
                idempotencyKey: fixedKey,
                originalPin: pin,
                originalLaunchID: fixedLaunchID
            ),
            replayVerified: true
        )
    }

    // MARK: - Store Identity Sidecar (NSStoreUUID-pinned)

    @Test func unprovisionedStoreReturnsNilWithoutSilentSidecarCreation() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("anima-hot.store")
        try Data("store".utf8).write(to: storeURL)
        let backingUUID = UUID()

        let loaded = try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in backingUUID }
        #expect(loaded == nil)
        #expect(!FileManager.default.fileExists(
            atPath: MemoryV1StoreIdentityStore.sidecarURL(for: storeURL).path
        ))
    }

    @Test func provisionCreatesPinned0600SidecarRefusesOverwriteAndDetectsStoreSwap() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("anima-hot.store")
        try Data("store-v1".utf8).write(to: storeURL)
        let originalBackingUUID = UUID()

        let record = try MemoryV1StoreIdentityStore.provision(
            for: storeURL,
            storeID: Self.fixedStoreID
        ) { _ in originalBackingUUID }
        #expect(record.version == 1)
        #expect(record.storeID == Self.fixedStoreID)
        #expect(record.backingStoreUUID == originalBackingUUID)

        // Sidecar must have owner-only 0600 permissions.
        let sidecarURL = MemoryV1StoreIdentityStore.sidecarURL(for: storeURL)
        var info = stat()
        #expect(lstat(sidecarURL.path, &info) == 0)
        #expect((info.st_mode & 0o777) == 0o600)

        // Valid load succeeds when NSStoreUUID matches.
        let loaded = try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in originalBackingUUID }
        #expect(loaded == Self.fixedStoreID)

        // Re-provisioning an already-provisioned store must fail closed without overwriting.
        #expect(throws: MemoryV1InstalledFailure.receiptMismatch) {
            try MemoryV1StoreIdentityStore.provision(for: storeURL, storeID: UUID()) { _ in originalBackingUUID }
        }
        #expect(try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in originalBackingUUID } == Self.fixedStoreID)

        // Swapping the backing store (different NSStoreUUID) must fail closed with identityMismatch.
        let swappedBackingUUID = UUID()
        #expect(throws: MemoryV1InstalledFailure.identityMismatch) {
            try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in swappedBackingUUID }
        }
    }

    @Test func sidecarSymlinkUnsafePermissionsAndUnknownVersionFailClosed() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("anima-hot.store")
        try Data("store".utf8).write(to: storeURL)
        let sidecarURL = MemoryV1StoreIdentityStore.sidecarURL(for: storeURL)
        let backingUUID = UUID()

        // 1. Unsafe permissions (0644) fail closed.
        _ = try MemoryV1StoreIdentityStore.provision(for: storeURL, storeID: Self.fixedStoreID) { _ in backingUUID }
        #expect(chmod(sidecarURL.path, mode_t(0o644)) == 0)
        #expect(throws: MemoryV1InstalledFailure.storageUnavailable) {
            try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in backingUUID }
        }

        // 2. Unknown version fails closed with unsupportedVersion.
        #expect(chmod(sidecarURL.path, mode_t(0o600)) == 0)
        let v2JSON = #"{"backingStoreUUID":"\#(backingUUID.uuidString)","storeID":"\#(Self.fixedStoreID.uuidString)","version":2}"#
        try Data(v2JSON.utf8).write(to: sidecarURL, options: .atomic)
        #expect(chmod(sidecarURL.path, mode_t(0o600)) == 0)
        #expect(throws: MemoryV1InstalledFailure.unsupportedVersion) {
            try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in backingUUID }
        }

        // 3. Symlink sidecar fails closed.
        try FileManager.default.removeItem(at: sidecarURL)
        let decoy = dir.appendingPathComponent("decoy.json")
        try Data(v2JSON.utf8).write(to: decoy)
        try FileManager.default.createSymbolicLink(at: sidecarURL, withDestinationURL: decoy)
        #expect(throws: MemoryV1InstalledFailure.storageUnavailable) {
            try MemoryV1StoreIdentityStore.load(for: storeURL) { _ in backingUUID }
        }
    }

    #if os(macOS)
    @Test func liveSwiftDataStoreNSStoreUUIDRoundTripAndSwapDetection() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let storeURL = dir.appendingPathComponent("anima-hot.store")
        do {
            _ = try SwiftDataContainer.createOnDisk(at: storeURL)
        }

        let record = try MemoryV1StoreIdentityStore.provision(for: storeURL, storeID: Self.fixedStoreID)
        #expect(record.storeID == Self.fixedStoreID)
        let loaded = try MemoryV1StoreIdentityStore.load(for: storeURL)
        #expect(loaded == Self.fixedStoreID)

        // Create a second independent SwiftData store and swap its SQLite files in place while keeping the old sidecar.
        let dir2 = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir2) }
        let replacementURL = dir2.appendingPathComponent("anima-hot.store")
        do {
            _ = try SwiftDataContainer.createOnDisk(at: replacementURL)
        }

        for suffix in ["", "-wal", "-shm"] {
            let target = URL(fileURLWithPath: storeURL.path + suffix)
            let source = URL(fileURLWithPath: replacementURL.path + suffix)
            try? FileManager.default.removeItem(at: target)
            if FileManager.default.fileExists(atPath: source.path) {
                try FileManager.default.copyItem(at: source, to: target)
            }
        }

        #expect(throws: MemoryV1InstalledFailure.identityMismatch) {
            try MemoryV1StoreIdentityStore.load(for: storeURL)
        }
    }

    // MARK: - Build Attestation (signed bundle verification)

    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/codesign")))
    func verifyBundleAttestsSignedFixtureAndRejectsWrongBundleIDOrTamper() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let bundleURL = dir.appendingPathComponent("AttestFixture.app", isDirectory: true)
        let macOSDir = bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let binaryURL = macOSDir.appendingPathComponent("AttestFixture")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryURL.path)

        let revision = String(repeating: "c", count: 40)
        let bundleID = "com.andromeda.fixture.attest"
        let plist: [String: Any] = [
            "CFBundleExecutable": "AttestFixture",
            "CFBundleIdentifier": bundleID,
            "CFBundleName": "AttestFixture",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "0.3",
            "CFBundleVersion": "1",
            MemoryV1BuildAttestation.revisionInfoKey: revision,
        ]
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: plistURL)

        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--deep", "--sign", "-", bundleURL.path]
        try sign.run()
        sign.waitUntilExit()
        #expect(sign.terminationStatus == 0)

        let binaryBytes = try Data(contentsOf: binaryURL)
        let expectedDigest = SHA256.hash(data: binaryBytes).map { String(format: "%02x", $0) }.joined()

        let verified = try MemoryV1BuildAttestation.verifyBundle(
            at: bundleURL,
            expectedBundleIdentifier: bundleID
        )
        #expect(verified.revision == revision)
        #expect(verified.binarySHA256 == expectedDigest)

        // Wrong expected bundle identifier fails closed as notReady.
        #expect(throws: MemoryV1InstalledFailure.notReady) {
            try MemoryV1BuildAttestation.verifyBundle(
                at: bundleURL,
                expectedBundleIdentifier: "com.andromeda.wrong"
            )
        }

        // Tampering sealed Info.plist fails closed as notReady.
        var tamperedPlist = plist
        tamperedPlist[MemoryV1BuildAttestation.revisionInfoKey] = String(repeating: "d", count: 40)
        let tamperedData = try PropertyListSerialization.data(fromPropertyList: tamperedPlist, format: .xml, options: 0)
        try tamperedData.write(to: plistURL)
        #expect(throws: MemoryV1InstalledFailure.notReady) {
            try MemoryV1BuildAttestation.verifyBundle(
                at: bundleURL,
                expectedBundleIdentifier: bundleID
            )
        }
    }
    #endif

    // MARK: - Authenticated Single-User Local Unix Transport

    private actor SpyClient: MemoryV1InstalledClient {
        var receivedRequests: [MemoryV1InstalledRequest] = []
        var wasCancelled = false
        private let observation: MemoryV1InstalledObservation
        private let holdStream: AsyncStream<Void>?
        private var startedContinuation: CheckedContinuation<Void, Never>?

        init(observation: MemoryV1InstalledObservation, holdStream: AsyncStream<Void>? = nil) {
            self.observation = observation
            self.holdStream = holdStream
        }

        func waitUntilStarted() async {
            if !receivedRequests.isEmpty { return }
            await withCheckedContinuation { continuation in
                startedContinuation = continuation
            }
        }

        func perform(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation {
            receivedRequests.append(request)
            startedContinuation?.resume()
            startedContinuation = nil

            if let holdStream {
                for await _ in holdStream { break }
                if Task.isCancelled {
                    wasCancelled = true
                    throw CancellationError()
                }
            }
            try Task.checkCancellation()
            return observation
        }
    }

    @Test func unixTransportRoundTripAuthPermissionsAndReentrantStop() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let endpoint = MemoryV1TransportEndpoint(directory: dir.appendingPathComponent("mv1", isDirectory: true))
        let expected = Self.sampleObservation()
        let spy = SpyClient(observation: expected)
        let server = MemoryV1UnixServer(endpoint: endpoint, launchID: Self.fixedLaunchID, handler: spy)
        try await server.start()

        // Verify strict 0700 directory and 0600 socket/token permissions.
        var dirStat = stat()
        var sockStat = stat()
        var tokStat = stat()
        #expect(lstat(endpoint.directory.path, &dirStat) == 0 && (dirStat.st_mode & 0o777) == 0o700)
        #expect(lstat(endpoint.socketURL.path, &sockStat) == 0 && (sockStat.st_mode & 0o777) == 0o600)
        #expect(lstat(endpoint.tokenURL.path, &tokStat) == 0 && (tokStat.st_mode & 0o777) == 0o600)

        let client = MemoryV1UnixClient(endpoint: endpoint)
        let request = MemoryV1InstalledRequest.exercise(expected: Self.samplePin(), key: Self.fixedKey)
        let observed = try await client.perform(request)
        #expect(observed == expected)

        // Tampering session token must be rejected as unauthorized.
        let originalTokenData = try Data(contentsOf: endpoint.tokenURL)
        let badTokenJSON = #"{"launchID":"\#(Self.fixedLaunchID.uuidString)","pid":1,"token":"\#(String(repeating: "0", count: 64))","version":1}"#
        try Data(badTokenJSON.utf8).write(to: endpoint.tokenURL)
        #expect(chmod(endpoint.tokenURL.path, mode_t(0o600)) == 0)
        await #expect(throws: MemoryV1InstalledFailure.unauthorized) {
            try await client.perform(request)
        }

        // Unsafe permissions on token file must be rejected client-side as unauthorized.
        try originalTokenData.write(to: endpoint.tokenURL)
        #expect(chmod(endpoint.tokenURL.path, mode_t(0o644)) == 0)
        await #expect(throws: MemoryV1InstalledFailure.unauthorized) {
            try await client.perform(request)
        }
        #expect(chmod(endpoint.tokenURL.path, mode_t(0o600)) == 0)

        // Concurrent stop() calls must both complete cleanly and remove socket/token files.
        async let stopA: Void = server.stop()
        async let stopB: Void = server.stop()
        _ = await (stopA, stopB)

        #expect(!FileManager.default.fileExists(atPath: endpoint.socketURL.path))
        #expect(!FileManager.default.fileExists(atPath: endpoint.tokenURL.path))

        // After stop, client fails closed with notReady.
        await #expect(throws: MemoryV1InstalledFailure.notReady) {
            try await client.perform(request)
        }
    }

    @Test func unixTransportEnforcesSingleInFlightBusy() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let endpoint = MemoryV1TransportEndpoint(directory: dir.appendingPathComponent("mv1", isDirectory: true))
        let (holdStream, releaseContinuation) = AsyncStream<Void>.makeStream()
        let spy = SpyClient(observation: Self.sampleObservation(), holdStream: holdStream)
        let server = MemoryV1UnixServer(endpoint: endpoint, launchID: Self.fixedLaunchID, handler: spy)
        try await server.start()

        let client = MemoryV1UnixClient(endpoint: endpoint)
        let request = MemoryV1InstalledRequest.exercise(expected: Self.samplePin(), key: Self.fixedKey)

        let firstTask = Task { try await client.perform(request) }
        await spy.waitUntilStarted()

        await #expect(throws: MemoryV1InstalledFailure.busy) {
            try await client.perform(request)
        }

        releaseContinuation.yield(())
        releaseContinuation.finish()
        let result = try await firstTask.value
        #expect(result == Self.sampleObservation())
        await server.stop()
    }

    @Test func unixTransportClassifiesDroppedResponseByOperationMutatingVsReadOnly() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let endpoint = MemoryV1TransportEndpoint(directory: dir.appendingPathComponent("mv1", isDirectory: true))
        try FileManager.default.createDirectory(at: endpoint.directory, withIntermediateDirectories: true)
        #expect(chmod(endpoint.directory.path, mode_t(0o700)) == 0)

        // Publish a valid 0600 token file.
        let tokenJSON = #"{"launchID":"\#(Self.fixedLaunchID.uuidString)","pid":\#(getpid()),"token":"\#(String(repeating: "f", count: 64))","version":1}"#
        try Data(tokenJSON.utf8).write(to: endpoint.tokenURL)
        #expect(chmod(endpoint.tokenURL.path, mode_t(0o600)) == 0)

        // Bind a mock Unix server that accepts two connections, reads each request, and closes without replying.
        #if canImport(Darwin)
        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let listenFD = Glibc.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        #expect(listenFD >= 0)
        defer {
            #if canImport(Darwin)
            _ = Darwin.close(listenFD)
            #else
            _ = Glibc.close(listenFD)
            #endif
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(endpoint.socketURL.path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for i in 0..<pathBytes.count { raw[i] = pathBytes[i] }
            raw[pathBytes.count] = 0
        }
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(listenFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindResult == 0)
        #expect(chmod(endpoint.socketURL.path, mode_t(0o600)) == 0)
        #expect(listen(listenFD, 4) == 0)

        let dropServer = Task {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    for _ in 0..<2 {
                        var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
                        let ready = poll(&pfd, 1, 5_000)
                        guard ready > 0, (pfd.revents & Int16(POLLIN)) != 0 else { break }
                        let conn = accept(listenFD, nil, nil)
                        if conn >= 0 {
                            var discard = [UInt8](repeating: 0, count: 4096)
                            #if canImport(Darwin)
                            _ = Darwin.read(conn, &discard, discard.count)
                            _ = Darwin.close(conn)
                            #else
                            _ = Glibc.read(conn, &discard, discard.count)
                            _ = Glibc.close(conn)
                            #endif
                        }
                    }
                    continuation.resume()
                }
            }
        }

        let client = MemoryV1UnixClient(endpoint: endpoint)
        // 1. Mutating `.exercise` with lost response MUST report ambiguousWrite.
        await #expect(throws: MemoryV1InstalledFailure.ambiguousWrite) {
            try await client.perform(.exercise(expected: Self.samplePin(), key: Self.fixedKey))
        }

        // 2. Read-only `.verifyExisting` with lost response MUST report storageUnavailable.
        let receipt = Self.sampleObservation().original
        await #expect(throws: MemoryV1InstalledFailure.storageUnavailable) {
            try await client.perform(
                .verifyExisting(original: receipt, previousLaunchID: receipt.originalLaunchID)
            )
        }

        await dropServer.value
    }
}
