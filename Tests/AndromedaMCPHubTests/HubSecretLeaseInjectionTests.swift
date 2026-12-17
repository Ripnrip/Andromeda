import AndromedaDomain
@testable import AndromedaMCPHub
import AndromedaSecrets
import Foundation
import Testing

/// Contract-scoped tests for ADR-0021 MCP hub spawn-time secret lease injection
/// (`github_proxy` and `slack_proxy` from `SecretsBroker`).
@Suite("AndromedaMCPHub.SecretLeaseInjection")
struct HubSecretLeaseInjectionTests: Sendable {
    private let githubRef = SecretReference(service: "andromeda.github", account: "token")
    private let slackRef = SecretReference(service: "andromeda.slack", account: "token")

    private func makeServer(
        id: String = "github",
        environment: [String: String] = ["LOG_LEVEL": "info"],
        secretBindings: [HubSecretBinding] = [
            HubSecretBinding(capability: .githubProxy, environmentKey: "GITHUB_PERSONAL_ACCESS_TOKEN"),
        ]
    ) -> HubServerConfig {
        HubServerConfig(
            id: id,
            packageName: "pkg/\(id)",
            command: "/usr/bin/true",
            environment: environment,
            secretBindings: secretBindings,
            duplicateGroup: id
        )
    }

    // MARK: - Config schema & validation

    @Test("legacy ADR-0019 JSON without secretBindings decodes with empty bindings")
    func legacyConfigDecodesWithoutSecretBindings() throws {
        let json = """
        {
          "socketDirectory": "~/.andromeda/mcp-hub/sockets",
          "logDirectory": "~/.andromeda/logs",
          "servers": [
            {
              "id": "memory",
              "packageName": "@modelcontextprotocol/server-memory",
              "command": "/usr/local/bin/node",
              "arguments": ["/tmp/index.js"],
              "environment": {"MEMORY_FILE_PATH": "/tmp/memory.json"},
              "placement": "shared",
              "duplicateGroup": "server-memory"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(MCPHubConfiguration.self, from: Data(json.utf8))
        #expect(decoded.servers.count == 1)
        #expect(decoded.servers[0].secretBindings.isEmpty)
        #expect(throws: Never.self) { try decoded.validated() }
    }

    @Test("secretBindings round-trips through JSON and validates cleanly")
    func secretBindingsCodableRoundTrip() throws {
        let server = makeServer(
            id: "ops",
            secretBindings: [
                HubSecretBinding(capability: .githubProxy, environmentKey: "GITHUB_PERSONAL_ACCESS_TOKEN"),
                HubSecretBinding(capability: .slackProxy, environmentKey: "SLACK_BOT_TOKEN"),
            ]
        )
        let config = MCPHubConfiguration(servers: [server])
        #expect(throws: Never.self) { try config.validated() }

        let encoded = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(MCPHubConfiguration.self, from: encoded)
        #expect(decoded == config)
    }

    @Test("unknown capability (including write.too) fails closed at decode time")
    func unknownCapabilityFailsDecode() {
        let json = """
        {
          "id": "writer",
          "packageName": "pkg/writer",
          "command": "/usr/bin/true",
          "arguments": [],
          "environment": {},
          "secretBindings": [{"capability": "write.too", "environmentKey": "WRITE_TOKEN"}],
          "placement": "shared",
          "duplicateGroup": "writer"
        }
        """
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(HubServerConfig.self, from: Data(json.utf8))
        }
    }

    @Test("invalid POSIX environment keys in secretBindings are rejected")
    func invalidBindingEnvironmentKeyRejected() {
        let invalidKeys = ["", "1LEADING_DIGIT", "HAS-DASH", "HAS SPACE", "A=B", "NULL\0BYTE"]
        for badKey in invalidKeys {
            let server = makeServer(
                secretBindings: [HubSecretBinding(capability: .githubProxy, environmentKey: badKey)]
            )
            #expect(
                throws: MCPHubConfiguration.ConfigurationError.invalidSecretBindingEnvironmentKey(
                    serverID: "github", key: badKey
                )
            ) {
                try MCPHubConfiguration(servers: [server]).validated()
            }
        }
    }

    @Test("secretBindings targeting any EnvironmentAllowKey are rejected exhaustively")
    func reservedAmbientKeysRejected() {
        for reserved in EnvironmentAllowKey.allCases {
            let server = makeServer(
                secretBindings: [HubSecretBinding(capability: .githubProxy, environmentKey: reserved.rawValue)]
            )
            #expect(
                throws: MCPHubConfiguration.ConfigurationError.secretBindingTargetsReservedEnvironmentKey(
                    serverID: "github", key: reserved.rawValue
                )
            ) {
                try MCPHubConfiguration(servers: [server]).validated()
            }
        }
    }

    @Test("duplicate environmentKey across secretBindings on one server is rejected")
    func duplicateBindingEnvironmentKeyRejected() {
        let server = makeServer(
            secretBindings: [
                HubSecretBinding(capability: .githubProxy, environmentKey: "SHARED_TOKEN"),
                HubSecretBinding(capability: .slackProxy, environmentKey: "SHARED_TOKEN"),
            ]
        )
        #expect(
            throws: MCPHubConfiguration.ConfigurationError.duplicateSecretBindingEnvironmentKey(
                serverID: "github", key: "SHARED_TOKEN"
            )
        ) {
            try MCPHubConfiguration(servers: [server]).validated()
        }
    }

    @Test("secretBindings colliding with plain environment key is rejected")
    func bindingEnvironmentCollisionRejected() {
        let server = makeServer(
            environment: ["CUSTOM_AUTH_HEADER": "placeholder"],
            secretBindings: [HubSecretBinding(capability: .slackProxy, environmentKey: "CUSTOM_AUTH_HEADER")]
        )
        #expect(
            throws: MCPHubConfiguration.ConfigurationError.secretBindingCollidesWithEnvironment(
                serverID: "github", key: "CUSTOM_AUTH_HEADER"
            )
        ) {
            try MCPHubConfiguration(servers: [server]).validated()
        }
    }

    // MARK: - Spawn-time lease injection

    @Test("injects github_proxy and slack_proxy via one-shot SecretsBroker leases at spawn time")
    func injectsBothCapabilitiesAtSpawnTime() async {
        let githubSecret = "ghp_ExampleInjectedGitHubSecretValue0123456789"
        let slackSecret = "xoxb-example-slack-secret-value-0123456789"
        let provider = InMemorySecretProvider(values: [
            githubRef: githubSecret,
            slackRef: slackSecret,
        ])
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: githubRef, .slackProxy: slackRef]
        )
        let host = RecordingHost()
        let server = makeServer(
            id: "ops",
            environment: ["LOG_LEVEL": "info"],
            secretBindings: [
                HubSecretBinding(capability: .githubProxy, environmentKey: "GITHUB_PERSONAL_ACCESS_TOKEN"),
                HubSecretBinding(capability: .slackProxy, environmentKey: "SLACK_BOT_TOKEN"),
            ]
        )
        let supervisor = UpstreamSupervisor(
            config: server,
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-lease-inject-test.jsonl"),
            secretsBroker: broker
        )
        defer { supervisor.forgetForTeardown() }

        let pipes = await supervisor.ensureRunningAsync()
        #expect(pipes != nil)
        #expect(host.recordedEnvironments.count == 1)
        let launchedEnv = host.recordedEnvironments[0]
        #expect(launchedEnv["LOG_LEVEL"] == "info")
        #expect(launchedEnv["GITHUB_PERSONAL_ACCESS_TOKEN"] == githubSecret)
        #expect(launchedEnv["SLACK_BOT_TOKEN"] == slackSecret)
        // Config itself never retains secret bytes.
        #expect(!String(describing: server).contains(githubSecret))
        #expect(!String(describing: server).contains(slackSecret))
    }

    @Test("secret-free servers still spawn cleanly with the default deny-all SecretsBroker")
    func secretFreeServerSpawnsWithDenyAllBroker() async {
        let host = RecordingHost()
        let server = makeServer(id: "memory", environment: ["LOG_LEVEL": "warn"], secretBindings: [])
        let supervisor = UpstreamSupervisor(
            config: server,
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-secretfree-test.jsonl"),
            secretsBroker: SecretsBroker()
        )
        defer { supervisor.forgetForTeardown() }

        let pipes = await supervisor.ensureRunningAsync()
        #expect(pipes != nil)
        #expect(host.recordedEnvironments == [["LOG_LEVEL": "warn"]])
    }

    @Test("deny-all SecretsBroker fails closed before launching a secret-bearing server")
    func denyAllBrokerBlocksSpawn() async {
        let host = RecordingHost()
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-denyall-test.jsonl"),
            secretsBroker: SecretsBroker()
        )
        defer { supervisor.forgetForTeardown() }

        let pipes = await supervisor.ensureRunningAsync()
        #expect(pipes == nil)
        #expect(host.recordedEnvironments.isEmpty)
    }

    @Test("partial binding failure aborts spawn and leaves no active lease behind")
    func partialBindingFailureLeavesNoLeakedLease() async {
        let provider = InMemorySecretProvider(values: [githubRef: "ghp_ValidFirstSecretValue01234567890123456"])
        // maxActiveLeases == 1 proves the first binding's lease was consumed rather than leaked.
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: githubRef, .slackProxy: slackRef],
            maxActiveLeases: 1
        )
        let host = RecordingHost()
        let server = makeServer(
            id: "ops",
            secretBindings: [
                HubSecretBinding(capability: .githubProxy, environmentKey: "GITHUB_PERSONAL_ACCESS_TOKEN"),
                HubSecretBinding(capability: .slackProxy, environmentKey: "SLACK_BOT_TOKEN"),
            ]
        )
        let supervisor = UpstreamSupervisor(
            config: server,
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-partial-test.jsonl"),
            secretsBroker: broker
        )
        defer { supervisor.forgetForTeardown() }

        let pipes = await supervisor.ensureRunningAsync()
        #expect(pipes == nil)
        #expect(host.recordedEnvironments.isEmpty)

        // Broker's single lease slot must still be free (first lease was consumed, not dangling).
        let followUp = await broker.issueLease(for: .githubProxy)
        #expect(followUp.granted == true)
    }

    @Test("respawn after upstream exit mints a fresh lease and observes rotated secret value")
    func respawnMintsFreshLeaseWithoutCaching() async {
        let provider = RotatingSecretProvider(values: ["first-token-value", "rotated-token-value"])
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: githubRef])
        let host = RecordingHost()
        let clock = ManualTestClock(Date(timeIntervalSince1970: 1_700_000_000))
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-rotate-test.jsonl"),
            secretsBroker: broker,
            now: { clock.now() }
        )
        defer { supervisor.forgetForTeardown() }

        #expect(await supervisor.ensureRunningAsync() != nil)
        #expect(host.recordedEnvironments.count == 1)
        #expect(host.recordedEnvironments[0]["GITHUB_PERSONAL_ACCESS_TOKEN"] == "first-token-value")

        supervisor.upstreamExited()
        clock.advance(5)

        #expect(await supervisor.ensureRunningAsync() != nil)
        #expect(host.recordedEnvironments.count == 2)
        #expect(host.recordedEnvironments[1]["GITHUB_PERSONAL_ACCESS_TOKEN"] == "rotated-token-value")
    }

    @Test("concurrent ensureRunningAsync calls coalesce onto one spawn and one lease")
    func concurrentSpawnsCoalesceSingleFlight() async {
        let provider = DelayedSecretProvider(value: "single-flight-secret")
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: githubRef])
        let host = RecordingHost()
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-coalesce-test.jsonl"),
            secretsBroker: broker
        )
        defer { supervisor.forgetForTeardown() }

        async let first = supervisor.ensureRunningAsync()
        async let second = supervisor.ensureRunningAsync()
        async let third = supervisor.ensureRunningAsync()
        let results = await [first, second, third]

        #expect(results.allSatisfy { $0 != nil })
        #expect(host.recordedEnvironments.count == 1)
        // One issueLease presence probe + one resolve read = exactly 2 provider reads total.
        #expect(provider.readCount == 2)
    }

    @Test("synchronous ensureRunning fails closed on a server declaring secretBindings")
    func syncEnsureRunningFailsClosedWithSecretBindings() {
        let host = RecordingHost()
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-sync-refuse-test.jsonl"),
            secretsBroker: SecretsBroker()
        )
        defer { supervisor.forgetForTeardown() }

        #expect(supervisor.ensureRunning() == nil)
        #expect(host.recordedEnvironments.isEmpty)
    }

    @Test("empty or NUL-containing secret values fail closed before launch")
    func invalidSecretValuesFailClosed() async {
        for badValue in ["", "before\0after"] {
            let provider = InMemorySecretProvider(values: [githubRef: badValue])
            let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: githubRef])
            let host = RecordingHost()
            let supervisor = UpstreamSupervisor(
                config: makeServer(),
                host: host,
                telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-badval-test.jsonl"),
                secretsBroker: broker
            )
            defer { supervisor.forgetForTeardown() }

            #expect(await supervisor.ensureRunningAsync() == nil)
            #expect(host.recordedEnvironments.isEmpty)
        }
    }

    @Test("repeated lease denials exhaust budget and recover cleanly after rearm cooldown")
    func leaseDenialExhaustsAndRearms() async {
        let provider = ToggleSecretProvider(value: nil)
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: githubRef])
        let host = RecordingHost()
        let clock = ManualTestClock(Date(timeIntervalSince1970: 1_700_000_000))
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-rearm-lease-test.jsonl"),
            secretsBroker: broker,
            maxRestarts: 2,
            rearmInterval: 60,
            now: { clock.now() }
        )
        defer { supervisor.forgetForTeardown() }

        #expect(await supervisor.ensureRunningAsync() == nil)
        #expect(await supervisor.ensureRunningAsync() == nil)
        let probesBeforeExhausted = provider.readCount

        // Exhausted — must not hammer SecretsBroker while inside cooldown.
        #expect(await supervisor.ensureRunningAsync() == nil)
        #expect(provider.readCount == probesBeforeExhausted)

        // Restore secret and advance past rearmInterval.
        provider.setValue("recovered-token-value")
        clock.advance(61)

        #expect(await supervisor.ensureRunningAsync() != nil)
        #expect(host.recordedEnvironments.count == 1)
        #expect(host.recordedEnvironments[0]["GITHUB_PERSONAL_ACCESS_TOKEN"] == "recovered-token-value")
    }

    // MARK: - MCPHub end-to-end start with SecretsBroker

    @Test("MCPHub.start injects brokered secrets into spawned server and fails closed when denied")
    func mcpHubStartUsesSecretsBroker() async throws {
        // Keep the Unix socket directory short so `<dir>/github.sock` stays well
        // below macOS's 104-byte `sockaddr_un.sun_path` cap (unlike `/var/folders/...`).
        let tempDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("ah-lease-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let config = MCPHubConfiguration(
            socketDirectory: tempDir.path,
            logDirectory: tempDir.path,
            servers: [makeServer(id: "github")]
        )

        // Deny-all broker must cause start() to throw upstreamSpawnFailed without spawning.
        let deniedHost = RecordingHost()
        let deniedHub = MCPHub(
            configuration: config,
            processHost: deniedHost,
            telemetry: HubTelemetry(jsonlPath: tempDir.appendingPathComponent("denied.jsonl").path),
            secretsBroker: SecretsBroker()
        )
        await #expect(throws: MCPHub.MCPHubError.upstreamSpawnFailed("github")) {
            try await deniedHub.start()
        }
        #expect(deniedHost.recordedEnvironments.isEmpty)

        // Wired broker must inject the resolved token at spawn time and bind the socket.
        let grantedHost = RecordingHost()
        let provider = InMemorySecretProvider(values: [githubRef: "ghp_HubEndToEndInjectedToken01234567890123"])
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: githubRef])
        let grantedHub = MCPHub(
            configuration: config,
            processHost: grantedHost,
            telemetry: HubTelemetry(jsonlPath: tempDir.appendingPathComponent("granted.jsonl").path),
            secretsBroker: broker
        )
        defer { grantedHub.stop() }
        try await grantedHub.start()

        #expect(grantedHost.recordedEnvironments.count == 1)
        #expect(
            grantedHost.recordedEnvironments[0]["GITHUB_PERSONAL_ACCESS_TOKEN"]
                == "ghp_HubEndToEndInjectedToken01234567890123"
        )
    }

    @Test("cancelPendingLaunch aborts in-flight secret launch before spawn and preserves running upstreams")
    func cancelPendingLaunchAbortsBeforeSpawnAndPreservesRunningUpstream() async {
        // 1. In-flight launch whose provider ignores cancellation and still returns
        //    a secret after cancelPendingLaunch() must NOT spawn a child process.
        let gate = NonCancellableGateProvider(value: "late-resolved-secret")
        let broker = SecretsBroker(provider: gate, catalog: [.githubProxy: githubRef])
        let host = RecordingHost()
        let supervisor = UpstreamSupervisor(
            config: makeServer(),
            host: host,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-cancel-pending-test.jsonl"),
            secretsBroker: broker
        )
        defer { supervisor.forgetForTeardown() }

        let launchTask = Task { await supervisor.ensureRunningAsync() }
        await gate.waitUntilBlocked()

        supervisor.cancelPendingLaunch(preventFutureLaunches: true)
        await gate.releaseAll()

        let pipes = await launchTask.value
        #expect(pipes == nil)
        #expect(supervisor.livePipes() == nil)
        #expect(host.recordedEnvironments.isEmpty)

        // Subsequent launch attempts after preventFutureLaunches stay blocked.
        #expect(await supervisor.ensureRunningAsync() == nil)
        #expect(host.recordedEnvironments.isEmpty)

        // 2. An already-running upstream stays live across cancelPendingLaunch().
        let runningHost = RecordingHost()
        let runningBroker = SecretsBroker(
            provider: InMemorySecretProvider(values: [githubRef: "already-running-secret"]),
            catalog: [.githubProxy: githubRef]
        )
        let runningSupervisor = UpstreamSupervisor(
            config: makeServer(id: "github-live"),
            host: runningHost,
            telemetry: HubTelemetry(jsonlPath: "/tmp/andromeda-mcp-hub-preserve-live-test.jsonl"),
            secretsBroker: runningBroker
        )
        defer { runningSupervisor.forgetForTeardown() }

        #expect(await runningSupervisor.ensureRunningAsync() != nil)
        runningSupervisor.cancelPendingLaunch(preventFutureLaunches: true)
        #expect(runningSupervisor.livePipes() != nil)
        #expect(runningHost.recordedEnvironments.count == 1)
    }

    @Test("MCPHub.stop cancels pending respawn secret launch without spawning an orphan process")
    func mcpHubStopCancelsPendingRespawnLaunch() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("ah-stop-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let gate = NonCancellableGateProvider(value: "late-hub-respawn-secret")
        let broker = SecretsBroker(provider: gate, catalog: [.githubProxy: githubRef])
        let host = RecordingHost()
        let config = MCPHubConfiguration(
            socketDirectory: tempDir.path,
            logDirectory: tempDir.path,
            servers: [makeServer(id: "github")]
        )
        let hub = MCPHub(
            configuration: config,
            processHost: host,
            telemetry: HubTelemetry(jsonlPath: tempDir.appendingPathComponent("stop.jsonl").path),
            secretsBroker: broker
        )

        let startTask = Task {
            try await hub.start()
        }
        await gate.waitUntilBlocked()

        // Stop the hub while the supervisor's in-flight launch is awaiting secret lookup.
        hub.stop()
        await gate.releaseAll()

        do {
            try await startTask.value
            Issue.record("expected MCPHub.start() to fail after stop() cancelled pending launch")
        } catch let error as MCPHub.MCPHubError {
            #expect(error == .upstreamSpawnFailed("github"))
        }
        #expect(host.recordedEnvironments.isEmpty)
    }

    // MARK: - Telemetry privacy & stderr token redaction

    @Test("lease telemetry events carry curtain metadata only and cover all failure reasons")
    func leaseTelemetryIsPrivacySafeAndExhaustive() {
        let injected = HubTelemetry.encode(
            event: .secretLeaseInjected(
                serverID: "github",
                capability: .githubProxy,
                environmentKey: "GITHUB_PERSONAL_ACCESS_TOKEN"
            )
        )
        #expect(injected.contains(#""kind":"upstream.secret_lease_injected""#))
        #expect(injected.contains(#""f_capability":"github_proxy""#))
        #expect(injected.contains(#""f_env_key":"GITHUB_PERSONAL_ACCESS_TOKEN""#))

        for reason in HubSecretLeaseFailureReason.allCases {
            let line = HubTelemetry.encode(
                event: .secretLeaseDenied(serverID: "slack", capability: .slackProxy, reason: reason)
            )
            #expect(line.contains(#""kind":"upstream.secret_lease_denied""#))
            #expect(line.contains(#""f_capability":"slack_proxy""#))
            #expect(line.contains(#""f_reason":"\#(reason.rawValue)""#))
        }
    }

    @Test("DiagnosticScrub redacts bare GitHub PAT and Slack tokens even without keyword markers")
    func diagnosticScrubRedactsBareProxyTokens() {
        let bareGitHub = Data("auth failed for ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\n".utf8)
        let bareFineGrainedGitHub = Data("rejected github_pat_11ABCDEFG_0123456789abcdef\n".utf8)
        let bareSlack = Data("upstream echoed xoxb-1234567890-abcdef123456\n".utf8)

        #expect(DiagnosticScrub.tail(bareGitHub) == "<redacted>")
        #expect(DiagnosticScrub.tail(bareFineGrainedGitHub) == "<redacted>")
        #expect(DiagnosticScrub.tail(bareSlack) == "<redacted>")
    }
}

// MARK: - Test doubles

/// Protocol stand-in that captures every spawned environment dictionary without launching real processes.
/// `@unchecked Sendable`: `lock` guards `environments`.
private final class RecordingHost: UpstreamProcessHosting, @unchecked Sendable {
    private let lock = NSLock()
    private var environments: [[String: String]] = []

    var recordedEnvironments: [[String: String]] {
        lock.lock(); defer { lock.unlock() }
        return environments
    }

    func launch(command: String, arguments: [String], environment: [String: String]) -> UpstreamPipes? {
        lock.lock()
        environments.append(environment)
        lock.unlock()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        return UpstreamPipes(
            stdin: stdin.fileHandleForWriting,
            stdout: stdout.fileHandleForReading,
            stderr: stderr.fileHandleForReading
        )
    }
}

/// Returns each configured secret value across consecutive lease pairs (probe + resolve).
/// `@unchecked Sendable`: `lock` guards `reads`.
private final class RotatingSecretProvider: SecretProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let values: [String]
    private var reads = 0

    init(values: [String]) {
        self.values = values
    }

    func secret(for reference: SecretReference) async throws -> String {
        let index: Int = lock.withLock {
            let pairIndex = reads / 2
            reads += 1
            return min(pairIndex, values.count - 1)
        }
        return values[index]
    }
}

/// Suspends briefly on lookup so concurrent spawns overlap in flight.
/// `@unchecked Sendable`: `lock` guards `reads`.
private final class DelayedSecretProvider: SecretProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let value: String
    private var reads = 0

    init(value: String) {
        self.value = value
    }

    var readCount: Int {
        lock.withLock { reads }
    }

    func secret(for reference: SecretReference) async throws -> String {
        lock.withLock { reads += 1 }
        try await Task.sleep(for: .milliseconds(30))
        return value
    }
}

/// Mutable provider used to prove exhaustion + rearm recovery when a secret becomes available.
/// `@unchecked Sendable`: `lock` guards `currentValue` and `reads`.
private final class ToggleSecretProvider: SecretProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var currentValue: String?
    private var reads = 0

    init(value: String?) {
        self.currentValue = value
    }

    var readCount: Int {
        lock.withLock { reads }
    }

    func setValue(_ value: String?) {
        lock.withLock { currentValue = value }
    }

    func secret(for reference: SecretReference) async throws -> String {
        let value: String? = lock.withLock {
            reads += 1
            return currentValue
        }
        guard let value else {
            throw SecretProviderError.notFound(service: reference.service, account: reference.account)
        }
        return value
    }
}

/// Deterministic test clock. `@unchecked Sendable`: `lock` guards `date`.
private final class ManualTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) {
        self.date = date
    }

    func now() -> Date {
        lock.withLock { date }
    }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { date.addTimeInterval(seconds) }
    }
}

/// Suspends inside `secret(for:)` without reacting to task cancellation (mirroring a
/// blocking Keychain read that cannot interrupt `SecItemCopyMatching`), proving that
/// `cancelPendingLaunch` / `MCPHub.stop()` still aborts before `host.launch(...)`.
private actor NonCancellableGateProvider: SecretProviding {
    private let value: String
    private var released = false
    private var hasBlocked = false
    private var blockedWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<String, Never>] = []

    init(value: String) {
        self.value = value
    }

    func waitUntilBlocked() async {
        if hasBlocked { return }
        await withCheckedContinuation { continuation in
            blockedWaiters.append(continuation)
        }
    }

    func releaseAll() {
        released = true
        let pending = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: value)
        }
    }

    func secret(for reference: SecretReference) async throws -> String {
        if released { return value }
        hasBlocked = true
        let waiters = blockedWaiters
        blockedWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
        return await withCheckedContinuation { continuation in
            if released {
                continuation.resume(returning: value)
            } else {
                releaseWaiters.append(continuation)
            }
        }
    }
}
