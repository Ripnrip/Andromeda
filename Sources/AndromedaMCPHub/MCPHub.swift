import AndromedaSecrets
import Foundation

// MARK: - One hosted server's runtime

/// Runtime state for one configured server: supervisor + connection set.
final class HostedServer: @unchecked Sendable {
    let supervisor: UpstreamSupervisor
    let config: HubServerConfig

    /// Connection key → writable side back to that shim.
    private let lock = NSLock()
    private var connections: [String: FileHandle] = [:]
    private var counter: UInt64 = 0

    init(
        config: HubServerConfig,
        host: UpstreamProcessHosting,
        telemetry: HubTelemetry,
        secretsBroker: SecretsBroker = SecretsBroker()
    ) {
        self.config = config
        supervisor = UpstreamSupervisor(
            config: config, host: host, telemetry: telemetry, secretsBroker: secretsBroker
        )
    }

    func nextConnectionKey() -> RelayConnectionKey {
        lock.lock(); defer { lock.unlock() }
        counter += 1
        return RelayConnectionKey.make(counter)
    }

    func addConnection(_ handle: FileHandle, key: RelayConnectionKey) {
        lock.lock(); defer { lock.unlock() }
        connections[key.value] = handle
    }

    func removeConnection(_ key: RelayConnectionKey) {
        lock.lock(); defer { lock.unlock() }
        connections[key.value] = nil
    }

    func deliver(_ data: Data, to key: String) {
        lock.lock(); defer { lock.unlock() }
        guard let handle = connections[key] else { return }
        var line = data
        line.append(0x0A)
        try? handle.write(contentsOf: line)
    }

    func broadcast(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        var line = data
        line.append(0x0A)
        for handle in connections.values {
            try? handle.write(contentsOf: line)
        }
    }

    var connectionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return connections.count
    }

    /// Stderr FileHandle the readers are already bound to. A second shim
    /// must not replace that handler — the replacement drops the buffered
    /// half of a credential line (Codex P2).
    private var boundStderrID: ObjectIdentifier?

    /// True when this pipe is new and the caller should attach readers.
    /// Same handle returns false and leaves the existing assembler in place.
    func claimReaderBinding(stderr: FileHandle) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let id = ObjectIdentifier(stderr)
        if boundStderrID == id {
            return false
        }
        boundStderrID = id
        return true
    }
}

// MARK: - Hub

/// The hub daemon core. Owns one `HostedServer` per config entry, listens
/// on one unix socket per server, relays per the mux design.
///
/// `@unchecked Sendable`: `stateLock` guards `stopped` and `respawnTasks`;
/// `hosted`, `fileHandles`, and `listeners` are mutated only during `start`/`stop`.
public final class MCPHub: @unchecked Sendable {
    private let configuration: MCPHubConfiguration
    private let telemetry: HubTelemetry
    private let processHost: UpstreamProcessHosting
    private let secretsBroker: SecretsBroker
    private let stateLock = NSLock()
    private var stopped = false
    private var respawnTasks: [UUID: Task<Void, Never>] = [:]
    private var hosted: [String: HostedServer] = [:]
    private var fileHandles: [FileHandle] = []
    private var listeners: [Int32] = []

    public init(
        configuration: MCPHubConfiguration,
        processHost: UpstreamProcessHosting = ProcessUpstreamHost(),
        telemetry: HubTelemetry? = nil,
        secretsBroker: SecretsBroker = SecretsBroker()
    ) {
        self.configuration = configuration
        self.processHost = processHost
        self.secretsBroker = secretsBroker
        // Cursor style review: honor the injected telemetry (DI law) —
        // only the default path derives its JSONL location from config.
        self.telemetry = telemetry ?? HubTelemetry(
            jsonlPath: configuration.telemetryLogPath
        )
    }

    public var hostedServerIDs: [String] {
        stateLock.withLock { hosted.keys.sorted() }
    }

    // MARK: Lifecycle

    /// Create the socket directory, spawn upstreams (resolving any declared
    /// `SecretsBroker` one-shot leases at spawn time), and bind one listening
    /// socket per server. Throws on unusable configuration or denied spawn.
    public func start() async throws {
        _ = try configuration.validated()
        setStopped(false)
        let dir = (configuration.socketDirectory as NSString).expandingTildeInPath
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        do {
            for server in configuration.servers {
                let hostedServer = HostedServer(
                    config: server,
                    host: processHost,
                    telemetry: telemetry,
                    secretsBroker: secretsBroker
                )
                guard registerHostedServer(hostedServer, id: server.id) else {
                    throw MCPHubError.upstreamSpawnFailed(server.id)
                }

                guard await hostedServer.supervisor.ensureRunningAsync() != nil,
                      !isStopped()
                else {
                    throw MCPHubError.upstreamSpawnFailed(server.id)
                }

                let path = configuration.socketPath(for: server.id)
                try? FileManager.default.removeItem(atPath: path) // stale socket
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }

                let fd = try Self.bindAndListen(path: path)
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                guard registerListener(fd: fd, handle: handle) else {
                    try? handle.close()
                    throw MCPHubError.upstreamSpawnFailed(server.id)
                }
                beginAccepting(on: handle, server: hostedServer)
            }
        } catch {
            stop()
            throw error
        }

        telemetry.event(.hubStarted(
            socketDirectory: configuration.socketDirectory,
            servers: configuration.servers.count
        ))
    }

    /// Stop accepting; upstreams already running stay alive (the hub did not
    /// decide to kill them — they belong to the roster), while any pending
    /// respawn launch awaiting credentials is cancelled before spawning.
    public func stop() {
        let (tasksToCancel, serversToCancel, handlesToClose) = markStoppedAndDrainState()
        for task in tasksToCancel {
            task.cancel()
        }
        for hostedServer in serversToCancel {
            hostedServer.supervisor.cancelPendingLaunch(preventFutureLaunches: true)
        }
        for handle in handlesToClose {
            handle.readabilityHandler = nil
            try? handle.close()
        }
    }

    private func setStopped(_ value: Bool) {
        stateLock.lock(); defer { stateLock.unlock() }
        stopped = value
    }

    private func isStopped() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return stopped
    }

    private func registerHostedServer(_ server: HostedServer, id: String) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !stopped else { return false }
        hosted[id] = server
        return true
    }

    private func registerListener(fd: Int32, handle: FileHandle) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !stopped else { return false }
        listeners.append(fd)
        fileHandles.append(handle)
        return true
    }

    private func registerRespawnTask(_ id: UUID, task: Task<Void, Never>) {
        stateLock.lock(); defer { stateLock.unlock() }
        if stopped {
            task.cancel()
        } else {
            respawnTasks[id] = task
        }
    }

    private func clearRespawnTask(_ id: UUID) {
        stateLock.lock(); defer { stateLock.unlock() }
        respawnTasks.removeValue(forKey: id)
    }

    private func markStoppedAndDrainState() -> ([Task<Void, Never>], [HostedServer], [FileHandle]) {
        stateLock.lock(); defer { stateLock.unlock() }
        stopped = true
        let tasks = Array(respawnTasks.values)
        respawnTasks.removeAll()
        let servers = Array(hosted.values)
        let handles = fileHandles
        fileHandles.removeAll()
        listeners.removeAll()
        return (tasks, servers, handles)
    }

    public enum MCPHubError: Error, Equatable {
        case upstreamSpawnFailed(String)
        case acceptFailed(String)
    }

    // MARK: Accept loop

    private func beginAccepting(on handle: FileHandle, server: HostedServer) {
        handle.readabilityHandler = { [weak self] listening in
            guard let self else {
                listening.readabilityHandler = nil
                return
            }
            let clientFD = accept(listening.fileDescriptor, nil, nil)
            guard clientFD >= 0 else { return }
            let client = FileHandle(fileDescriptor: clientFD, closeOnDealloc: true)
            handleClient(client, server: server)
        }
    }

    private func handleClient(_ client: FileHandle, server: HostedServer) {
        let key = server.nextConnectionKey()
        server.addConnection(client, key: key)
        telemetry.event(.shimConnected(serverID: server.config.id, connection: key.value))

        // Fast path: upstream is already live — attach synchronously without a Task hop.
        if let pipes = server.supervisor.livePipes() {
            attachClient(client, key: key, pipes: pipes, server: server)
            return
        }

        // Respawn path: mint fresh one-shot leases asynchronously before launching.
        let taskID = UUID()
        let task = Task { [weak self] in
            guard let self else {
                server.removeConnection(key)
                try? client.close()
                return
            }
            defer { self.clearRespawnTask(taskID) }
            guard !self.isStopped(),
                  let pipes = await server.supervisor.ensureRunningAsync(),
                  !self.isStopped()
            else {
                // Hub without upstream: reply a JSON-RPC error so the agent
                // host surfaces the gap instead of hanging. Typed frame — the
                // wire bytes are byte-equal to the hand-written literal this
                // replaced (test-asserted).
                server.deliver(
                    HubJSONRPCError.upstreamUnavailable.encoded(), to: key.value
                )
                self.telemetry.event(.upstreamUnavailableReply(
                    serverID: server.config.id, connection: key.value
                ))
                server.removeConnection(key)
                try? client.close()
                return
            }
            self.attachClient(client, key: key, pipes: pipes, server: server)
        }
        registerRespawnTask(taskID, task: task)
    }

    private func attachClient(
        _ client: FileHandle,
        key: RelayConnectionKey,
        pipes: UpstreamPipes,
        server: HostedServer
    ) {

        // Codex round 3: `upstreamStdin` was captured once from the pipes
        // alive at CONNECT time — after a respawn, pre-existing sessions
        // kept writing into the dead process's stdin. Resolve the CURRENT
        // live pipe through the supervisor per write so respawned upstreams
        // serve existing clients too (the reader side already rebinds via
        // attachUpstreamReaders).
        let writeUpstream: @Sendable (Data) -> Void = { data in
            if let live = server.supervisor.livePipes() {
                var out = data
                out.append(0x0A)
                try? live.stdin.write(contentsOf: out)
            } else {
                server.deliver(
                    HubJSONRPCError.upstreamUnavailable.encoded(), to: key.value
                )
            }
        }
        // Codex P1: stream reads can split frames mid-line — each connection
        // owns an assembler that buffers incomplete tails until the next read.
        let assembler = LineAssembler()

        client.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                // Shim disconnected.
                handle.readabilityHandler = nil
                server.removeConnection(key)
                self?.telemetry.event(
                    .shimDisconnected(serverID: server.config.id, connection: key.value)
                )
                try? handle.close()
                return
            }

            for line in assembler.append(data) {
                // One typed policy verdict per frame (Cursor security
                // review): malformed hijack vectors and JSON-RPC batch
                // arrays are rejected with -32600; client roots
                // notifications are dropped — the hub, not any client,
                // owns the sandbox allowlist.
                switch JSONRPCRelay.dispositionForClientFrame(line) {
                case let .reject(reason):
                    let error: HubJSONRPCError
                    var out: Data
                    switch reason {
                    case .duplicateMemberID:
                        error = .malformedFrame(duplicate: HubJSONRPCError.duplicateMemberID)
                        out = error.encoded()
                    case .topLevelArray:
                        error = .batchFrameRejected
                        out = error.encoded()
                    }
                    out.append(0x0A)
                    try? handle.write(contentsOf: out)
                    self?.telemetry.event(.frameRejected(
                        serverID: server.config.id, connection: key.value, reason: reason.rawValue
                    ))
                    continue

                case .dropRootsNotification:
                    // Silently dropped on purpose: the client believes it
                    // notified; the upstream never sees it, so its
                    // spawn-time sandbox stays authoritative.
                    self?.telemetry.event(.rootsNotificationDropped(
                        serverID: server.config.id, connection: key.value
                    ))
                    continue

                case .forward:
                    break
                }
                let relayed = JSONRPCRelay.relayClientMessage(line, connection: key)
                // One decision point per rewrite kind (canon: emoji at
                // every logged decision) — id namespacing (🏷️) and the
                // cancelled-notification rewrite (✂️) log separately.
                if relayed.namespacedID {
                    self?.telemetry.event(.idNamespaced(
                        serverID: server.config.id, connection: key.value
                    ))
                }
                if relayed.namespacedCancelledRequestID {
                    self?.telemetry.event(.cancelledRequestIDRewritten(
                        serverID: server.config.id, connection: key.value
                    ))
                }
                var out = relayed.frame
                out.append(0x0A)
                writeUpstream(out)
            }
        }

        // Upstream stdout reader — attached once per live pipe instance so a
        // respawned upstream gets fresh readers (Codex P1: the old set-based
        // guard refused reattachment after a restart) without a second shim
        // discarding the stderr assembler of the same pipes (Codex P2).
        guard server.claimReaderBinding(stderr: pipes.stderr) else { return }
        attachUpstreamReaders(pipes: pipes, server: server)
    }

    /// One stdout+stderr reader pair per live upstream pipe instance.
    /// The stdout handler signals exit, which clears the hosted server's
    /// reader binding — the next `ensureRunning` respawns and reattaches.
    private func attachUpstreamReaders(pipes: UpstreamPipes, server: HostedServer) {
        let stdoutAssembler = LineAssembler()

        pipes.stdout.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                server.supervisor.upstreamExited()
                return
            }
            self?.relayUpstreamLines(stdoutAssembler.append(data), server: server)
        }

        // Codex P2: an undrained stderr pipe fills its buffer and the child
        // blocks on its next diagnostic write — drain continuously.
        // Assemble to a newline before scrubbing. Pipe reads do not keep
        // line boundaries, and a credential split across two reads would
        // otherwise log the secret half in the clear.
        let stderrTally = ByteTally()
        let stderrAssembler = BoundedDiagnosticAssembler()
        pipes.stderr.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                let remainder = stderrAssembler.flush()
                if !remainder.isEmpty {
                    self?.telemetry.event(.stderrDrained(
                        serverID: server.config.id,
                        bytes: remainder.count,
                        tail: DiagnosticScrub.tail(remainder)
                    ))
                }
                return
            }
            stderrTally.add(data.count)
            for line in DiagnosticScrub.completedLines(data, assembler: stderrAssembler) {
                self?.telemetry.event(.stderrDrained(
                    serverID: server.config.id,
                    bytes: line.utf8.count,
                    tail: line
                ))
            }
        }
    }

    private func relayUpstreamLines(_ lines: [Data], server: HostedServer) {
        for payload in lines {
            // Server-initiated `roots/*` requests are answered by the hub
            // itself — EMPTY roots, echoing the upstream's request id — and
            // never broadcast to shims (Cursor security review: official
            // server-filesystem replaces its process-global allowlist from
            // whatever roots a client answers with; the hub's spawn-time
            // sandbox is the only authority).
            if JSONRPCRelay.isUpstreamRootsRequest(payload) {
                if let reply = Self.hubOwnedRootsReply(to: payload) {
                    server.supervisor.writeUpstream(reply)
                }
                telemetry.event(.rootsRequestAnsweredByHub(
                    serverID: server.config.id
                ))
                continue
            }
            if let routed = JSONRPCRelay.routeUpstreamMessage(payload) {
                server.deliver(routed.original, to: routed.key)
                telemetry.event(.upstreamResponseRouted(
                    serverID: server.config.id, connection: routed.key
                ))
            } else {
                server.broadcast(payload)
                telemetry.event(.upstreamNotificationBroadcast(
                    serverID: server.config.id, receivers: server.connectionCount
                ))
            }
        }
    }

    /// The hub's reply to an upstream `roots/list` request: an EMPTY-roots
    /// success result echoing the request id (canonical writer, byte-stable).
    private static func hubOwnedRootsReply(to payload: Data) -> Data? {
        let bytes = [UInt8](payload)
        guard let span = JSONIDRewriter.topLevelIDSpan(in: bytes) else { return nil }
        let raw = Array(bytes[span.start ..< span.end])
        let id: JSONRPCRequestID
        if raw.first == UInt8(ascii: "\"") {
            let inner = String(decoding: raw[1 ..< (raw.count - 1)], as: UTF8.self)
            id = .string(inner)
        } else if let number = Int(String(decoding: raw, as: UTF8.self)) {
            id = .number(number)
        } else {
            return nil
        }
        var out = (try? HubJSONRPCError.emptyRootsResult(id: id)) ?? nil
        out?.append(0x0A)
        return out
    }

    // MARK: Socket plumbing (Darwin)

    static func bindAndListen(path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MCPHubError.acceptFailed("socket() failed") }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            throw MCPHubError.acceptFailed("socket path too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            _ = pathBytes.withUnsafeBufferPointer { src in
                memcpy(dest.baseAddress!, src.baseAddress!, pathBytes.count)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            throw MCPHubError.acceptFailed("bind(\(path)) failed: errno \(errno)")
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            throw MCPHubError.acceptFailed("listen(\(path)) failed")
        }
        return fd
    }
}
