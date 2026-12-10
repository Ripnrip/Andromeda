import Dispatch
import Foundation
import os
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Same-user filesystem location for the finite Memory v1 local transport (`0700` directory).
public struct MemoryV1TransportEndpoint: Equatable, Sendable {
    public let directory: URL
    public var socketURL: URL { directory.appendingPathComponent("control.sock", isDirectory: false) }
    public var tokenURL: URL { directory.appendingPathComponent("session.token", isDirectory: false) }

    public init(directory: URL) {
        self.directory = directory
    }

    /// Resolves the current real UID's home directory via `getpwuid(getuid())` instead of trusting
    /// ambient `HOME`, so stripped-environment callers reach the exact same-user socket endpoint.
    public static func defaultForCurrentUser() -> MemoryV1TransportEndpoint? {
        #if canImport(Darwin) || canImport(Glibc)
        guard let passwd = getpwuid(getuid()), let homeCString = passwd.pointee.pw_dir else {
            return nil
        }
        let homePath = String(cString: homeCString)
        guard homePath.hasPrefix("/") else { return nil }
        let dir = URL(fileURLWithPath: homePath, isDirectory: true)
            .appendingPathComponent(".andromeda", isDirectory: true)
            .appendingPathComponent("mv1", isDirectory: true)
        return MemoryV1TransportEndpoint(directory: dir)
        #else
        return nil
        #endif
    }
}

/// On-disk per-launch session metadata (`0600`). Contains only opaque token, PID, and launch ID.
struct MemoryV1TransportSessionRecord: Codable, Equatable, Sendable {
    let version: Int
    let token: String
    let pid: Int32
    let launchID: UUID
}

/// Versioned request envelope carried over the Unix domain socket.
struct MemoryV1TransportWireRequest: Codable, Sendable {
    let version: Int
    let token: String
    let request: MemoryV1InstalledRequest
}

/// Versioned response envelope returned over the Unix domain socket.
struct MemoryV1TransportWireResponse: Codable, Sendable {
    let version: Int
    let failure: MemoryV1InstalledFailure?
    let observation: MemoryV1InstalledObservation?
}

/// Shared bounded framing and POSIX socket helpers for the Memory v1 local transport.
enum MemoryV1TransportIO {
    static let maximumFrameBytes = 16_384
    static let maximumSessionFileBytes = 4_096

    static func generateHexToken(byteCount: Int = 32) -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &rng)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        var diff: UInt8 = 0
        for index in 0..<a.count {
            diff |= a[index] ^ b[index]
        }
        return diff == 0
    }

    static func configureSocket(_ fd: Int32, timeoutSeconds: Int) -> Bool {
        #if canImport(Darwin)
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var tv = timeval(tv_sec: max(1, timeoutSeconds), tv_usec: 0)
        let rcv = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let snd = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return rcv == 0 && snd == 0
    }

    static func verifyPeerMatchesCurrentUser(_ fd: Int32) -> Bool {
        #if canImport(Darwin)
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard Darwin.getpeereid(fd, &peerUID, &peerGID) == 0 else { return false }
        return peerUID == Darwin.getuid()
        #elseif canImport(Glibc)
        struct LinuxPeerCred {
            var pid: pid_t = 0
            var uid: uid_t = 0
            var gid: gid_t = 0
        }
        var cred = LinuxPeerCred()
        var length = socklen_t(MemoryLayout<LinuxPeerCred>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &length) == 0 else { return false }
        return cred.uid == Glibc.getuid()
        #else
        return false
        #endif
    }

    static func makeUnixAddress(path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard !pathBytes.isEmpty, pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            pathBytes.withUnsafeBufferPointer { src in
                if let dstBase = dest.baseAddress, let srcBase = src.baseAddress {
                    memcpy(dstBase, srcBase, pathBytes.count)
                }
            }
        }
        return addr
    }

    static func sendFrame(_ payload: Data, to fd: Int32, onFirstByteSent: (() -> Void)? = nil) -> Bool {
        guard !payload.isEmpty, payload.count <= maximumFrameBytes else { return false }
        var length = UInt32(payload.count).bigEndian
        var framed = Data(capacity: 4 + payload.count)
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(payload)

        let bytes = Array(framed)
        var offset = 0
        var notified = false
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.send(fd, base.advanced(by: offset), bytes.count - offset, 0)
                #elseif canImport(Glibc)
                return Glibc.send(fd, base.advanced(by: offset), bytes.count - offset, Int32(MSG_NOSIGNAL))
                #else
                return -1
                #endif
            }
            if written > 0 {
                if !notified {
                    notified = true
                    onFirstByteSent?()
                }
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }

    static func receiveFrame(from fd: Int32) -> Data? {
        guard let header = receiveExact(byteCount: 4, from: fd) else { return nil }
        let length = header.withUnsafeBytes { raw -> UInt32 in
            var value: UInt32 = 0
            withUnsafeMutableBytes(of: &value) { dst in
                dst.copyBytes(from: raw.prefix(4))
            }
            return UInt32(bigEndian: value)
        }
        guard length >= 1, Int(length) <= maximumFrameBytes else { return nil }
        return receiveExact(byteCount: Int(length), from: fd)
    }

    private static func receiveExact(byteCount: Int, from fd: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: byteCount)
        var offset = 0
        while offset < byteCount {
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.recv(fd, base.advanced(by: offset), byteCount - offset, 0)
                #elseif canImport(Glibc)
                return Glibc.recv(fd, base.advanced(by: offset), byteCount - offset, 0)
                #else
                return -1
                #endif
            }
            if received > 0 {
                offset += received
            } else if received < 0 && errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        return Data(buffer)
    }

    static func isPeerDisconnected(_ fd: Int32) -> Bool {
        var peekByte: UInt8 = 0
        let result: Int
        #if canImport(Darwin)
        result = Darwin.recv(fd, &peekByte, 1, MSG_PEEK | MSG_DONTWAIT)
        #elseif canImport(Glibc)
        result = Glibc.recv(fd, &peekByte, 1, Int32(MSG_PEEK | MSG_DONTWAIT))
        #else
        result = -1
        #endif
        if result == 0 { return true }
        if result < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
            return false
        }
        return result < 0
    }

    static func closeFD(_ fd: Int32) {
        guard fd >= 0 else { return }
        #if canImport(Darwin)
        _ = Darwin.close(fd)
        #elseif canImport(Glibc)
        _ = Glibc.close(fd)
        #endif
    }

    static func unlinkIfMatching(_ url: URL, expectedDev: dev_t, expectedIno: ino_t) {
        var info = stat()
        guard lstat(url.path, &info) == 0,
              info.st_dev == expectedDev,
              info.st_ino == expectedIno else { return }
        _ = unlink(url.path)
    }
}

/// Finite authenticated same-user Unix-socket client implementing `MemoryV1InstalledClient`.
/// Never opens a store, never launches the app, and classifies lost write acknowledgements
/// as `ambiguousWrite`.
public struct MemoryV1UnixClient: MemoryV1InstalledClient, Sendable {
    public let endpoint: MemoryV1TransportEndpoint
    public let timeoutSeconds: Int

    public init(endpoint: MemoryV1TransportEndpoint, timeoutSeconds: Int = 4) {
        self.endpoint = endpoint
        self.timeoutSeconds = max(1, timeoutSeconds)
    }

    /// Returns a client pointing at the real current UID's runtime endpoint (`getpwuid`), or nil.
    public static func forCurrentUser(timeoutSeconds: Int = 4) -> MemoryV1UnixClient? {
        MemoryV1TransportEndpoint.defaultForCurrentUser().map {
            MemoryV1UnixClient(endpoint: $0, timeoutSeconds: timeoutSeconds)
        }
    }

    private struct SocketCancelState: Sendable {
        var fd: Int32 = -1
        var cancelled = false
    }

    public func perform(_ request: MemoryV1InstalledRequest) async throws -> MemoryV1InstalledObservation {
        try Task.checkCancellation()
        try request.validate()

        let session = try Self.loadSessionFile(at: endpoint.tokenURL)
        try Self.verifySocketFile(at: endpoint.socketURL)

        let wire = MemoryV1TransportWireRequest(version: 1, token: session.token, request: request)
        let payload: Data
        do {
            payload = try JSONEncoder().encode(wire)
        } catch {
            throw MemoryV1InstalledFailure.invalidRequest
        }
        guard payload.count <= MemoryV1TransportIO.maximumFrameBytes else {
            throw MemoryV1InstalledFailure.invalidRequest
        }

        let cancelState = OSAllocatedUnfairLock(initialState: SocketCancelState())
        let endpoint = self.endpoint
        let timeoutSeconds = self.timeoutSeconds
        let operation = request.operation

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Self.exchangeSync(
                        socketPath: endpoint.socketURL.path,
                        payload: payload,
                        operation: operation,
                        timeoutSeconds: timeoutSeconds,
                        cancelState: cancelState
                    )
                    continuation.resume(with: result)
                }
            }
        } onCancel: {
            let fdToWake: Int32 = cancelState.withLock { state in
                state.cancelled = true
                return state.fd
            }
            if fdToWake >= 0 {
                _ = shutdown(fdToWake, Int32(SHUT_RDWR))
            }
        }
    }

    private static func exchangeSync(
        socketPath: String,
        payload: Data,
        operation: MemoryV1InstalledOperation,
        timeoutSeconds: Int,
        cancelState: OSAllocatedUnfairLock<SocketCancelState>
    ) -> Result<MemoryV1InstalledObservation, any Error> {
        let alreadyCancelled = cancelState.withLock { $0.cancelled }
        if alreadyCancelled { return .failure(CancellationError()) }

        #if canImport(Darwin)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #elseif canImport(Glibc)
        let fd = Glibc.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd: Int32 = -1
        #endif
        guard fd >= 0 else { return .failure(MemoryV1InstalledFailure.storageUnavailable) }

        let cancelledBeforeRegister: Bool = cancelState.withLock { state in
            if state.cancelled { return true }
            state.fd = fd
            return false
        }
        if cancelledBeforeRegister {
            MemoryV1TransportIO.closeFD(fd)
            return .failure(CancellationError())
        }
        defer {
            cancelState.withLock { state in state.fd = -1 }
            MemoryV1TransportIO.closeFD(fd)
        }

        guard MemoryV1TransportIO.configureSocket(fd, timeoutSeconds: timeoutSeconds),
              var addr = MemoryV1TransportIO.makeUnixAddress(path: socketPath) else {
            return .failure(MemoryV1InstalledFailure.storageUnavailable)
        }

        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                #if canImport(Darwin)
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
                #elseif canImport(Glibc)
                Glibc.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
                #else
                -1
                #endif
            }
        }
        guard connected == 0 else {
            if cancelState.withLock({ $0.cancelled }) {
                return .failure(CancellationError())
            }
            if errno == ENOENT || errno == ECONNREFUSED {
                return .failure(MemoryV1InstalledFailure.notReady)
            }
            return .failure(MemoryV1InstalledFailure.storageUnavailable)
        }

        guard MemoryV1TransportIO.verifyPeerMatchesCurrentUser(fd) else {
            return .failure(MemoryV1InstalledFailure.unauthorized)
        }

        var requestBytesSent = false
        let sent = MemoryV1TransportIO.sendFrame(payload, to: fd) {
            requestBytesSent = true
        }
        guard sent else {
            if cancelState.withLock({ $0.cancelled }) {
                return .failure(CancellationError())
            }
            if requestBytesSent && operation == .exercise {
                return .failure(MemoryV1InstalledFailure.ambiguousWrite)
            }
            return .failure(MemoryV1InstalledFailure.storageUnavailable)
        }

        guard let responseData = MemoryV1TransportIO.receiveFrame(from: fd) else {
            if cancelState.withLock({ $0.cancelled }) {
                return .failure(CancellationError())
            }
            if operation == .exercise {
                return .failure(MemoryV1InstalledFailure.ambiguousWrite)
            }
            return .failure(MemoryV1InstalledFailure.storageUnavailable)
        }

        let decoded: MemoryV1TransportWireResponse
        do {
            decoded = try JSONDecoder().decode(MemoryV1TransportWireResponse.self, from: responseData)
        } catch {
            if operation == .exercise {
                return .failure(MemoryV1InstalledFailure.ambiguousWrite)
            }
            return .failure(MemoryV1InstalledFailure.storageUnavailable)
        }

        guard decoded.version == 1 else {
            return .failure(MemoryV1InstalledFailure.unsupportedVersion)
        }
        if let failure = decoded.failure {
            return .failure(failure)
        }
        if let observation = decoded.observation {
            return .success(observation)
        }
        return .failure(operation == .exercise ? MemoryV1InstalledFailure.ambiguousWrite : MemoryV1InstalledFailure.storageUnavailable)
    }

    private static func loadSessionFile(at url: URL) throws -> MemoryV1TransportSessionRecord {
        #if canImport(Darwin)
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        #elseif canImport(Glibc)
        let fd = Glibc.open(url.path, O_RDONLY | O_NOFOLLOW)
        #else
        let fd: Int32 = -1
        #endif
        if fd < 0 {
            if errno == ENOENT { throw MemoryV1InstalledFailure.notReady }
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        defer { MemoryV1TransportIO.closeFD(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(0o077)) == 0,
              info.st_size > 0,
              info.st_size <= MemoryV1TransportIO.maximumSessionFileBytes else {
            throw MemoryV1InstalledFailure.unauthorized
        }

        var buffer = [UInt8](repeating: 0, count: Int(info.st_size))
        var offset = 0
        while offset < buffer.count {
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.read(fd, base.advanced(by: offset), raw.count - offset)
                #elseif canImport(Glibc)
                return Glibc.read(fd, base.advanced(by: offset), raw.count - offset)
                #else
                return -1
                #endif
            }
            if received > 0 { offset += received }
            else if received < 0 && errno == EINTR { continue }
            else { throw MemoryV1InstalledFailure.storageUnavailable }
        }

        let record: MemoryV1TransportSessionRecord
        do {
            record = try JSONDecoder().decode(MemoryV1TransportSessionRecord.self, from: Data(buffer))
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard record.version == 1, !record.token.isEmpty else {
            throw MemoryV1InstalledFailure.unsupportedVersion
        }
        return record
    }

    private static func verifySocketFile(at url: URL) throws {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { throw MemoryV1InstalledFailure.notReady }
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard (info.st_mode & S_IFMT) == S_IFSOCK,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(0o077)) == 0 else {
            throw MemoryV1InstalledFailure.unauthorized
        }
    }
}

/// Finite authenticated Unix-socket server bound to one visible app-owned `MemoryV1InstalledClient`.
/// Stops admission, unlinks only its own socket/token files, and joins active work on `stop()`.
public actor MemoryV1UnixServer {
    private struct FileIdentity: Sendable {
        let dev: dev_t
        let ino: ino_t
    }

    private struct ActiveRequest: Sendable {
        let id: UUID
        let task: Task<Void, Never>
    }

    private struct RunningResources: Sendable {
        let token: String
        let socketIdentity: FileIdentity
        let tokenIdentity: FileIdentity
        let acceptTask: Task<Void, Never>
        var activeRequest: ActiveRequest?
    }

    private enum State: Sendable {
        case idle
        case running(RunningResources)
        case stopping(Task<Void, Never>)
        case stopped
    }

    public let endpoint: MemoryV1TransportEndpoint
    private let handler: any MemoryV1InstalledClient
    private let launchID: UUID
    private let timeoutSeconds: Int
    private let acceptQueue = DispatchQueue(label: "com.andromeda.memory-v1.transport.accept")
    private let wakeupWriteFD = OSAllocatedUnfairLock(initialState: Int32(-1))
    private var state: State = .idle

    public init(
        endpoint: MemoryV1TransportEndpoint,
        launchID: UUID,
        handler: any MemoryV1InstalledClient,
        timeoutSeconds: Int = 5
    ) {
        self.endpoint = endpoint
        self.launchID = launchID
        self.handler = handler
        self.timeoutSeconds = max(1, timeoutSeconds)
    }

    /// Creates the `0700` endpoint directory, binds the `0600` socket, publishes the `0600`
    /// per-launch token file, and begins accepting same-user requests.
    public func start() throws {
        switch state {
        case .idle:
            break
        case .running, .stopping, .stopped:
            throw MemoryV1InstalledFailure.stopped
        }
        try Self.ensureSecureDirectory(endpoint.directory)

        let mintedToken = MemoryV1TransportIO.generateHexToken()
        let listenFD = try Self.bindSocket(at: endpoint.socketURL)
        var socketClosedByError = true
        defer {
            if socketClosedByError { MemoryV1TransportIO.closeFD(listenFD) }
        }

        var sockStat = stat()
        guard lstat(endpoint.socketURL.path, &sockStat) == 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        let tokStat: stat
        do {
            tokStat = try Self.writeSessionFile(
                at: endpoint.tokenURL,
                record: MemoryV1TransportSessionRecord(
                    version: 1, token: mintedToken, pid: getpid(), launchID: launchID
                )
            )
        } catch {
            MemoryV1TransportIO.unlinkIfMatching(
                endpoint.socketURL, expectedDev: sockStat.st_dev, expectedIno: sockStat.st_ino
            )
            throw error
        }

        var wakePipe: [Int32] = [-1, -1]
        guard pipe(&wakePipe) == 0 else {
            MemoryV1TransportIO.unlinkIfMatching(
                endpoint.tokenURL, expectedDev: tokStat.st_dev, expectedIno: tokStat.st_ino
            )
            MemoryV1TransportIO.unlinkIfMatching(
                endpoint.socketURL, expectedDev: sockStat.st_dev, expectedIno: sockStat.st_ino
            )
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        _ = fcntl(wakePipe[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(wakePipe[1], F_SETFL, O_NONBLOCK)

        socketClosedByError = false
        let wakeReadFD = wakePipe[0]
        let wakeWriteFD = wakePipe[1]
        wakeupWriteFD.withLock { $0 = wakeWriteFD }
        let queue = acceptQueue
        let acceptTask = Task { [weak self] in
            defer {
                MemoryV1TransportIO.closeFD(listenFD)
                MemoryV1TransportIO.closeFD(wakeReadFD)
            }
            while !Task.isCancelled {
                let acceptedFD = await Self.waitForClient(listenFD: listenFD, wakeReadFD: wakeReadFD, on: queue)
                if acceptedFD < 0 { break }
                guard let self else {
                    MemoryV1TransportIO.closeFD(acceptedFD)
                    break
                }
                await self.admitConnection(acceptedFD)
            }
        }
        state = .running(
            RunningResources(
                token: mintedToken,
                socketIdentity: FileIdentity(dev: sockStat.st_dev, ino: sockStat.st_ino),
                tokenIdentity: FileIdentity(dev: tokStat.st_dev, ino: tokStat.st_ino),
                acceptTask: acceptTask,
                activeRequest: nil
            )
        )
    }

    /// Closes admission first, wakes and joins the accept loop, removes only this instance's
    /// socket and token files, and cancels/joins any active request before returning.
    public func stop() async {
        switch state {
        case .idle:
            state = .stopped
            return
        case .stopped:
            return
        case .stopping(let teardown):
            await teardown.value
            return
        case .running(let resources):
            let endpoint = self.endpoint
            let wakeupLock = self.wakeupWriteFD
            let teardown = Task {
                let writeFD: Int32 = wakeupLock.withLock { fd in
                    let current = fd
                    fd = -1
                    return current
                }
                if writeFD >= 0 {
                    var byte: UInt8 = 1
                    #if canImport(Darwin)
                    _ = Darwin.write(writeFD, &byte, 1)
                    #elseif canImport(Glibc)
                    _ = Glibc.write(writeFD, &byte, 1)
                    #endif
                    MemoryV1TransportIO.closeFD(writeFD)
                }

                resources.acceptTask.cancel()
                await resources.acceptTask.value

                MemoryV1TransportIO.unlinkIfMatching(
                    endpoint.tokenURL,
                    expectedDev: resources.tokenIdentity.dev,
                    expectedIno: resources.tokenIdentity.ino
                )
                MemoryV1TransportIO.unlinkIfMatching(
                    endpoint.socketURL,
                    expectedDev: resources.socketIdentity.dev,
                    expectedIno: resources.socketIdentity.ino
                )

                if let activeRequest = resources.activeRequest {
                    activeRequest.task.cancel()
                    await activeRequest.task.value
                }
            }
            state = .stopping(teardown)
            await teardown.value
            state = .stopped
        }
    }

    private func admitConnection(_ clientFD: Int32) async {
        let expectedToken: String
        var resources: RunningResources
        switch state {
        case .idle, .stopping, .stopped:
            Self.sendResponse(.init(version: 1, failure: .stopped, observation: nil), to: clientFD)
            MemoryV1TransportIO.closeFD(clientFD)
            return
        case .running(let current):
            guard current.activeRequest == nil else {
                Self.sendResponse(.init(version: 1, failure: .busy, observation: nil), to: clientFD)
                MemoryV1TransportIO.closeFD(clientFD)
                return
            }
            expectedToken = current.token
            resources = current
        }

        let handler = self.handler
        let timeoutSeconds = self.timeoutSeconds
        let requestID = UUID()

        let task = Task { [weak self] in
            var cleared = false
            defer {
                MemoryV1TransportIO.closeFD(clientFD)
                if !cleared {
                    Task { [weak self] in await self?.clearActiveRequest(id: requestID) }
                }
            }

            func finish(_ response: MemoryV1TransportWireResponse) async {
                cleared = true
                await self?.clearActiveRequest(id: requestID)
                Self.sendResponse(response, to: clientFD)
            }

            guard MemoryV1TransportIO.configureSocket(clientFD, timeoutSeconds: timeoutSeconds),
                  MemoryV1TransportIO.verifyPeerMatchesCurrentUser(clientFD) else {
                await finish(.init(version: 1, failure: .unauthorized, observation: nil))
                return
            }

            guard let rawFrame = await Self.readFrameOffPool(from: clientFD) else {
                await finish(.init(version: 1, failure: .invalidRequest, observation: nil))
                return
            }

            let wire: MemoryV1TransportWireRequest
            do {
                wire = try JSONDecoder().decode(MemoryV1TransportWireRequest.self, from: rawFrame)
            } catch {
                await finish(.init(version: 1, failure: .invalidRequest, observation: nil))
                return
            }

            guard wire.version == 1 else {
                await finish(.init(version: 1, failure: .unsupportedVersion, observation: nil))
                return
            }
            guard MemoryV1TransportIO.constantTimeEquals(wire.token, expectedToken) else {
                await finish(.init(version: 1, failure: .unauthorized, observation: nil))
                return
            }

            do {
                try wire.request.validate()
            } catch let failure as MemoryV1InstalledFailure {
                await finish(.init(version: 1, failure: failure, observation: nil))
                return
            } catch {
                await finish(.init(version: 1, failure: .invalidRequest, observation: nil))
                return
            }

            // Propagate client disconnect as cooperative cancellation before commit, while never
            // cancelling after the handler has returned its observation.
            let work = Task { try await handler.perform(wire.request) }
            let disconnectWatch = Task {
                while !Task.isCancelled {
                    if MemoryV1TransportIO.isPeerDisconnected(clientFD) {
                        work.cancel()
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(25)) }
                    catch { return }
                }
            }

            let response: MemoryV1TransportWireResponse
            do {
                let observation = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                disconnectWatch.cancel()
                response = MemoryV1TransportWireResponse(version: 1, failure: nil, observation: observation)
            } catch is CancellationError {
                disconnectWatch.cancel()
                response = MemoryV1TransportWireResponse(version: 1, failure: .cancelled, observation: nil)
            } catch let failure as MemoryV1InstalledFailure {
                disconnectWatch.cancel()
                response = MemoryV1TransportWireResponse(version: 1, failure: failure, observation: nil)
            } catch {
                disconnectWatch.cancel()
                response = MemoryV1TransportWireResponse(version: 1, failure: .storageUnavailable, observation: nil)
            }

            await finish(response)
        }
        resources.activeRequest = ActiveRequest(id: requestID, task: task)
        state = .running(resources)
    }

    private func clearActiveRequest(id: UUID) {
        switch state {
        case .running(var resources):
            guard resources.activeRequest?.id == id else { return }
            resources.activeRequest = nil
            state = .running(resources)
        case .idle, .stopping, .stopped:
            return
        }
    }

    // MARK: - POSIX server helpers

    private static func waitForClient(listenFD: Int32, wakeReadFD: Int32, on queue: DispatchQueue) async -> Int32 {
        await withCheckedContinuation { continuation in
            queue.async {
                var fds = [
                    pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                    pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0),
                ]
                while true {
                    let ready = poll(&fds, nfds_t(fds.count), -1)
                    if ready < 0 {
                        if errno == EINTR { continue }
                        continuation.resume(returning: -1)
                        return
                    }
                    if (fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
                        continuation.resume(returning: -1)
                        return
                    }
                    if (fds[0].revents & Int16(POLLERR | POLLNVAL | POLLHUP)) != 0 {
                        continuation.resume(returning: -1)
                        return
                    }
                    if (fds[0].revents & Int16(POLLIN)) != 0 {
                        var clientAddr = sockaddr_un()
                        var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
                        let clientFD = withUnsafeMutablePointer(to: &clientAddr) { pointer in
                            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                                #if canImport(Darwin)
                                Darwin.accept(listenFD, sockaddrPointer, &clientLen)
                                #elseif canImport(Glibc)
                                Glibc.accept(listenFD, sockaddrPointer, &clientLen)
                                #else
                                -1
                                #endif
                            }
                        }
                        if clientFD >= 0 {
                            continuation.resume(returning: clientFD)
                            return
                        }
                        if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                        continuation.resume(returning: -1)
                        return
                    }
                }
            }
        }
    }

    private static func readFrameOffPool(from clientFD: Int32) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: MemoryV1TransportIO.receiveFrame(from: clientFD))
            }
        }
    }

    private static func sendResponse(_ response: MemoryV1TransportWireResponse, to clientFD: Int32) {
        guard let data = try? JSONEncoder().encode(response) else { return }
        _ = MemoryV1TransportIO.sendFrame(data, to: clientFD)
    }

    private static func ensureSecureDirectory(_ directory: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        var info = stat()
        guard lstat(directory.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(),
              (info.st_mode & mode_t(0o077)) == 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
    }

    private static func bindSocket(at url: URL) throws -> Int32 {
        var existing = stat()
        if lstat(url.path, &existing) == 0 {
            guard (existing.st_mode & S_IFMT) == S_IFSOCK, existing.st_uid == getuid() else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
            guard unlink(url.path) == 0 else {
                throw MemoryV1InstalledFailure.storageUnavailable
            }
        }

        #if canImport(Darwin)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #elseif canImport(Glibc)
        let fd = Glibc.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd: Int32 = -1
        #endif
        guard fd >= 0 else { throw MemoryV1InstalledFailure.storageUnavailable }

        guard var addr = MemoryV1TransportIO.makeUnixAddress(path: url.path) else {
            MemoryV1TransportIO.closeFD(fd)
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                #if canImport(Darwin)
                Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
                #elseif canImport(Glibc)
                Glibc.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
                #else
                -1
                #endif
            }
        }
        guard bound == 0 else {
            MemoryV1TransportIO.closeFD(fd)
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        guard chmod(url.path, mode_t(0o600)) == 0 else {
            MemoryV1TransportIO.closeFD(fd)
            _ = unlink(url.path)
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        #if canImport(Darwin)
        let listening = Darwin.listen(fd, 4)
        #elseif canImport(Glibc)
        let listening = Glibc.listen(fd, 4)
        #else
        let listening: Int32 = -1
        #endif
        guard listening == 0 else {
            MemoryV1TransportIO.closeFD(fd)
            _ = unlink(url.path)
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        return fd
    }

    private static func writeSessionFile(at url: URL, record: MemoryV1TransportSessionRecord) throws -> stat {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload: Data
        do {
            payload = try encoder.encode(record)
        } catch {
            throw MemoryV1InstalledFailure.storageUnavailable
        }

        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".session-\(UUID().uuidString).tmp", isDirectory: false)
        #if canImport(Darwin)
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        #elseif canImport(Glibc)
        let fd = Glibc.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        #else
        let fd: Int32 = -1
        #endif
        guard fd >= 0 else { throw MemoryV1InstalledFailure.storageUnavailable }

        var renamed = false
        defer {
            if !renamed { _ = unlink(tempURL.path) }
        }

        let bytes = Array(payload)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                #if canImport(Darwin)
                return Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                #elseif canImport(Glibc)
                return Glibc.write(fd, base.advanced(by: offset), bytes.count - offset)
                #else
                return -1
                #endif
            }
            if written > 0 { offset += written }
            else if written < 0 && errno == EINTR { continue }
            else {
                MemoryV1TransportIO.closeFD(fd)
                throw MemoryV1InstalledFailure.storageUnavailable
            }
        }
        guard fsync(fd) == 0 else {
            MemoryV1TransportIO.closeFD(fd)
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        MemoryV1TransportIO.closeFD(fd)

        guard rename(tempURL.path, url.path) == 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        renamed = true

        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw MemoryV1InstalledFailure.storageUnavailable
        }
        return info
    }
}
