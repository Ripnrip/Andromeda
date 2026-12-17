// AndromedaMCPHub — upstream supervisor: owns one Process per hosted server.
//
// Spawns the RESOLVED executable directly (no `npm exec` at runtime — the
// sprawl blob dies here). Restart budget with exponential backoff, stdin/
// stdout pipes owned by the hub, exits surfaced as telemetry. Process
// handles sit behind a protocol for fixture-based tests (guardian-plan
// discipline: tests never spawn or kill real processes).

import AndromedaSecrets
import Foundation

#if canImport(OSLog)
    import os
#endif

// MARK: - Process factory (injectable)

/// Creates and runs child processes — protocol-injected for tests.
public protocol UpstreamProcessHosting: Sendable {
    /// Launch the resolved command; return its stdin/stdout file handles.
    func launch(command: String, arguments: [String], environment: [String: String])
        -> UpstreamPipes?
}

/// The live pipes of one running upstream.
public struct UpstreamPipes: Sendable {
    public let stdin: FileHandle
    public let stdout: FileHandle
    public let stderr: FileHandle

    public init(stdin: FileHandle, stdout: FileHandle, stderr: FileHandle) {
        self.stdin = stdin
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Environment keys every hosted server needs. An enum — not a Set<String>
/// of magic strings — so the allowlist is exhaustive by construction, its
/// membership is CaseIterable-testable, and a typo cannot silently admit a
/// key that was never reviewed (Codex P1: copying the ambient environment
/// hands every hosted process all credentials in scope of whoever launched
/// the hub, bypassing the per-server env entirely). Secrets-bearing
/// servers get their keys via the hub config's `environment` (broker lane
/// later) — never ambient.
public enum EnvironmentAllowKey: String, CaseIterable, Sendable {
    case path = "PATH"
    case home = "HOME"
    case lang = "LANG"
    case lcAll = "LC_ALL"
    case tmpdir = "TMPDIR"
    case xdgCacheHome = "XDG_CACHE_HOME"
}

/// Real process host — Foundation `Process`.
public struct ProcessUpstreamHost: UpstreamProcessHosting {
    public init() {}

    /// The ambient keys that survive into a hosted process. Derived from
    /// the enum, never hand-maintained (drift between the two was the
    /// failure mode of the raw-string Set).
    static var environmentAllowlist: Set<String> {
        Set(EnvironmentAllowKey.allCases.map(\.rawValue))
    }

    public func launch(
        command: String, arguments: [String], environment: [String: String]
    ) -> UpstreamPipes? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment.filter { key, _ in
            Self.environmentAllowlist.contains(key)
        }
        for (key, value) in environment {
            env[key] = value
        }
        process.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }
        // Keep the process object alive for the pipes' lifetime: the hub
        // never terminates upstreams it did not decide to stop.
        objc_setAssociatedObject(
            stdoutPipe, &ProcessUpstreamHost.processSlot, process, .OBJC_ASSOCIATION_RETAIN
        )
        return UpstreamPipes(
            stdin: stdinPipe.fileHandleForWriting,
            stdout: stdoutPipe.fileHandleForReading,
            stderr: stderrPipe.fileHandleForReading
        )
    }

    private nonisolated(unsafe) static var processSlot: UInt8 = 0
}

// MARK: - Supervisor

/// Owns ONE hosted server's upstream process lifecycle. NSLock-guarded
/// class, not an actor: the hub's callback I/O (readability handlers) is
/// nonisolated and needs synchronous access to pipe state.
///
/// `@unchecked Sendable`: all mutable state (`_pipes`, `restartCount`,
/// `backoff`, `nextEligibleLaunchAt`, `exhaustedSince`, `inFlightLaunch`,
/// `generation`) is accessed exclusively under `lock` inside synchronous helpers.
public final class UpstreamSupervisor: @unchecked Sendable {
    private let config: HubServerConfig
    private let host: UpstreamProcessHosting
    private let telemetry: HubTelemetry
    private let secretInjector: HubSecretLeaseInjector
    private let lock = NSLock()
    private var _pipes: UpstreamPipes?
    private var inFlightLaunch: Task<UpstreamPipes?, Never>?
    private var generation: UInt64 = 0
    /// Cleared on hub `stop()` so racing respawn waiters cannot launch after shutdown.
    private var acceptingLaunches = true
    private var restartCount = 0
    private let maxRestarts: Int
    private var backoff: TimeInterval = 1
    /// Earliest instant a respawn may be attempted after an exit (the
    /// enforced backoff window — Codex round 3).
    private var nextEligibleLaunchAt: Date?
    /// When the budget first stuck. Nil until exhaustion. Cleared on rearm.
    private var exhaustedSince: Date?
    /// How long a stuck budget waits before it may launch again.
    private let rearmInterval: TimeInterval
    /// Injected clock so tests can cross the rearm window without sleeping.
    private let now: @Sendable () -> Date

    public init(
        config: HubServerConfig,
        host: UpstreamProcessHosting = ProcessUpstreamHost(),
        telemetry: HubTelemetry = HubTelemetry.shared,
        secretsBroker: SecretsBroker = SecretsBroker(),
        maxRestarts: Int = 5,
        rearmInterval: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.config = config
        self.host = host
        self.telemetry = telemetry
        self.secretInjector = HubSecretLeaseInjector(broker: secretsBroker)
        self.maxRestarts = maxRestarts
        self.rearmInterval = rearmInterval
        self.now = now
    }

    public var serverID: String {
        config.id
    }

    // MARK: Lifecycle

    private enum AsyncLaunchAction {
        case running(UpstreamPipes)
        case wait(Task<UpstreamPipes?, Never>)
        case blocked
    }

    /// Synchronous spawn path for secret-free servers.
    ///
    /// Servers declaring `secretBindings` fail closed here rather than spawning
    /// without their brokered credentials; callers use `ensureRunningAsync()`.
    public func ensureRunning() -> UpstreamPipes? {
        lock.lock(); defer { lock.unlock() }
        if let pipes = _pipes {
            return pipes
        }
        guard canAttemptLaunchLocked() else {
            return nil
        }
        if let firstBinding = config.secretBindings.first {
            telemetry.event(.secretLeaseDenied(
                serverID: config.id,
                capability: firstBinding.capability,
                reason: .asyncSpawnRequired
            ))
            restartCount += 1
            telemetry.event(.upstreamSpawnFailed(serverID: config.id, attempt: restartCount))
            return nil
        }
        guard let pipes = host.launch(
            command: config.command,
            arguments: config.arguments,
            environment: config.environment
        ) else {
            restartCount += 1
            telemetry.event(.upstreamSpawnFailed(serverID: config.id, attempt: restartCount))
            return nil
        }
        _pipes = pipes
        telemetry.event(.upstreamSpawned(
            serverID: config.id, command: config.command, attempt: restartCount
        ))
        return pipes
    }

    /// Async spawn / respawn path that resolves fresh one-shot `SecretsBroker`
    /// leases immediately before `host.launch(...)` without caching secret bytes.
    ///
    /// Concurrent callers arriving while a launch is in flight coalesce onto one
    /// single-flight task so only one child process and one set of leases are used.
    public func ensureRunningAsync() async -> UpstreamPipes? {
        switch prepareAsyncLaunch() {
        case let .running(pipes):
            return pipes
        case let .wait(task):
            return await task.value
        case .blocked:
            return nil
        }
    }

    /// Atomically checks live pipes, single-flight in-flight launch, and restart
    /// budget under `lock` before creating the single launch task.
    private func prepareAsyncLaunch() -> AsyncLaunchAction {
        lock.lock(); defer { lock.unlock() }
        if let pipes = _pipes {
            return .running(pipes)
        }
        if let existing = inFlightLaunch {
            return .wait(existing)
        }
        guard canAttemptLaunchLocked() else {
            return .blocked
        }
        let launchGeneration = generation
        let task = Task<UpstreamPipes?, Never> { [self] in
            let leaseResult = await secretInjector.resolveEnvironment(
                for: config,
                telemetry: telemetry
            )
            let injectedEnv: [String: String]
            switch leaseResult {
            case let .success(resolved):
                injectedEnv = resolved
            case .failure:
                recordAsyncLaunchFailure(launchGeneration: launchGeneration)
                return nil
            }

            // Abort before spawning if hub shutdown or upstream exit superseded this launch.
            guard !Task.isCancelled, isCurrentLaunchGeneration(launchGeneration) else {
                return nil
            }

            // Secrets stay strictly local to this single launch call.
            var mergedEnvironment = config.environment
            for (key, value) in injectedEnv {
                mergedEnvironment[key] = value
            }

            guard let pipes = host.launch(
                command: config.command,
                arguments: config.arguments,
                environment: mergedEnvironment
            ) else {
                recordAsyncLaunchFailure(launchGeneration: launchGeneration)
                return nil
            }

            return finishAsyncLaunch(pipes: pipes, launchGeneration: launchGeneration)
        }
        inFlightLaunch = task
        return .wait(task)
    }

    /// Evaluates restart budget, rearm cooldown, and backoff window. Caller holds `lock`.
    private func canAttemptLaunchLocked() -> Bool {
        guard acceptingLaunches else {
            return false
        }
        if restartCount >= maxRestarts {
            // Emit once. The old guard logged exhausted on every shim
            // reconnect, which filled the jsonl and never recovered.
            if exhaustedSince == nil {
                exhaustedSince = now()
                telemetry.event(.upstreamExhausted(serverID: config.id, restarts: restartCount))
            }
            let since = exhaustedSince ?? now()
            guard now().timeIntervalSince(since) >= rearmInterval else {
                return false
            }
            restartCount = 0
            exhaustedSince = nil
            backoff = 1
            nextEligibleLaunchAt = nil
            telemetry.event(.upstreamRearmed(serverID: config.id))
        }
        if let eligible = nextEligibleLaunchAt, now() < eligible {
            return false
        }
        return true
    }

    private func recordAsyncLaunchFailure(launchGeneration: UInt64) {
        lock.lock(); defer { lock.unlock() }
        guard generation == launchGeneration else { return }
        inFlightLaunch = nil
        restartCount += 1
        telemetry.event(.upstreamSpawnFailed(serverID: config.id, attempt: restartCount))
    }

    private func finishAsyncLaunch(pipes: UpstreamPipes, launchGeneration: UInt64) -> UpstreamPipes? {
        lock.lock()
        guard generation == launchGeneration, acceptingLaunches else {
            lock.unlock()
            try? pipes.stdin.close()
            try? pipes.stdout.close()
            try? pipes.stderr.close()
            return nil
        }
        inFlightLaunch = nil
        _pipes = pipes
        let attempt = restartCount
        lock.unlock()
        telemetry.event(.upstreamSpawned(
            serverID: config.id, command: config.command, attempt: attempt
        ))
        return pipes
    }

    /// The live pipes, if an upstream is currently running (Codex round 3:
    /// callers resolving stdin per write must see respawns immediately).
    public func livePipes() -> UpstreamPipes? {
        lock.lock(); defer { lock.unlock() }
        return _pipes
    }

    /// Called when the stdout pipe closes (upstream died): clears state so
    /// the next `ensureRunning` / `ensureRunningAsync` respawns under the budget.
    /// The backoff window is ENFORCED here (Codex round 3): launch refuses to
    /// run again until `nextEligibleLaunchAt` has passed, so a crashing
    /// upstream cannot burn the whole budget in a tight reconnect loop.
    public func upstreamExited() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        _pipes = nil
        inFlightLaunch?.cancel()
        inFlightLaunch = nil
        restartCount += 1
        backoff = min(backoff * 2, 30)
        nextEligibleLaunchAt = now().addingTimeInterval(backoff)
        telemetry.event(.upstreamExited(serverID: config.id, restarts: restartCount))
        // 🔁 a restart is now scheduled — the decision point the agent host
        // cannot otherwise see (the exit alone reads as terminal).
        if restartCount <= maxRestarts {
            telemetry.event(.upstreamRestartScheduled(
                serverID: config.id, restarts: restartCount, backoffSeconds: backoff
            ))
        }
    }

    /// Write one line to the live upstream's stdin (used by the hub to
    /// answer server-initiated requests itself). Nil-returning no-op when
    /// no upstream is live.
    public func writeUpstream(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        _ = try? _pipes?.stdin.write(contentsOf: data)
    }

    private func isCurrentLaunchGeneration(_ launchGeneration: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == launchGeneration && acceptingLaunches
    }

    /// Cancels any in-flight async launch (e.g., awaiting `SecretsBroker` lease
    /// resolution) without disturbing an upstream that is already running.
    public func cancelPendingLaunch(preventFutureLaunches: Bool = false) {
        let pending: Task<UpstreamPipes?, Never>? = lock.withLock {
            if preventFutureLaunches {
                acceptingLaunches = false
            }
            guard let existing = inFlightLaunch else {
                return nil
            }
            generation &+= 1
            inFlightLaunch = nil
            return existing
        }
        pending?.cancel()
    }

    /// Test/teardown hook.
    public func forgetForTeardown() {
        let pending: Task<UpstreamPipes?, Never>? = lock.withLock {
            generation &+= 1
            acceptingLaunches = true
            let existing = inFlightLaunch
            inFlightLaunch = nil
            _pipes = nil
            restartCount = 0
            exhaustedSince = nil
            nextEligibleLaunchAt = nil
            return existing
        }
        pending?.cancel()
    }
}
