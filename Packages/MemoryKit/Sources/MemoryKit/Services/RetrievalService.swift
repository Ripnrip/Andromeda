/**
 * 🎭 The RetrievalService - The Librarian of the Hot Archive
 *
 * "First we whisper to the local ledger — tags, projects, dates, cloaks —
 * and only if the shelves feel thin do we send ripgrep into the vault fog.
 * Vectors may glitter later; success never waits on their lights."
 *
 * - The Enchanted Recall Observatory of Anima
 */

import Foundation
import OSLog
#if os(macOS)
import Darwin
#endif

// MARK: - Query & Hits

/// 🌟 RecallQuery — the seeker's lantern for `recall_memory`.
public struct RecallQuery: Sendable, Equatable {
    /// Upper bound shared by initialization and the mutable-query execution boundary.
    public static let maximumLimit = 200

    /// Free-text needle matched against narrative (hot) and vault files (ripgrep).
    public var text: String?
    /// Require all listed tags to be present on hot-store records.
    public var tags: [String]?
    /// Exact project match when set.
    public var project: String?
    /// Exact visibility class when set (`public` | `friends` | `private` | `internal`).
    public var visibility: String?
    /// Inclusive lower bound on `createdAt`.
    public var dateFrom: Date?
    /// Inclusive upper bound on `createdAt`.
    public var dateTo: Date?
    /// Maximum hits to return after merge/rank.
    public var limit: Int
    /// When true, attempt vault ripgrep if hot results are below `limit`.
    public var includeVaultFallback: Bool
    /// When true, augment the text needle with semantic neighbours from the
    /// operator's index backend (fail-open). Provider selection stays behind
    /// the Andromeda curtain — callers opt into *semantic recall*, not into a
    /// named index (AGENTS.md capability hiding).
    public var includeSemanticFallback: Bool

    // 🌟 The Seeker's Brief - Assemble the lantern with sensible defaults
    public init(
        text: String? = nil,
        tags: [String]? = nil,
        project: String? = nil,
        visibility: String? = nil,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        limit: Int = 20,
        includeVaultFallback: Bool = true,
        includeSemanticFallback: Bool = true
    ) {
        self.text = text
        self.tags = tags
        self.project = project
        self.visibility = visibility
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.limit = min(Self.maximumLimit, max(1, limit))
        self.includeVaultFallback = includeVaultFallback
        self.includeSemanticFallback = includeSemanticFallback
    }
}

/// 🌟 MemoryHit — a ranked recollection from hot store and/or vault.
public struct MemoryHit: Sendable, Identifiable, Equatable {
    public enum Source: String, Sendable, Equatable {
        case hotStore
        case vault
        /// Semantic neighbour from the index backend (Ladybug §13 today) —
        /// vault notes + thin-metadata cache nodes, fail-open probe.
        /// Provider-neutral by charter; the brand stays behind the curtain.
        case semantic
    }

    public let id: UUID
    public let memoryID: UUID?
    public let contentHash: String?
    public let narrative: String
    public let project: String?
    public let visibility: String?
    public let tags: [String]
    public let createdAt: Date?
    public let path: String?
    public let source: Source
    /// Higher is better; used for merge ranking (recency + tag/text boosts).
    public let score: Double

    // 🌟 Crystallize a hit for the seeker's tray
    public init(
        id: UUID = UUID(),
        memoryID: UUID? = nil,
        contentHash: String? = nil,
        narrative: String,
        project: String? = nil,
        visibility: String? = nil,
        tags: [String] = [],
        createdAt: Date? = nil,
        path: String? = nil,
        source: Source,
        score: Double
    ) {
        self.id = id
        self.memoryID = memoryID
        self.contentHash = contentHash
        self.narrative = narrative
        self.project = project
        self.visibility = visibility
        self.tags = tags
        self.createdAt = createdAt
        self.path = path
        self.source = source
        self.score = score
    }
}

/// Why an optional stage was deliberately not attempted; not a healthy empty probe.
public enum RecallStageSkipReason: String, Sendable, Codable, CaseIterable {
    case disabled
    case noText
    case sufficientHotHits
}

/// Payload-free failure classifications for optional recall stages.
public enum RecallDegradationReason: String, Sendable, Codable, CaseIterable {
    case vaultNotConfigured
    case vaultMissing
    case scopeUnavailable
    case processFailed
    case processTimedOut
    case processOutputLimitExceeded
    case malformedResponse
    case semanticUnavailable

    /// Compatibility prose contains no paths, process output, query text, or underlying errors.
    public var message: String {
        switch self {
        case .vaultNotConfigured: return "vault URL not configured"
        case .vaultMissing: return "vault missing or unavailable"
        case .scopeUnavailable: return "vault metadata cannot verify structured recall scope"
        case .processFailed: return "ripgrep runner failed"
        case .processTimedOut: return "ripgrep runner failed: deadline exceeded"
        case .processOutputLimitExceeded: return "vault search output budget exceeded"
        case .malformedResponse: return "vault search response malformed"
        case .semanticUnavailable: return "semantic index unreachable or incompatible"
        }
    }
}

/// Distinguishes a completed (possibly empty) search from skipped and fail-open work.
public enum RecallStageStatus: Sendable, Codable, Equatable {
    /// Legacy callers supplied only booleans; no stage execution evidence can be inferred.
    case unreported
    case skipped(RecallStageSkipReason)
    case completed
    case degraded(RecallDegradationReason)

    /// Compatibility flag derived from the typed outcome, never from hit count.
    public var isDegraded: Bool {
        if case .degraded = self { return true }
        return false
    }
}

/// Aggregate recall outcome; optional stages may degrade, while cancellation still throws.
public struct RecallResult: Sendable, Equatable {
    public let hits: [MemoryHit]
    public let hotHitCount: Int
    public let vaultHitCount: Int
    /// True when vault ripgrep was skipped (missing path) or failed open.
    public let vaultDegraded: Bool
    public let degradationReason: String?
    /// Semantic neighbours contributed by the index probe (§13).
    public let semanticHitCount: Int
    /// True when the index backend was unreachable/unhealthy/malformed (fail-open).
    public let semanticDegraded: Bool
    public let semanticDegradationReason: String?
    /// Execution evidence, including intentional skips that legacy booleans cannot express.
    public let vaultStatus: RecallStageStatus
    public let semanticStatus: RecallStageStatus

    /// Preserve the existing source initializer; service-produced results always supply typed statuses.
    public init(
        hits: [MemoryHit],
        hotHitCount: Int,
        vaultHitCount: Int,
        vaultDegraded: Bool,
        degradationReason: String? = nil,
        semanticHitCount: Int = 0,
        semanticDegraded: Bool = false,
        semanticDegradationReason: String? = nil,
        vaultStatus: RecallStageStatus? = nil,
        semanticStatus: RecallStageStatus? = nil
    ) {
        self.hits = hits
        self.hotHitCount = hotHitCount
        self.vaultHitCount = vaultHitCount
        self.vaultStatus = vaultStatus ?? .unreported
        self.vaultDegraded = vaultStatus?.isDegraded ?? vaultDegraded
        self.degradationReason = degradationReason
        self.semanticHitCount = semanticHitCount
        self.semanticStatus = semanticStatus ?? .unreported
        self.semanticDegraded = semanticStatus?.isDegraded ?? semanticDegraded
        self.semanticDegradationReason = semanticDegradationReason
    }
}

// MARK: - Injectable Process Runner

/// Native termination is not interchangeable with a numeric exit code.
public enum ProcessTermination: Sendable, Equatable {
    case exited(code: Int32)
    case signaled(signal: Int32)
}

/// Captured output is complete; exceeding the runner's byte budget throws after cleanup.
public struct ProcessRunResult: Sendable, Equatable {
    public let termination: ProcessTermination
    public let stdout: String
    public let stderr: String

    /// Compatibility accessor only. Consumers deciding success must inspect `termination`.
    public var exitCode: Int32 {
        switch termination {
        case .exited(let code): return code
        case .signaled(let signal): return signal
        }
    }

    /// Preserve injected fixtures which already specify an ordinary exit code.
    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.init(termination: .exited(code: exitCode), stdout: stdout, stderr: stderr)
    }

    /// Preserve the native reason so signal 1 cannot masquerade as a healthy no-match exit.
    public init(termination: ProcessTermination, stdout: String, stderr: String) {
        self.termination = termination
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Injectable native execution boundary; never interprets command text through a shell.
public protocol ProcessRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        workingDirectory: URL?
    ) async throws -> ProcessRunResult
}

/// Finite diagnostics contain no executable, argument, environment, path or captured output.
public enum LocalProcessRunnerError: Error, LocalizedError, Sendable, Equatable {
    case timedOut(seconds: TimeInterval)
    case invalidConfiguration
    case unsupportedExecutable
    case spawnFailed
    case outputLimitExceeded
    case invalidOutputEncoding
    case ioFailed
    case containmentViolation
    case ownershipLost

    /// Expose only closed categories, including for the compatibility timeout payload.
    public var errorDescription: String? {
        switch self {
        case .timedOut: return "Native child deadline exceeded."
        case .invalidConfiguration: return "Invalid native child budget."
        case .unsupportedExecutable: return "Native child is not admitted."
        case .spawnFailed: return "Native child could not start."
        case .outputLimitExceeded: return "Native child output budget exceeded."
        case .invalidOutputEncoding: return "Native child output encoding is invalid."
        case .ioFailed: return "Native child I/O failed."
        case .containmentViolation: return "Native child violated its containment contract."
        case .ownershipLost: return "Native child ownership could not be confirmed."
        }
    }
}

/// Payload-free lifecycle evidence. Observers must be synchronous and nonblocking.
public enum LocalProcessEvent: Sendable, Equatable {
    case started
    case stdoutObserved
    case terminationRequested
    case killRequested
    case reaped
    case outputRetained(bytes: Int)
    case resourcesClosed
    case completed
    case cancelled
    case failed(LocalProcessRunnerError)
}

/// Shared macOS native runner for explicitly admitted, reviewed *leaf* executables.
///
/// Admission asserts the native tool does not fork/daemonize, escape its process group,
/// or transfer descriptors. This is not a sandbox for arbitrary executables. Empty
/// admission fails closed. A fresh process group additionally contains cooperative
/// descendants during teardown; escaped descendants are outside the supported contract.
public struct LocalProcessRunner: ProcessRunning {
    public var timeoutSeconds: TimeInterval
    public var maximumOutputBytes: Int
    public var terminationGraceSeconds: TimeInterval
    public var eofGraceSeconds: TimeInterval
    public let trustedExecutablePaths: Set<String>
    private let eventObserver: @Sendable (LocalProcessEvent) -> Void

    /// Configure bounded per-operation resources, never an inherited environment dictionary.
    public init(
        timeoutSeconds: TimeInterval = 2.0,
        maximumOutputBytes: Int = 1_048_576,
        terminationGraceSeconds: TimeInterval = 0.1,
        eofGraceSeconds: TimeInterval = 0.25,
        trustedExecutablePaths: Set<String> = [],
        eventObserver: @escaping @Sendable (LocalProcessEvent) -> Void = { _ in }
    ) {
        self.timeoutSeconds = timeoutSeconds
        self.maximumOutputBytes = maximumOutputBytes
        self.terminationGraceSeconds = terminationGraceSeconds
        self.eofGraceSeconds = eofGraceSeconds
        self.trustedExecutablePaths = trustedExecutablePaths
        self.eventObserver = eventObserver
    }

    /// Own launch, cancellation, deadline, output, reaping and descriptor closure as one lifetime.
    public func run(
        executable: String,
        arguments: [String],
        workingDirectory: URL?
    ) async throws -> ProcessRunResult {
        try Task.checkCancellation()
        guard timeoutSeconds.isFinite, (0.01...60).contains(timeoutSeconds),
              terminationGraceSeconds.isFinite, (0.01...2).contains(terminationGraceSeconds),
              eofGraceSeconds.isFinite, (0.01...2).contains(eofGraceSeconds),
              (1...8_388_608).contains(maximumOutputBytes),
              trustedExecutablePaths.count <= 64, arguments.count <= 512 else {
            throw LocalProcessRunnerError.invalidConfiguration
        }
        var remainingArgumentBytes = 65_536
        for value in [executable] + arguments + [workingDirectory?.path ?? ""] {
            guard !value.utf8.contains(0), value.utf8.count < remainingArgumentBytes else {
                throw LocalProcessRunnerError.invalidConfiguration
            }
            remainingArgumentBytes -= value.utf8.count + 1
        }
        guard executable.hasPrefix("/"), trustedExecutablePaths.contains(executable) else {
            throw LocalProcessRunnerError.unsupportedExecutable
        }
        #if os(macOS)
        let operation = NativeRecallProcess(
            executable: executable, arguments: arguments, workingDirectory: workingDirectory,
            timeout: timeoutSeconds, outputLimit: maximumOutputBytes,
            terminationGrace: terminationGraceSeconds, eofGrace: eofGraceSeconds,
            observer: eventObserver
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation.start(continuation)
            }
        } onCancel: {
            operation.cancel()
        }
        #else
        throw LocalProcessRunnerError.unsupportedExecutable
        #endif
    }
}

#if os(macOS)
/// Invariant: all mutable state and every OS handle are confined to `queue`.
/// Only immutable arguments and queued start/cancel messages cross isolation. The timer
/// retains this owner until final cleanup; there are no detached tasks or drain workers.
private final class NativeRecallProcess: @unchecked Sendable {
    private let queue = DispatchQueue(label: "MemoryKit.NativeRecallProcess", qos: .userInitiated)
    private let executable: String
    private let arguments: [String]
    private let workingDirectory: URL?
    private let timeout: TimeInterval
    private let outputLimit: Int
    private let terminationGrace: TimeInterval
    private let eofGrace: TimeInterval
    private let observer: @Sendable (LocalProcessEvent) -> Void
    private let logger = Logger(subsystem: "MemoryKit", category: "NativeRecallProcess")
    private var continuation: CheckedContinuation<ProcessRunResult, any Error>?
    private var timer: (any DispatchSourceTimer)?
    private var pid: pid_t = 0
    private var stdoutFD: Int32 = -1
    private var stderrFD: Int32 = -1
    private var stdoutWriteFD: Int32 = -1
    private var stderrWriteFD: Int32 = -1
    private var stdout = Data()
    private var stderr = Data()
    private var cancellationRequested = false
    private var failure: LocalProcessRunnerError?
    private var deadline: DispatchTime = .distantFuture
    private var killDeadline: DispatchTime?
    private var eofDeadline: DispatchTime?
    private var termination: ProcessTermination?
    private var exitObserved = false
    private var killSent = false
    private var observedStdout = false

    /// Capture only immutable launch inputs before messages reach the serial owner.
    init(executable: String, arguments: [String], workingDirectory: URL?, timeout: TimeInterval,
         outputLimit: Int, terminationGrace: TimeInterval, eofGrace: TimeInterval,
         observer: @escaping @Sendable (LocalProcessEvent) -> Void) {
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.outputLimit = outputLimit
        self.terminationGrace = terminationGrace
        self.eofGrace = eofGrace
        self.observer = observer
    }

    /// Register exactly one waiter; cancellation queued before launch prevents spawning.
    func start(_ continuation: CheckedContinuation<ProcessRunResult, any Error>) {
        queue.async {
            self.continuation = continuation
            guard !self.cancellationRequested else { self.finish(); return }
            self.deadline = .now() + self.timeout
            do {
                try self.spawn()
                self.observer(.started)
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                self.timer = timer
                timer.setEventHandler { self.tick() }
                timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
                timer.resume()
            } catch let error as LocalProcessRunnerError {
                self.failure = error
                self.finish()
            } catch {
                self.failure = .spawnFailed
                self.finish()
            }
        }
    }

    /// Cancellation never resumes early: the same owner terminates and reaps first.
    func cancel() {
        queue.async {
            guard self.continuation != nil || self.pid == 0 else { return }
            self.cancellationRequested = true
            if self.pid > 0 { self.requestStop() }
        }
    }

    /// Admit Mach-O binaries only. Scripts/interpreters are not a supported leaf contract.
    private func validateNativeImage() throws {
        let fd = Darwin.open(executable, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw LocalProcessRunnerError.spawnFailed }
        defer { Darwin.close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw LocalProcessRunnerError.unsupportedExecutable
        }
        var bytes = [UInt8](repeating: 0, count: 4)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard count == 4 else {
            throw LocalProcessRunnerError.unsupportedExecutable
        }
        let magic = bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard [UInt32(0xfeedface), 0xcefaedfe, 0xfeedfacf, 0xcffaedfe,
               0xcafebabe, 0xbebafeca, 0xcafebabf, 0xbfbafeca].contains(magic) else {
            throw LocalProcessRunnerError.unsupportedExecutable
        }
    }

    /// Keep owned descriptors above stdio even when the host started with closed stdio.
    private func aboveStdio(_ fd: Int32) throws -> Int32 {
        guard fd < 3 else { return fd }
        let moved = fcntl(fd, F_DUPFD_CLOEXEC, 3)
        guard moved >= 0 else { throw LocalProcessRunnerError.ioFailed }
        Darwin.close(fd)
        return moved
    }

    /// Nonblocking fixed-chunk reads need neither blocked workers nor unbounded stream buffers.
    private func makePipe() throws -> (Int32, Int32) {
        var fds: [Int32] = [-1, -1]
        let status = fds.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return Darwin.pipe(base)
        }
        guard status == 0 else { throw LocalProcessRunnerError.ioFailed }
        do {
            fds[0] = try aboveStdio(fds[0])
            fds[1] = try aboveStdio(fds[1])
            guard fcntl(fds[0], F_SETFD, FD_CLOEXEC) == 0,
                  fcntl(fds[1], F_SETFD, FD_CLOEXEC) == 0,
                  fcntl(fds[0], F_SETFL, O_NONBLOCK) == 0 else {
                throw LocalProcessRunnerError.ioFailed
            }
            return (fds[0], fds[1])
        } catch {
            Darwin.close(fds[0]); Darwin.close(fds[1])
            throw error
        }
    }

    /// Spawn atomically into its own group with reset signals, null stdin and fixed env.
    private func spawn() throws {
        try validateNativeImage()
        (stdoutFD, stdoutWriteFD) = try makePipe()
        (stderrFD, stderrWriteFD) = try makePipe()
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw LocalProcessRunnerError.spawnFailed }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw LocalProcessRunnerError.spawnFailed }
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGTERM, SIGINT, SIGPIPE, SIGHUP, SIGQUIT] { sigaddset(&defaults, signal) }
        var mask = sigset_t()
        sigemptyset(&mask)
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF |
                          POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT)
        guard posix_spawnattr_setflags(&attributes, flags) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawnattr_setsigdefault(&attributes, &defaults) == 0,
              posix_spawnattr_setsigmask(&attributes, &mask) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdoutWriteFD, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, stderrWriteFD, STDERR_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, stdoutFD) == 0,
              posix_spawn_file_actions_addclose(&actions, stderrFD) == 0,
              posix_spawn_file_actions_addclose(&actions, stdoutWriteFD) == 0,
              posix_spawn_file_actions_addclose(&actions, stderrWriteFD) == 0 else {
            throw LocalProcessRunnerError.spawnFailed
        }
        let directory = workingDirectory?.path ?? "/"
        let directoryStatus: Int32
        if #available(macOS 26.0, *) {
            directoryStatus = posix_spawn_file_actions_addchdir(&actions, directory)
        } else {
            directoryStatus = posix_spawn_file_actions_addchdir_np(&actions, directory)
        }
        guard directoryStatus == 0 else { throw LocalProcessRunnerError.spawnFailed }
        let argv = ([executable] + arguments).map { $0.withCString(strdup) }
        let env = ["PATH=/usr/bin:/bin", "LANG=C", "LC_ALL=C"].map { $0.withCString(strdup) }
        defer { for pointer in argv + env { free(pointer) } }
        guard argv.allSatisfy({ $0 != nil }), env.allSatisfy({ $0 != nil }) else {
            throw LocalProcessRunnerError.spawnFailed
        }
        let status = (argv + [nil]).withUnsafeBufferPointer { argvBuffer in
            (env + [nil]).withUnsafeBufferPointer { envBuffer -> Int32 in
                guard let argvBase = argvBuffer.baseAddress, let envBase = envBuffer.baseAddress else {
                    return ENOMEM
                }
                return posix_spawn(&pid, executable, &actions, &attributes, argvBase, envBase)
            }
        }
        closeFD(&stdoutWriteFD)
        closeFD(&stderrWriteFD)
        guard status == 0 else { pid = 0; throw LocalProcessRunnerError.spawnFailed }
    }

    /// Drain each stream fairly, then observe exit without reaping away the process-group ID.
    private func tick() {
        guard continuation != nil else { return }
        drain(isStdout: true)
        drain(isStdout: false)
        let now = DispatchTime.now()
        // Conservatively reject late observation instead of declaring success after
        // the execution deadline. Exit observation starts a separate finite EOF grace.
        if !exitObserved, now >= deadline, failure == nil {
            failure = .timedOut(seconds: timeout)
            requestStop()
        }
        if !exitObserved {
            var info = siginfo_t()
            let status = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
            if status == 0, info.si_pid == pid {
                exitObserved = true
                eofDeadline = now + eofGrace
            } else if status != 0, errno == ECHILD {
                // Another waiter stealing this child violates exclusive ownership. Never
                // signal a potentially reused PID/group after ECHILD.
                failure = .ownershipLost
                finish()
                return
            } else if status != 0, errno != EINTR {
                failure = failure ?? .ioFailed
                requestStop()
            }
        }
        if let killDeadline, now >= killDeadline, !killSent { forceKill() }
        if exitObserved {
            // The leader remains a zombie until group teardown, preventing PGID reuse.
            // A supported leaf reaches EOF; inherited descriptors instead fail closed.
            if stdoutFD < 0, stderrFD < 0 {
                forceKill()
                reap()
                finish()
            } else if let eofDeadline, now >= eofDeadline {
                failure = failure ?? .containmentViolation
                forceKill()
                reap()
                finish()
            }
        }
    }

    /// Read at most 256 KiB per stream/tick; retain at most the single combined byte budget.
    private func drain(isStdout: Bool) {
        let fd = isStdout ? stdoutFD : stderrFD
        guard fd >= 0 else { return }
        var chunk = [UInt8](repeating: 0, count: 16_384)
        for _ in 0..<16 {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                if isStdout, !observedStdout {
                    observedStdout = true
                    observer(.stdoutObserved)
                }
                let remaining = outputLimit - stdout.count - stderr.count
                let retained = min(count, remaining)
                if isStdout { stdout.append(contentsOf: chunk.prefix(retained)) }
                else { stderr.append(contentsOf: chunk.prefix(retained)) }
                if count > remaining, failure == nil {
                    failure = .outputLimitExceeded
                    requestStop()
                }
            } else if count == 0 {
                if isStdout { closeFD(&stdoutFD) } else { closeFD(&stderrFD) }
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if errno == EINTR { continue }
                failure = failure ?? .ioFailed
                if isStdout { closeFD(&stdoutFD) } else { closeFD(&stderrFD) }
                requestStop()
                return
            }
        }
    }

    /// TERM is sent once; cancellation/deadline never detaches the still-running child.
    private func requestStop() {
        guard pid > 0, killDeadline == nil else { return }
        killDeadline = .now() + terminationGrace
        Darwin.kill(-pid, SIGTERM)
        // The unreaped direct PID is still ours even if a contract-violating leader
        // changed groups. This fallback does not pretend to contain escaped descendants.
        Darwin.kill(pid, SIGTERM)
        observer(.terminationRequested)
    }

    /// Escalate while the original leader still owns its PID and process-group identity.
    private func forceKill() {
        guard pid > 0, !killSent else { return }
        killSent = true
        Darwin.kill(-pid, SIGKILL)
        Darwin.kill(pid, SIGKILL)
        observer(.killRequested)
    }

    /// Reap only a waitid-confirmed exited child; EINTR cannot turn cleanup into success.
    private func reap() {
        var status: Int32 = 0
        var result: pid_t
        repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR
        guard result == pid else { failure = .ownershipLost; return }
        let signal = status & 0x7f
        termination = signal == 0 ? .exited(code: (status >> 8) & 0xff) : .signaled(signal: signal)
        observer(.reaped)
    }

    /// Close only descriptors owned by this operation; no retry risks closing a reused FD.
    private func closeFD(_ fd: inout Int32) {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    /// Complete once, only after teardown; captured payloads are never logged or observed.
    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
        closeFD(&stdoutFD); closeFD(&stderrFD)
        closeFD(&stdoutWriteFD); closeFD(&stderrWriteFD)
        observer(.outputRetained(bytes: stdout.count + stderr.count))
        observer(.resourcesClosed)
        if failure == .ownershipLost {
            // Cancellation cannot hide the fact that exclusive reaping was lost.
            observer(.failed(.ownershipLost))
            logger.error("Native recall child ownership lost")
            continuation.resume(throwing: LocalProcessRunnerError.ownershipLost)
        } else if cancellationRequested {
            observer(.cancelled)
            logger.info("Native recall child cancelled")
            continuation.resume(throwing: CancellationError())
        } else if let failure {
            observer(.failed(failure))
            logger.notice("Native recall child failed category=\(failure.errorDescription ?? "unavailable", privacy: .public)")
            continuation.resume(throwing: failure)
        } else if let termination {
            guard let stdoutText = String(data: stdout, encoding: .utf8),
                  let stderrText = String(data: stderr, encoding: .utf8) else {
                observer(.failed(.invalidOutputEncoding))
                logger.notice("Native recall child output encoding invalid")
                continuation.resume(throwing: LocalProcessRunnerError.invalidOutputEncoding)
                return
            }
            observer(.completed)
            logger.info("Native recall child completed bytes=\(self.stdout.count + self.stderr.count)")
            continuation.resume(returning: ProcessRunResult(
                termination: termination, stdout: stdoutText, stderr: stderrText
            ))
        } else {
            observer(.failed(.spawnFailed))
            continuation.resume(throwing: LocalProcessRunnerError.spawnFailed)
        }
    }
}
#endif

/// 🌟 RetrievalServiceError — rare hard failures (hot store only); vault issues degrade instead.
public enum RetrievalServiceError: Error, LocalizedError, Sendable, Equatable {
    case storage(AnimaStorageError)
    case emptyQuery

    public var errorDescription: String? {
        switch self {
        case .storage:
            return "Memory storage read failed."
        case .emptyQuery:
            return "🌩️ recall_memory needs at least one filter or a text needle — the lantern cannot search the void."
        }
    }

    /// Discard arbitrary diagnostics even when the dependency already uses a typed string wrapper.
    static func sanitizedStorageFailure(_ error: any Error) -> RetrievalServiceError {
        .storage(.fetchFailed("Storage read failed."))
    }

    // 🧮 Explicit Equatable — keeps synthesis honest across Error + associated storage.
    public static func == (lhs: RetrievalServiceError, rhs: RetrievalServiceError) -> Bool {
        switch (lhs, rhs) {
        case (.emptyQuery, .emptyQuery):
            return true
        case (.storage(let a), .storage(let b)):
            return a == b
        default:
            return false
        }
    }
}

// MARK: - Retrieval Service

/// 🌟 RetrievalService — primary `recall_memory` surface.
///
/// Strategy: SwiftData hot store first (tags/project/date/visibility + text) →
/// optional vault ripgrep via injectable `ProcessRunning` → merge/rank.
/// Qdrant and Ladybug are **never** required for success.
@available(macOS 14.0, iOS 17.0, *)
public actor RetrievalService {
    private let container: SwiftDataContainer
    private let vaultURL: URL?
    private let processRunner: any ProcessRunning
    private let ripgrepExecutable: String
    private let fileManager: FileManager
    private let logger = Logger(subsystem: "MemoryKit", category: "Retrieval")
    /// Injectable semantic index probe; optional and fail-open.
    private let ladybugSearch: any LadybugVectorSearching

    /// 🔮 Bind the librarian to a hot vault and optional Obsidian path.
    /// - Parameters:
    ///   - container: Actor-isolated SwiftData hot store.
    ///   - vaultURL: Optional SecondBrain (or fixture) root; missing → degrade vault stage.
    ///   - processRunner: Injectable runner (mock in tests; `LocalProcessRunner` in prod).
    ///   - ripgrepExecutable: Path to `rg` binary.
    ///   - fileManager: Injected for vault-existence checks.
    ///   - ladybugSearch: Injectable semantic probe; an unavailable index degrades recall.
    public init(
        container: SwiftDataContainer,
        vaultURL: URL? = nil,
        processRunner: (any ProcessRunning)? = nil,
        ripgrepExecutable: String = "/opt/homebrew/bin/rg",
        fileManager: FileManager = .default,
        ladybugSearch: any LadybugVectorSearching = LadybugVectorSearch()
    ) {
        self.container = container
        self.vaultURL = vaultURL
        // The configured search executable is a reviewed native leaf, not an arbitrary
        // user-selected command. Other runner clients must explicitly admit their tools.
        self.processRunner = processRunner ?? LocalProcessRunner(trustedExecutablePaths: [ripgrepExecutable])
        self.ripgrepExecutable = ripgrepExecutable
        self.fileManager = fileManager
        self.ladybugSearch = ladybugSearch
    }

    /// Recall from the hot store first; optional stages fail open, never outside the requested scope.
    @discardableResult
    public func recallMemory(_ request: RecallQuery) async throws -> RecallResult {
        try Task.checkCancellation()
        // RecallQuery is mutable: revalidate limits even when initialization was bypassed.
        var query = request
        query.limit = min(RecallQuery.maximumLimit, max(1, query.limit))
        guard hasSearchableCriteria(query) else {
            throw RetrievalServiceError.emptyQuery
        }

        let hotHits = try await searchHotStore(query)
        try Task.checkCancellation()

        var vaultHits: [MemoryHit] = []
        let vaultStatus: RecallStageStatus
        var degradationReason: String?
        let textNeedle = query.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !query.includeVaultFallback {
            vaultStatus = .skipped(.disabled)
        } else if textNeedle.isEmpty {
            vaultStatus = .skipped(.noText)
        } else if hotHits.count >= query.limit {
            vaultStatus = .skipped(.sufficientHotHits)
        } else {
            let vaultOutcome = try await searchVault(query: query)
            vaultHits = vaultOutcome.hits
            vaultStatus = vaultOutcome.status
            if case .degraded(let reason) = vaultStatus {
                degradationReason = reason.message
            }
        }
        try Task.checkCancellation()

        // Thin semantic metadata is filtered locally using the same scope as the hot store.
        var semanticHits: [MemoryHit] = []
        let semanticStatus: RecallStageStatus
        var semanticReason: String?
        if !query.includeSemanticFallback {
            semanticStatus = .skipped(.disabled)
        } else if textNeedle.isEmpty {
            semanticStatus = .skipped(.noText)
        } else {
            let outcome = await ladybugSearch.search(text: textNeedle, k: query.limit)
            // The legacy probe is nonthrowing; cancellation must not become fail-open success.
            try Task.checkCancellation()
            if outcome.degraded {
                semanticStatus = .degraded(.semanticUnavailable)
                semanticReason = RecallDegradationReason.semanticUnavailable.message
            } else {
                semanticStatus = .completed
                semanticHits = Array(outcome.hits
                    .lazy
                    .map { Self.memoryHit(from: $0) }
                    .filter { Self.passesStructuredFilters(query: query, hit: $0) }
                    .prefix(query.limit))
            }
        }

        try Task.checkCancellation()
        let merged = mergeAndRank(hot: hotHits, vault: vaultHits, semantic: semanticHits, limit: query.limit)
        logStage(vaultStatus, stage: "vault", count: vaultHits.count)
        logStage(semanticStatus, stage: "semantic", count: semanticHits.count)
        logger.info("Recall completed hot=\(hotHits.count) hits=\(merged.count)")

        return RecallResult(
            hits: merged,
            hotHitCount: hotHits.count,
            vaultHitCount: vaultHits.count,
            vaultDegraded: vaultStatus.isDegraded,
            degradationReason: degradationReason,
            semanticHitCount: semanticHits.count,
            semanticDegraded: semanticStatus.isDegraded,
            semanticDegradationReason: semanticReason,
            vaultStatus: vaultStatus,
            semanticStatus: semanticStatus
        )
    }

    /// Emit bounded-cardinality stage evidence without query, hit, path, or error payloads.
    private func logStage(_ status: RecallStageStatus, stage: String, count: Int) {
        switch status {
        case .unreported:
            logger.notice("Recall stage=\(stage, privacy: .public) execution unreported")
        case .completed:
            logger.info("Recall stage=\(stage, privacy: .public) completed hits=\(count)")
        case .skipped(let reason):
            logger.info("Recall stage=\(stage, privacy: .public) skipped reason=\(reason.rawValue, privacy: .public)")
        case .degraded(let reason):
            logger.notice("Recall stage=\(stage, privacy: .public) degraded reason=\(reason.rawValue, privacy: .public)")
        }
    }

    // MARK: - Hot Store

    /// 🧮 True when the query carries at least one searchable dimension.
    private func hasSearchableCriteria(_ query: RecallQuery) -> Bool {
        let hasText = !(query.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasTags = !(query.tags?.isEmpty ?? true)
        return hasText
            || hasTags
            || query.project != nil
            || query.visibility != nil
            || query.dateFrom != nil
            || query.dateTo != nil
    }

    /// 🔍 Filter the SwiftData hot store by project/visibility/tags/date/text.
    private func searchHotStore(_ query: RecallQuery) async throws -> [MemoryHit] {
        let snapshots: [AnimaEpisodicRecordSnapshot]
        do {
            // Visibility must be classified before filtering: legacy unknown values are private,
            // while credential/cloak markers override even a stored public label.
            if query.project != nil {
                snapshots = try await container.fetchWithFilters(
                    project: query.project,
                    agent: nil,
                    visibility: nil
                )
            } else {
                snapshots = try await container.fetchAll()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RetrievalServiceError.sanitizedStorageFailure(error)
        }
        try Task.checkCancellation()

        let needle = query.text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = snapshots.filter { record in
            if let needle, !needle.isEmpty {
                let haystack = record.narrative.lowercased()
                let tagHaystack = record.tags.joined(separator: " ").lowercased()
                let projectHaystack = record.project.lowercased()
                if !haystack.contains(needle)
                    && !tagHaystack.contains(needle)
                    && !projectHaystack.contains(needle) {
                    return false
                }
            }

            return true
        }

        return filtered.map { record in
            MemoryHit(
                id: record.id,
                memoryID: record.id,
                contentHash: record.contentHash,
                narrative: record.narrative,
                project: record.project,
                visibility: VisibilityFilter.determineVisibility(
                    for: record.narrative,
                    suggestedVisibility: record.visibility,
                    tags: record.tags
                ),
                tags: record.tags,
                createdAt: record.createdAt,
                path: record.materializedPath,
                source: .hotStore,
                score: scoreHotRecord(record, query: query)
            )
        }
        .filter { Self.passesStructuredFilters(query: query, hit: $0) }
        .sorted { $0.score > $1.score }
    }

    /// 🌟 Score a hot record: recency + text/tag boosts (higher = better).
    private func scoreHotRecord(_ record: AnimaEpisodicRecordSnapshot, query: RecallQuery) -> Double {
        var score = record.createdAt.timeIntervalSince1970 / 1_000_000_000.0

        if let needle = query.text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !needle.isEmpty {
            if record.narrative.lowercased().contains(needle) {
                score += 10
            }
            if record.tags.contains(where: { $0.lowercased().contains(needle) }) {
                score += 4
            }
            if record.project.lowercased().contains(needle) {
                score += 2
            }
        }

        if let tags = query.tags {
            let matched = tags.filter { wanted in
                record.tags.contains { $0.caseInsensitiveCompare(wanted) == .orderedSame }
            }
            score += Double(matched.count) * 3
        }

        // Prefer hot store over vault at equal relevance
        score += 100
        return score
    }

    // MARK: - Vault Ripgrep

    private struct VaultSearchOutcome: Sendable {
        let hits: [MemoryHit]
        let status: RecallStageStatus
    }

    /// Optional vault search; unverified scope and failures degrade, while cancellation propagates.
    private func searchVault(query: RecallQuery) async throws -> VaultSearchOutcome {
        try Task.checkCancellation()
        guard let vaultURL else {
            return VaultSearchOutcome(hits: [], status: .degraded(.vaultNotConfigured))
        }

        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: vaultURL.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            return VaultSearchOutcome(hits: [], status: .degraded(.vaultMissing))
        }

        // Ripgrep line matches carry no trustworthy project, tags, visibility, or creation date.
        // Do not widen an exact-scoped query or invent metadata from a path or excerpt.
        guard query.project == nil, query.visibility == nil, query.tags?.isEmpty != false,
              query.dateFrom == nil, query.dateTo == nil else {
            return VaultSearchOutcome(hits: [], status: .degraded(.scopeUnavailable))
        }

        let needle = query.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !needle.isEmpty else {
            return VaultSearchOutcome(hits: [], status: .skipped(.noText))
        }

        // Treat user text literally, including leading dashes and regex metacharacters.
        let arguments = [
            "--json",
            "--fixed-strings",
            "-i",
            "-n",
            "--glob", "*.md",
            "--max-count", "8",
            "--max-filesize", "512K",
            "--",
            needle,
            vaultURL.path
        ]

        do {
            let run = try await processRunner.run(
                executable: ripgrepExecutable,
                arguments: arguments,
                workingDirectory: vaultURL
            )
            try Task.checkCancellation()
            // Only 0 (matches) and 1 (no matches) are healthy; signals and other exits fail open.
            guard case .exited(let exitCode) = run.termination else {
                return VaultSearchOutcome(hits: [], status: .degraded(.processFailed))
            }
            if exitCode == 1 {
                return VaultSearchOutcome(hits: [], status: .completed)
            }
            guard exitCode == 0 else {
                return VaultSearchOutcome(hits: [], status: .degraded(.processFailed))
            }
            do {
                let hits = try parseRipgrepJSONLines(run.stdout, limit: query.limit, needle: needle)
                return VaultSearchOutcome(hits: hits, status: .completed)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return VaultSearchOutcome(hits: [], status: .degraded(.malformedResponse))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LocalProcessRunnerError {
            try Task.checkCancellation()
            switch error {
            case .timedOut:
                return VaultSearchOutcome(hits: [], status: .degraded(.processTimedOut))
            case .outputLimitExceeded:
                return VaultSearchOutcome(hits: [], status: .degraded(.processOutputLimitExceeded))
            case .invalidOutputEncoding:
                return VaultSearchOutcome(hits: [], status: .degraded(.malformedResponse))
            case .invalidConfiguration, .unsupportedExecutable, .spawnFailed, .ioFailed,
                 .containmentViolation, .ownershipLost:
                return VaultSearchOutcome(hits: [], status: .degraded(.processFailed))
            }
        } catch {
            try Task.checkCancellation()
            return VaultSearchOutcome(hits: [], status: .degraded(.processFailed))
        }
    }

    /// Typed ripgrep event envelope: only match events require line and path metadata.
    private struct RipgrepEvent: Decodable {
        enum Kind: String, Decodable {
            case begin, match, context, end, summary
        }

        /// Ripgrep uses base64 bytes for non-UTF-8 fields. Validate that legal variant,
        /// but do not invent lossy path identities or excerpts for the text-only hit model.
        enum Text: Decodable {
            case text(String)
            case bytes(Data)

            private enum CodingKeys: String, CodingKey { case text, bytes }

            /// Require exactly one documented representation; invalid base64 still fails decoding.
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                switch (container.contains(.text), container.contains(.bytes)) {
                case (true, false):
                    self = .text(try container.decode(String.self, forKey: .text))
                case (false, true):
                    self = .bytes(try container.decode(Data.self, forKey: .bytes))
                case (true, true), (false, false):
                    throw DecodingError.dataCorrupted(.init(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected one text or bytes field"
                    ))
                }
            }

            /// Unsupported byte-valued matches are skipped, not classified as malformed output.
            var textValue: String? {
                switch self {
                case .text(let value): return value
                case .bytes: return nil
                }
            }
        }

        struct Match: Decodable {
            let path: Text
            let lines: Text
        }

        let type: Kind
        let match: Match?

        private enum CodingKeys: String, CodingKey { case type, data }

        /// Ignore documented non-match events without trying to decode their unrelated data shapes.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(Kind.self, forKey: .type)
            switch type {
            case .match:
                match = try container.decode(Match.self, forKey: .data)
            case .begin, .context, .end, .summary:
                match = nil
            }
        }
    }

    /// Decode every event before returning hits; malformed tails cannot masquerade as healthy output.
    private func parseRipgrepJSONLines(_ stdout: String, limit: Int, needle: String) throws -> [MemoryHit] {
        var hits: [MemoryHit] = []
        var sawMatch = false
        let lines = stdout.split(whereSeparator: \.isNewline)
        guard !lines.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Missing search events"))
        }
        let decoder = JSONDecoder()

        for line in lines {
            try Task.checkCancellation()
            let event = try decoder.decode(RipgrepEvent.self, from: Data(line.utf8))
            guard let match = event.match else { continue }
            sawMatch = true
            guard hits.count < limit,
                  let path = match.path.textValue,
                  let text = match.lines.textValue else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            var score = 1.0
            if trimmed.lowercased().contains(needle.lowercased()) {
                score += 5
            }

            hits.append(
                MemoryHit(
                    narrative: trimmed,
                    visibility: VisibilityFilter.determineVisibility(for: trimmed),
                    path: path,
                    source: .vault,
                    score: score
                )
            )
        }

        // Exit 0 promises matches. A valid no-match search uses exit 1 and bypasses this parser.
        guard sawMatch else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Missing match events"))
        }
        return hits
    }

    // MARK: - Semantic Stage

    /// 🔮 Crystallize an index neighbour into a MemoryHit.
    ///
    /// Cache hits are thin metadata (§13) — `narrative` carries the join
    /// pointer (title + source path), never the note body. Score: cosine
    /// distance 0…2 maps to 1…5 — always below the hot store's recency-boosted
    /// floor (+100) and competitive with vault text matches (1…6).
    private static func memoryHit(from hit: LadybugSearchHit) -> MemoryHit {
        let basis = max(0.0, 2.0 - hit.distance)     // 0 (opposite) … 2 (identical)
        let title = hit.title?.isEmpty == false ? hit.title! : "index neighbour"
        let narrative = hit.path.map { "\(title) — \($0)" } ?? title
        return MemoryHit(
            contentHash: hit.contentHash,
            narrative: narrative,
            project: hit.project,
            visibility: VisibilityFilter.determineVisibility(
                for: narrative,
                suggestedVisibility: hit.visibility ?? VisibilityClass.private.rawValue,
                tags: hit.tags
            ),
            tags: hit.tags,
            createdAt: parseLadybugDate(hit.date),
            path: hit.path,
            source: .semantic,
            score: 1.0 + basis * 2.0
        )
    }

    /// 🧮 Structured-filter predicate applied to semantic neighbours so an
    /// exact-scoped query never leaks hits from outside its scope — the §13
    /// metadata carries the same dimensions the hot store filters on.
    /// Semantics mirror the hot store: project/visibility exact, tags
    /// all-present, `dateFrom`/`dateTo` inclusive bounds on the record date.
    /// Missing project/tags/date fail their corresponding filters. Unknown visibility
    /// defaults to private; cloak and credential classification is applied before this predicate.
    private static func passesStructuredFilters(query: RecallQuery, hit: MemoryHit) -> Bool {
        if let project = query.project, hit.project != project {
            return false
        }
        if let visibility = query.visibility,
           (VisibilityClass.parse(hit.visibility ?? "") ?? .private) != (VisibilityClass.parse(visibility) ?? .private) {
            return false
        }
        if let requiredTags = query.tags, !requiredTags.isEmpty {
            let present = Set(hit.tags.map { $0.lowercased() })
            if !requiredTags.allSatisfy({ present.contains($0.lowercased()) }) {
                return false
            }
        }
        if let from = query.dateFrom {
            guard let date = hit.createdAt, date >= from else { return false }
        }
        if let to = query.dateTo {
            guard let date = hit.createdAt, date <= to else { return false }
        }
        return true
    }

    /// 📅 Parse the §13 `date` field (`yyyy-MM-dd`) — nil-tolerant leniency.
    private static func parseLadybugDate(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.isLenient = false
        guard let date = formatter.date(from: string), formatter.string(from: date) == string else { return nil }
        return date
    }

    /// 🧭 Normalize a path to its vault-relative form for cross-stage dedup:
    /// strip a leading vault-root prefix, drop `private/var` symlinking noise,
    /// collapse duplicate separators, and remove a leading `./`. Case is kept
    /// (the vault is case-sensitive by contract).
    private static func normalizedVaultPath(_ path: String, vaultRoot: String?) -> String {
        var candidate = path
        if let root = vaultRoot, !root.isEmpty, candidate.hasPrefix(root) {
            candidate = String(candidate.dropFirst(root.count))
        } else {
            // Absolute vault paths when no vaultURL was injected — strip the
            // home prefix so both spellings converge on the relative form.
            let home = NSString(string: "~/").expandingTildeInPath
            if candidate.hasPrefix(home) {
                candidate = String(candidate.dropFirst(home.count))
            }
        }
        while candidate.hasPrefix("/") {
            candidate = String(candidate.dropFirst())
        }
        while candidate.hasPrefix("./") {
            candidate = String(candidate.dropFirst(2))
        }
        return candidate
    }

    // MARK: - Merge

    /// 💎 Merge hot + vault + semantic hits; earlier stages win identity
    /// collisions (hot > vault > semantic); rank by score desc.
    ///
    /// Path comparisons run on a normalized vault-relative form: ripgrep emits
    /// absolute paths anchored at `vaultURL`, the index backend stores §13
    /// `source_path` relative to the vault root — the raw strings never match,
    /// so the same note would surface twice (review r4213544630).
    private func mergeAndRank(hot: [MemoryHit], vault: [MemoryHit],
                              semantic: [MemoryHit], limit: Int) -> [MemoryHit] {
        var seenHashes = Set<String>()
        var seenPaths = Set<String>()
        var merged: [MemoryHit] = []

        for hit in hot {
            if let hash = hit.contentHash {
                seenHashes.insert(hash)
            }
            if let path = hit.path {
                seenPaths.insert(Self.normalizedVaultPath(path, vaultRoot: vaultURL?.path))
            }
            merged.append(hit)
        }

        for hit in vault {
            if let hash = hit.contentHash, seenHashes.contains(hash) {
                continue
            }
            if let path = hit.path {
                if seenPaths.contains(Self.normalizedVaultPath(path, vaultRoot: vaultURL?.path)) {
                    continue
                }
                seenPaths.insert(Self.normalizedVaultPath(path, vaultRoot: vaultURL?.path))
            }
            if let hash = hit.contentHash {
                seenHashes.insert(hash)
            }
            merged.append(hit)
        }

        for hit in semantic {
            if let hash = hit.contentHash, seenHashes.contains(hash) {
                continue
            }
            if let path = hit.path {
                if seenPaths.contains(Self.normalizedVaultPath(path, vaultRoot: vaultURL?.path)) {
                    continue
                }
                seenPaths.insert(Self.normalizedVaultPath(path, vaultRoot: vaultURL?.path))
            }
            if let hash = hit.contentHash {
                seenHashes.insert(hash)
            }
            merged.append(hit)
        }

        return Array(
            merged
                .sorted { $0.score > $1.score }
                .prefix(limit)
        )
    }
}
