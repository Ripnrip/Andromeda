#if MEMORYKIT_PROCESS_HELPER
import Darwin
import Foundation

/// Standalone native fixture compiled only by the authorized test coordinator.
/// The normal package target does not contain a second executable or spawn a compiler.
@main
private enum MemoryNativeChildFixture {
    /// Emit readiness only after installing the requested signal behavior.
    static func main() {
        switch CommandLine.arguments.dropFirst().first {
        case "ignore-term":
            signal(SIGTERM, SIG_IGN)
            let bytes = Array("ready\n".utf8)
            _ = bytes.withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            while true { pause() }
        case "signal":
            raise(SIGHUP)
            exit(99)
        case "invalid-utf8":
            let bytes: [UInt8] = [0xff, 0x0a]
            _ = bytes.withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
        case "both-streams":
            let bytes = [UInt8](repeating: 120, count: 16_384)
            for _ in 0..<8 {
                _ = bytes.withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
                _ = bytes.withUnsafeBytes { Darwin.write(STDERR_FILENO, $0.baseAddress, $0.count) }
            }
        case "held-output":
            // Deliberately violate the admitted leaf contract: a native descendant
            // inherits this process group and output descriptors after the leader exits.
            // This is a fixture, not a second production runner or a daemon service.
            let path = CommandLine.arguments[0]
            let args = [strdup(path), strdup("ignore-term"), nil]
            let env = [strdup("PATH=/usr/bin:/bin"), nil]
            defer { for pointer in args + env { free(pointer) } }
            var child: pid_t = 0
            let status = args.withUnsafeBufferPointer { argv in
                env.withUnsafeBufferPointer { environment -> Int32 in
                    guard let argvBase = argv.baseAddress, let envBase = environment.baseAddress else { return ENOMEM }
                    return posix_spawn(&child, path, nil, nil, argvBase, envBase)
                }
            }
            exit(status == 0 ? 0 : 70)
        default:
            exit(64)
        }
    }
}
#else
import Foundation
import Testing
@testable import MemoryKit

#if os(macOS)
import Darwin

/// Only native OS leaf tools and an explicitly injected scratch Swift helper are launched.
/// No shell, vault, provider, installed store, dependency resolver or compiler is run by tests.
@Suite("Memory native process ownership")
struct MemoryV1ProcessOwnershipTests {
    private static let marker = "synthetic-diagnostic-marker-must-not-escape"

    /// Use one admitted native path; other paths remain rejected even with valid budgets.
    private func runner(_ executable: String, timeout: Double = 2, output: Int = 1_048_576,
                        recorder: ProcessEventRecorder = ProcessEventRecorder()) -> LocalProcessRunner {
        LocalProcessRunner(timeoutSeconds: timeout, maximumOutputBytes: output,
                           trustedExecutablePaths: [executable], eventObserver: { event in recorder.record(event) })
    }

    /// The coordinator compiles this file with MEMORYKIT_PROCESS_HELPER into scratch space.
    /// Absence is a failed prerequisite, not a silently skipped or fabricated containment pass.
    private func helperPath() throws -> String {
        let path = try #require(ProcessInfo.processInfo.environment["MEMORYKIT_PROCESS_HELPER_EXECUTABLE"])
        #expect(path.hasPrefix("/"))
        return path
    }

    /// Reaping must precede descriptor cleanup and the caller-visible terminal event.
    private func assertOwnedCompletion(_ recorder: ProcessEventRecorder, terminal: LocalProcessEvent) throws {
        let events = recorder.snapshot()
        let reaped = try #require(events.firstIndex(of: .reaped))
        let closed = try #require(events.firstIndex(of: .resourcesClosed))
        let finished = try #require(events.firstIndex(of: terminal))
        #expect(reaped < closed && closed < finished)
        #expect(events.filter { $0 == .reaped }.count == 1)
        #expect(events.filter { $0 == .resourcesClosed }.count == 1)
    }

    /// Invalid floating point and extreme resource settings must fail before any child exists.
    @Test("Invalid execution budgets never launch", arguments: [-1.0, 0, .nan, .infinity, 61])
    func invalidTimeBudget(_ timeout: Double) async {
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.invalidConfiguration) {
            try await runner("/usr/bin/printf", timeout: timeout, recorder: recorder)
                .run(executable: "/usr/bin/printf", arguments: ["unused"], workingDirectory: nil)
        }
        #expect(recorder.snapshot().isEmpty)
    }

    /// Mutability cannot bypass validation of output, escalation or EOF bounds.
    @Test("Every mutable resource budget is validated", arguments: [0, -1, Int.max])
    func invalidOutputBudget(_ output: Int) async {
        let invalidOutput = runner("/usr/bin/printf", output: output)
        await #expect(throws: LocalProcessRunnerError.invalidConfiguration) {
            try await invalidOutput.run(executable: "/usr/bin/printf", arguments: [], workingDirectory: nil)
        }
        var edited = runner("/usr/bin/printf", output: 100)
        edited.terminationGraceSeconds = .nan
        let invalidTerminationGrace = edited
        await #expect(throws: LocalProcessRunnerError.invalidConfiguration) {
            try await invalidTerminationGrace.run(executable: "/usr/bin/printf", arguments: [], workingDirectory: nil)
        }
        edited.terminationGraceSeconds = 0.1
        edited.eofGraceSeconds = .infinity
        let invalidEOFGrace = edited
        await #expect(throws: LocalProcessRunnerError.invalidConfiguration) {
            try await invalidEOFGrace.run(executable: "/usr/bin/printf", arguments: [], workingDirectory: nil)
        }
    }

    /// The default runner has no arbitrary-command authority; opaque nonnative images are rejected too.
    @Test("Native leaf admission fails closed")
    func admissionBoundary() async throws {
        await #expect(throws: LocalProcessRunnerError.unsupportedExecutable) {
            try await LocalProcessRunner().run(executable: "/usr/bin/printf", arguments: [], workingDirectory: nil)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("opaque-native-fixture-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([0, 1, 2, 3]).write(to: url)
        await #expect(throws: LocalProcessRunnerError.unsupportedExecutable) {
            try await runner(url.path).run(executable: url.path, arguments: [], workingDirectory: nil)
        }
    }

    /// Successful capture proves nonempty output, native exit reason, one reap, and closure-before-return.
    @Test("Native success owns its complete lifetime")
    func nativeSuccess() async throws {
        let recorder = ProcessEventRecorder()
        let result = try await runner("/usr/bin/printf", recorder: recorder)
            .run(executable: "/usr/bin/printf", arguments: ["native-fixture\n"], workingDirectory: nil)
        #expect(result.termination == .exited(code: 0))
        #expect(result.stdout == "native-fixture\n")
        #expect(result.stderr.isEmpty)
        try assertOwnedCompletion(recorder, terminal: .completed)
    }

    /// A genuine posix_spawn failure after pipe allocation still closes all owned resources.
    @Test("Spawn failure does not claim a started or reaped child")
    func nativeSpawnFailure() async throws {
        let recorder = ProcessEventRecorder()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("absent-cwd-\(UUID())")
        await #expect(throws: LocalProcessRunnerError.spawnFailed) {
            try await runner("/usr/bin/printf", recorder: recorder)
                .run(executable: "/usr/bin/printf", arguments: [Self.marker], workingDirectory: missing)
        }
        let events = recorder.snapshot()
        #expect(!events.contains(.started))
        #expect(!events.contains(.reaped))
        #expect(events.contains(.resourcesClosed))
        #expect(events.last == .failed(.spawnFailed))
        #expect(!String(reflecting: events).contains(Self.marker))
    }

    /// A fixed complete environment and null stdin are observed by two separate native leaf tools.
    /// This does not read or modify any ambient credential value in the parent process.
    @Test("Child environment is fixed and stdin is EOF")
    func fixedEnvironmentAndNullInput() async throws {
        let environment = try await runner("/usr/bin/env")
            .run(executable: "/usr/bin/env", arguments: [], workingDirectory: nil)
        #expect(Set(environment.stdout.split(separator: "\n").map(String.init)) ==
                ["PATH=/usr/bin:/bin", "LANG=C", "LC_ALL=C"])
        let input = try await runner("/bin/cat")
            .run(executable: "/bin/cat", arguments: [], workingDirectory: nil)
        #expect(input.termination == .exited(code: 0))
        #expect(input.stdout.isEmpty && input.stderr.isEmpty)
    }

    /// An endless native output producer is killed and reaped, retaining at most the combined cap.
    /// The assertion uses count-only lifecycle evidence, never captured bytes in diagnostics.
    @Test("Output budget aborts rather than returning truncated success")
    func nativeOutputBound() async throws {
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.outputLimitExceeded) {
            try await runner("/usr/bin/yes", output: 4096, recorder: recorder)
                .run(executable: "/usr/bin/yes", arguments: [Self.marker], workingDirectory: nil)
        }
        #expect(recorder.snapshot().contains(.outputRetained(bytes: 4096)))
        #expect(!String(reflecting: recorder.snapshot()).contains(Self.marker))
        try assertOwnedCompletion(recorder, terminal: .failed(.outputLimitExceeded))
    }

    /// A TERM-resistant Swift fixture requires KILL; timeout cannot return while it is still owned.
    /// The helper is precompiled by the coordinator, not dynamically compiled inside this test.
    @Test("Timeout escalates and confirms native exit")
    func nativeTimeoutEscalation() async throws {
        let executable = try helperPath()
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.timedOut(seconds: 2)) {
            try await runner(executable, recorder: recorder)
                .run(executable: executable, arguments: ["ignore-term"], workingDirectory: nil)
        }
        #expect(recorder.snapshot().contains(.stdoutObserved))
        #expect(recorder.snapshot().contains(.terminationRequested))
        #expect(recorder.snapshot().contains(.killRequested))
        try assertOwnedCompletion(recorder, terminal: .failed(.timedOut(seconds: 2)))
    }

    /// Cancellation is triggered by actual stdout readiness after SIGTERM has been ignored.
    /// No scheduling sleep, detached drain or cancellation of the test's own task is involved.
    @Test("Inflight cancellation waits for teardown")
    func nativeInflightCancellation() async throws {
        let executable = try helperPath()
        let recorder = ProcessEventRecorder()
        let native = runner(executable, timeout: 5, recorder: recorder)
        let task = Task {
            try await native.run(executable: executable, arguments: ["ignore-term"], workingDirectory: nil)
        }
        for await event in recorder.stream {
            if event == .stdoutObserved { break }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(recorder.snapshot().contains(.terminationRequested))
        #expect(recorder.snapshot().contains(.killRequested))
        try assertOwnedCompletion(recorder, terminal: .cancelled)
    }

    /// Prelaunch cancellation must not admit even an otherwise valid binary or allocate child resources.
    @Test("Precancelled execution does not launch")
    func nativePrecancelled() async {
        let recorder = ProcessEventRecorder()
        let native = runner("/usr/bin/printf", recorder: recorder)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await native.run(executable: "/usr/bin/printf", arguments: [], workingDirectory: nil)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(recorder.snapshot().isEmpty)
    }

    /// Two streams larger than a pipe buffer must progress together and remain exactly captured.
    @Test("Native stdout and stderr are drained fairly")
    func nativeDualStreamOutput() async throws {
        let executable = try helperPath()
        let result = try await runner(executable)
            .run(executable: executable, arguments: ["both-streams"], workingDirectory: nil)
        #expect(result.termination == .exited(code: 0))
        #expect(result.stdout.utf8.count == 131_072)
        #expect(result.stderr.utf8.count == 131_072)
    }

    /// Each stream individually fits 200,000 bytes, but their combined 262,144 bytes do not.
    /// This detects accidental independent per-stream caps that double retained memory.
    @Test("Stdout and stderr share one retained byte budget")
    func nativeCombinedOutputBound() async throws {
        let executable = try helperPath()
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.outputLimitExceeded) {
            try await runner(executable, output: 200_000, recorder: recorder)
                .run(executable: executable, arguments: ["both-streams"], workingDirectory: nil)
        }
        #expect(recorder.snapshot().contains(.outputRetained(bytes: 200_000)))
        try assertOwnedCompletion(recorder, terminal: .failed(.outputLimitExceeded))
    }

    /// A real native SIGHUP exit retains signal identity even though its number equals no-match exit 1.
    @Test("Native signals are not ordinary exit codes")
    func nativeSignalReason() async throws {
        let executable = try helperPath()
        let result = try await runner(executable)
            .run(executable: executable, arguments: ["signal"], workingDirectory: nil)
        #expect(result.termination == .signaled(signal: SIGHUP))
        #expect(result.exitCode == 1) // Compatibility accessor alone cannot decide health.
    }

    /// Raw invalid UTF-8 must not become lossy successful protocol text. Legal ripgrep
    /// byte-valued fields are base64 inside UTF-8 JSON and remain covered by frozen tests.
    @Test("Native invalid UTF-8 is not lossy success")
    func nativeInvalidEncoding() async throws {
        let executable = try helperPath()
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.invalidOutputEncoding) {
            try await runner(executable, recorder: recorder)
                .run(executable: executable, arguments: ["invalid-utf8"], workingDirectory: nil)
        }
        try assertOwnedCompletion(recorder, terminal: .failed(.invalidOutputEncoding))
    }

    /// A deliberately non-leaf helper cannot turn descendant-held pipes into a healthy result.
    /// Group KILL occurs while the exited leader still reserves its identity; only the
    /// direct child is reaped by this runner. No claim of descendant reaping is made.
    @Test("Inherited output descriptors fail closed with bounded cleanup")
    func nativeHeldOutputFailsClosed() async throws {
        let executable = try helperPath()
        let recorder = ProcessEventRecorder()
        await #expect(throws: LocalProcessRunnerError.containmentViolation) {
            try await runner(executable, recorder: recorder)
                .run(executable: executable, arguments: ["held-output"], workingDirectory: nil)
        }
        #expect(recorder.snapshot().contains(.killRequested))
        try assertOwnedCompletion(recorder, terminal: .failed(.containmentViolation))
    }

    /// The exact production storage mapper removes synthetic markers from both typed and arbitrary errors.
    @Test("Retrieval storage diagnostics reject arbitrary marker strings")
    func sanitizedStorageDiagnostics() {
        let errors: [any Error] = [
            AnimaStorageError.fetchFailed(Self.marker),
            NSError(domain: Self.marker, code: 1, userInfo: [NSLocalizedDescriptionKey: Self.marker])
        ]
        for error in errors {
            let safe = RetrievalServiceError.sanitizedStorageFailure(error)
            #expect(safe == .storage(.fetchFailed("Storage read failed.")))
            #expect(!safe.localizedDescription.contains(Self.marker))
            #expect(!String(reflecting: safe).contains(Self.marker))
        }
        #expect(!RetrievalServiceError.storage(.fetchFailed(Self.marker)).localizedDescription.contains(Self.marker))
    }

    /// Injected process failures cross real scratch-store orchestration without invoking any semantic probe.
    @Test("Signal and output failures cannot become healthy empty recall", arguments: [true, false])
    func retrievalClassifiesNativeFailures(_ signal: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("native-recall-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = RetrievalService(container: try SwiftDataContainer.createInMemory(), vaultURL: directory,
                                       processRunner: DiagnosticProcessFixture(signal: signal),
                                       ladybugSearch: ForbiddenProcessSemantic())
        let result = try await service.recallMemory(.init(text: "needle", includeSemanticFallback: false))
        #expect(result.hits.isEmpty)
        #expect(result.vaultStatus == .degraded(signal ? .processFailed : .processOutputLimitExceeded))
        #expect(result.degradationReason?.contains(Self.marker) == false)
    }
}

/// Invariant: the lock protects events; AsyncStream's continuation is independently Sendable.
/// Each recorder belongs to one operation and buffers at most 32 finite lifecycle events.
private final class ProcessEventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [LocalProcessEvent] = []
    let stream: AsyncStream<LocalProcessEvent>
    private let continuation: AsyncStream<LocalProcessEvent>.Continuation

    /// Create a bounded lifecycle channel before a child can start.
    init() {
        let pair = AsyncStream.makeStream(of: LocalProcessEvent.self, bufferingPolicy: .bufferingNewest(32))
        stream = pair.stream
        continuation = pair.continuation
    }

    /// Record synchronously so completion assertions cannot race a logging task.
    func record(_ event: LocalProcessEvent) {
        lock.lock()
        events.append(event)
        lock.unlock()
        continuation.yield(event)
        switch event {
        case .completed, .cancelled, .failed: continuation.finish()
        default: break
        }
    }

    /// Return an isolated value snapshot; no mutable storage crosses the lock.
    func snapshot() -> [LocalProcessEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

/// Pure runner seam simulates signal-number collision or finite output failure, without native launch.
private struct DiagnosticProcessFixture: ProcessRunning {
    let signal: Bool

    /// Return deliberately diagnostic-bearing data that the public recall boundary must discard.
    func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
        if !signal { throw LocalProcessRunnerError.outputLimitExceeded }
        return ProcessRunResult(termination: .signaled(signal: 1),
                                stdout: "synthetic-diagnostic-marker-must-not-escape",
                                stderr: "synthetic-diagnostic-marker-must-not-escape")
    }
}

/// A fail-if-called semantic adapter prevents accidental default network construction in this suite.
private struct ForbiddenProcessSemantic: LadybugVectorSearching {
    /// Any invocation invalidates the test's no-provider contract immediately.
    func search(text: String, k: Int) async -> LadybugSearchOutcome {
        Issue.record("Process ownership tests must not invoke semantic recall")
        return LadybugSearchOutcome(hits: [], degraded: true)
    }
}
#endif
#endif
