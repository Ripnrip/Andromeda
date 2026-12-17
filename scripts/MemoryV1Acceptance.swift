import CryptoKit
import Darwin
import Dispatch
import Foundation
import OSLog

// Standalone Swift 6 harness. Wire DTOs mirror the versioned MemoryKit capability contract.
// No storage module, default store, credentials, checkout revision, daemon or restart API exists here.

private enum Mode: String, Codable, Sendable {
    case help, dryRun = "dry-run", inspectCLI = "inspect-cli", exercise
    case verifyExisting = "verify-existing", selfTest = "self-test"
}
private enum Status: String, Codable, CaseIterable, Hashable, Sendable { case notReady, blocked, fail, pass }
private enum Scope: String, Codable, Sendable { case plan, cliInventory, requestedExercise, requestedExistingRead, pureChecks }
private enum Reason: String, Codable, Sendable {
    case plannedOnly, authorizationRequired, invalidArguments, executableRequired
    case tagRequired, existingMemoryIDRequired, baselineRequired, manualRestartRequired, trustedIdentityRequired
    case installedCapabilityUnavailable, installedIdentityUnavailable, legacyCensusOnly
    case invalidExecutable, binaryChanged, invalidBaseline, unsupportedReportVersion
    case processUnavailable, cancelled, checksPassed, checksFailed, invalidCapabilityReceipt
    case identityMismatch, originalIdentityMismatch, restartNotObserved, capabilityVerified
}
private enum Continuity: String, Codable, Sendable { case notObserved, matched, changed }
private enum ProcessState: String, Codable, Sendable {
    case exited, signaled, timedOut, cancelled, spawnFailed, teardownUnconfirmed, outputBound, malformedOutput
}
private enum Command: String, Codable, Sendable { case version, chainStatus, capability }
private struct ProcessObservation: Codable, Sendable {
    let command: Command
    let state: ProcessState
    let exitCode: Int32?
}
private enum HarnessError: Error { case invalidArguments, invalidExecutable, binaryChanged, invalidBaseline, unsupportedReportVersion, checksFailed }

private struct Build: Codable, Equatable, Sendable {
    let binarySHA256: String
    let revision: String
    /// Representation checks never substitute for independent build provenance or authenticated IPC.
    var valid: Bool { hex(binarySHA256, lengths: [64]) && hex(revision, lengths: [40, 64]) }
}
private struct Pin: Codable, Equatable, Sendable { let build: Build; let storeID: UUID }
private struct Identity: Codable, Equatable, Sendable { let pin: Pin; let launchID: UUID }
private struct Receipt: Codable, Equatable, Sendable {
    let version: Int
    let originalMemoryID: UUID
    let idempotencyKey: UUID
    let originalPin: Pin
    let originalLaunchID: UUID
}
private struct CapabilityObservation: Codable, Equatable, Sendable {
    let identity: Identity
    let original: Receipt
    let replayVerified: Bool
}
private enum Operation: String, Codable, Sendable { case exercise, verifyExisting }
private struct CapabilityRequest: Codable, Sendable {
    let version: Int
    let operation: Operation
    let expected: Pin
    let idempotencyKey: UUID
    let original: Receipt?
    let previousLaunchID: UUID?
    let allowReplay: Bool
}
private enum CapabilityFailure: String, Codable, Sendable {
    case notReady, unauthorized, invalidRequest, identityMismatch, receiptMismatch
    case existingMemoryMissing, restartNotObserved, busy, stopped, cancelled
    case storageUnavailable, ambiguousWrite, unsupportedVersion
}
private struct CapabilityResponse: Codable, Sendable {
    let version: Int
    let status: Status
    let failure: CapabilityFailure?
    let observation: CapabilityObservation?
}

/// Sanitized continuity evidence includes opaque IDs, never payloads, paths, tokens or raw diagnostics.
/// Version 1 inventory reports are deliberately not accepted as installed-memory baselines.
private struct Evidence: Codable, Sendable {
    let reportVersion: Int
    let mode: Mode
    let scope: Scope
    let status: Status
    let reasons: [Reason]
    let binarySHA256: String?
    let binaryContinuity: Continuity
    let installedRevision: Status
    let installedStoreIdentity: Status
    let manualRestartAttested: Bool
    let observations: [ProcessObservation]
    let installed: CapabilityObservation?
}

private enum Flag: String, Hashable, Sendable {
    case authorize = "--authorize", executable = "--executable", tag = "--tag", memoryID = "--memory-id"
    case baseline = "--baseline", manualRestart = "--manual-restart-confirmed", replay = "--allow-replay"
    case trustedBinary = "--trusted-binary-sha256", trustedRevision = "--trusted-revision", trustedStore = "--trusted-store-id"
}
private struct Options: Sendable {
    var mode: Mode = .dryRun
    var authorized = false
    var executable: URL?
    var tag: UUID?
    var memoryID: UUID?
    var baseline: URL?
    var manualRestart = false
    var allowReplay = false
    var binary: String?
    var revision: String?
    var store: UUID?

    /// Only explicit complete independently trusted app identity permits a capability invocation.
    var pin: Pin? {
        guard let binary, let revision, let store else { return nil }
        let build = Build(binarySHA256: binary, revision: revision)
        return build.valid ? Pin(build: build, storeID: store) : nil
    }

    /// Rejects unknown/duplicate flags, oversized input and malformed IDs without reflecting them.
    static func parse(_ arguments: [String]) throws -> Self {
        guard arguments.count <= 24, arguments.allSatisfy({ $0.utf8.count <= 4096 }) else {
            throw HarnessError.invalidArguments
        }
        guard let first = arguments.first else { return Self() }
        guard let mode = first == "--help" ? Mode.help : Mode(rawValue: first) else { throw HarnessError.invalidArguments }
        var result = Self(mode: mode)
        var seen = Set<Flag>()
        var index = 1
        while index < arguments.count {
            guard let flag = Flag(rawValue: arguments[index]), seen.insert(flag).inserted else {
                throw HarnessError.invalidArguments
            }
            index += 1
            switch flag {
            case .authorize: result.authorized = true
            case .manualRestart: result.manualRestart = true
            case .replay: result.allowReplay = true
            default:
                guard index < arguments.count else { throw HarnessError.invalidArguments }
                let value = arguments[index]
                index += 1
                switch flag {
                case .executable, .baseline:
                    guard value.hasPrefix("/"), !value.contains("\u{0}") else { throw HarnessError.invalidArguments }
                    if flag == .executable { result.executable = URL(fileURLWithPath: value) }
                    else { result.baseline = URL(fileURLWithPath: value) }
                case .tag, .memoryID, .trustedStore:
                    guard let id = UUID(uuidString: value) else { throw HarnessError.invalidArguments }
                    switch flag {
                    case .tag: result.tag = id
                    case .memoryID: result.memoryID = id
                    case .trustedStore: result.store = id
                    default: throw HarnessError.invalidArguments
                    }
                case .trustedBinary:
                    guard hex(value, lengths: [64]) else { throw HarnessError.invalidArguments }
                    result.binary = value
                case .trustedRevision:
                    guard hex(value, lengths: [40, 64]) else { throw HarnessError.invalidArguments }
                    result.revision = value
                case .authorize, .manualRestart, .replay: throw HarnessError.invalidArguments
                }
            }
        }
        switch mode {
        case .help, .dryRun, .selfTest:
            guard seen.isEmpty else { throw HarnessError.invalidArguments }
        case .inspectCLI:
            guard seen.isSubset(of: [.authorize, .executable]) else { throw HarnessError.invalidArguments }
        case .exercise:
            guard seen.isSubset(of: [.authorize, .executable, .tag, .replay, .trustedBinary, .trustedRevision, .trustedStore]) else {
                throw HarnessError.invalidArguments
            }
        case .verifyExisting:
            guard !seen.contains(.replay) else { throw HarnessError.invalidArguments }
        }
        return result
    }

    /// Authorization and trust gates run before any file read or child creation.
    func refusal() -> Reason? {
        switch mode {
        case .help, .dryRun, .selfTest: return nil
        case .inspectCLI, .exercise, .verifyExisting:
            guard authorized else { return .authorizationRequired }
            guard executable != nil else { return .executableRequired }
        }
        if mode == .exercise || mode == .verifyExisting {
            guard tag != nil else { return .tagRequired }
            guard pin != nil else { return .trustedIdentityRequired }
        }
        if mode == .verifyExisting {
            guard memoryID != nil else { return .existingMemoryIDRequired }
            guard baseline != nil else { return .baselineRequired }
            guard manualRestart else { return .manualRestartRequired }
        }
        return nil
    }
}

/// Validates a bounded lower-case hexadecimal identity without accepting arbitrary diagnostics.
private func hex(_ value: String, lengths: Set<Int>) -> Bool {
    lengths.contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

private enum Reports {
    /// A pass requires a checked capability observation; pure checks use a separate scope.
    static func make(mode: Mode, status: Status, reasons: [Reason], binary: String? = nil,
                     continuity: Continuity = .notObserved, restarted: Bool = false,
                     observations: [ProcessObservation] = [], installed: CapabilityObservation? = nil) -> Evidence {
        let scope: Scope
        switch mode {
        case .help, .dryRun: scope = .plan
        case .selfTest: scope = .pureChecks
        case .inspectCLI: scope = .cliInventory
        case .exercise: scope = .requestedExercise
        case .verifyExisting: scope = .requestedExistingRead
        }
        return Evidence(reportVersion: 2, mode: mode, scope: scope, status: status, reasons: reasons,
                        binarySHA256: binary, binaryContinuity: continuity,
                        installedRevision: installed == nil ? .notReady : .pass,
                        installedStoreIdentity: installed == nil ? .notReady : .pass,
                        manualRestartAttested: restarted, observations: observations, installed: installed)
    }

    /// A baseline must be a genuine prior exercise with immutable original identity, not inventory/pure checks.
    static func original(_ evidence: Evidence, options: Options, cliDigest: String) throws -> CapabilityObservation {
        guard evidence.reportVersion == 2 else { throw HarnessError.unsupportedReportVersion }
        guard evidence.mode == .exercise, evidence.scope == .requestedExercise, evidence.status == .pass,
              evidence.installedRevision == .pass, evidence.installedStoreIdentity == .pass,
              evidence.binarySHA256 == cliDigest, let original = evidence.installed,
              original.original.version == 1, original.identity.pin == original.original.originalPin,
              original.identity.launchID == original.original.originalLaunchID,
              original.identity.pin == options.pin, original.identity.pin.build.valid,
              original.original.idempotencyKey == options.tag,
              original.original.originalMemoryID == options.memoryID else { throw HarnessError.invalidBaseline }
        return original
    }

    /// Verifies the closed response and operation-specific invariants independently of CLI exit status.
    static func checked(_ response: CapabilityResponse, request: CapabilityRequest) -> CapabilityObservation? {
        guard response.version == 1, response.status == .pass, response.failure == nil,
              let observed = response.observation, observed.identity.pin == request.expected,
              observed.identity.pin.build.valid, observed.original.version == 1,
              observed.original.originalPin == request.expected,
              observed.original.idempotencyKey == request.idempotencyKey,
              observed.replayVerified == request.allowReplay else { return nil }
        switch request.operation {
        case .exercise:
            guard observed.identity.launchID == observed.original.originalLaunchID else { return nil }
            return observed
        case .verifyExisting:
            guard observed.original == request.original, let previous = request.previousLaunchID,
                  previous == observed.original.originalLaunchID,
                  observed.identity.launchID != previous else { return nil }
            return observed
        }
    }
}

private enum LocalInput {
    /// Reads only an explicit bounded regular report; no report can itself mint trusted identity.
    static func baseline(at url: URL) throws -> Evidence {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw HarnessError.invalidBaseline }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() } // Cleanup does not suppress a read/decode failure.
        let bytes = try handle.read(upToCount: 65_537) ?? Data()
        guard !bytes.isEmpty, bytes.count <= 65_536 else { throw HarnessError.invalidBaseline }
        do { return try JSONDecoder().decode(Evidence.self, from: bytes) }
        catch { throw HarnessError.invalidBaseline }
    }

    /// Measures only caller-selected native CLI bytes. This digest is not the running app's identity.
    static func fingerprint(at url: URL) throws -> String {
        try Task.checkCancellation()
        guard url.lastPathComponent == "andromeda",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              FileManager.default.isExecutableFile(atPath: url.path) else { throw HarnessError.invalidExecutable }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 4, size <= 256 * 1024 * 1024 else { throw HarnessError.invalidExecutable }
        try handle.seek(toOffset: 0)
        let header = try handle.read(upToCount: 4) ?? Data()
        let headers: [Data] = [Data([0xcf, 0xfa, 0xed, 0xfe]), Data([0xfe, 0xed, 0xfa, 0xcf]),
                               Data([0xca, 0xfe, 0xba, 0xbe]), Data([0xbe, 0xba, 0xfe, 0xca]),
                               Data([0xca, 0xfe, 0xba, 0xbf]), Data([0xbf, 0xba, 0xfe, 0xca])]
        guard headers.contains(header) else { throw HarnessError.invalidExecutable }
        try handle.seek(toOffset: 0)
        var hash = SHA256()
        var count: UInt64 = 0
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            try Task.checkCancellation()
            count += UInt64(chunk.count)
            guard count <= size else { throw HarnessError.binaryChanged }
            hash.update(data: chunk)
        }
        guard count == size else { throw HarnessError.binaryChanged }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Scoped signal observation has no unowned task or background watcher.
@MainActor private final class Interrupts {
    private(set) var requested = false
    private var sources: [any DispatchSourceSignal] = []
    private let previousInterrupt = Darwin.signal(SIGINT, SIG_IGN)
    private let previousTermination = Darwin.signal(SIGTERM, SIG_IGN)

    /// Installed only after explicit authorization and trusted identity validation.
    init() {
        for number in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.requested = true } }
            sources.append(source)
            source.resume()
        }
    }

    /// Restores inherited signal dispositions and releases both event sources on every path.
    func finish() {
        for source in sources { source.setEventHandler {}; source.cancel() }
        sources.removeAll()
        Darwin.signal(SIGINT, previousInterrupt)
        Darwin.signal(SIGTERM, previousTermination)
    }
}

/// Only explicitly trusted native children are supported, not hostile wrappers or process trees.
@MainActor private enum NativeCLI {
    struct Result: Sendable { let observation: ProcessObservation; let bytes: Data }

    /// One owner drains stdout nonblockingly in bounded chunks while observing exit/deadline.
    /// Stderr/stdin are null, environment is fixed, retained output is at most 16 KiB.
    static func run(executable: URL, command: Command, arguments: [String], capture: Bool,
                    interrupts: Interrupts) async -> Result {
        /// Constructs value evidence only; captured child text is never forwarded as diagnostics.
        func result(_ state: ProcessState, _ code: Int32? = nil, _ bytes: Data = Data()) -> Result {
            Result(observation: ProcessObservation(command: command, state: state, exitCode: code), bytes: bytes)
        }
        guard !Task.isCancelled, !interrupts.requested else { return result(.cancelled) }
        let process = Process()
        let output = Pipe()
        defer { try? output.fileHandleForReading.close(); try? output.fileHandleForWriting.close() }
        let fd = output.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return result(.spawnFailed) }
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if capture { process.standardOutput = output } else { process.standardOutput = FileHandle.nullDevice }
        do { try process.run(); try output.fileHandleForWriting.close() }
        catch {
            if process.isRunning {
                let cleanup = Task { @MainActor in await stop(process) }
                guard await cleanup.value else { return result(.teardownUnconfirmed) }
            }
            return result(.spawnFailed)
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        var eof = !capture
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var interruption: ProcessState?
        var exitDeadline: ContinuousClock.Instant?
        while true {
            if capture && !eof {
                // At most four reads per tick; no per-byte async overhead or unbounded drain work.
                for _ in 0..<4 {
                    let amount = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                    if amount > 0 {
                        guard bytes.count + amount <= 16_384 else { interruption = .outputBound; break }
                        bytes.append(contentsOf: buffer.prefix(amount))
                    } else if amount == 0 { eof = true; break }
                    else if errno == EAGAIN || errno == EWOULDBLOCK { break }
                    else if errno == EINTR { continue }
                    else { interruption = .malformedOutput; break }
                }
            }
            if interruption != nil { break }
            if Task.isCancelled || interrupts.requested { interruption = .cancelled; break }
            if !process.isRunning {
                if eof { break }
                if exitDeadline == nil { exitDeadline = clock.now.advanced(by: .milliseconds(250)) }
                if let exitDeadline, clock.now >= exitDeadline { interruption = .teardownUnconfirmed; break }
            }
            if clock.now >= deadline { interruption = .timedOut; break }
            do { try await Task.sleep(for: .milliseconds(25)) }
            catch { interruption = .cancelled; break }
        }
        if let interruption {
            // An explicitly owned uncancelled cleanup task is joined before returning.
            let cleanup = Task { @MainActor in await stop(process) }
            let stopped = await cleanup.value
            return result(stopped ? interruption : .teardownUnconfirmed)
        }
        return result(process.terminationReason == .exit ? .exited : .signaled, process.terminationStatus, bytes)
    }

    /// Signals only the owned child, with bounded TERM/KILL and Foundation exit observation.
    private static func stop(_ process: Process) async -> Bool {
        guard process.isRunning else { return true }
        process.terminate()
        if await exited(process, within: .milliseconds(250)) { return true }
        if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        return await exited(process, within: .milliseconds(500))
    }

    /// Never blocks a cooperative thread or waits indefinitely for a child or descendant-held pipe.
    private static func exited(_ process: Process, within duration: Duration) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: duration)
        while process.isRunning, clock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return false }
        }
        return !process.isRunning
    }
}

private enum Acceptance {
    /// No untrusted request can select a store, mint a session or obtain an installed pass.
    @MainActor static func run(_ options: Options) async -> Evidence {
        if let refusal = options.refusal() { return Reports.make(mode: options.mode, status: .blocked, reasons: [refusal]) }
        switch options.mode {
        case .help, .dryRun: return Reports.make(mode: options.mode, status: .notReady, reasons: [.plannedOnly])
        case .selfTest:
            do { try PureChecks.run(); return Reports.make(mode: .selfTest, status: .pass, reasons: [.checksPassed]) }
            catch { return Reports.make(mode: .selfTest, status: .fail, reasons: [.checksFailed]) }
        case .inspectCLI, .exercise, .verifyExisting: break
        }
        guard let executable = options.executable else { return Reports.make(mode: options.mode, status: .blocked, reasons: [.executableRequired]) }
        do {
            let resolved = executable.resolvingSymlinksInPath()
            let before = try LocalInput.fingerprint(at: resolved)
            var request: CapabilityRequest?
            if options.mode == .exercise, let pin = options.pin, let key = options.tag {
                request = CapabilityRequest(version: 1, operation: .exercise, expected: pin,
                                            idempotencyKey: key, original: nil, previousLaunchID: nil,
                                            allowReplay: options.allowReplay)
            } else if options.mode == .verifyExisting, let path = options.baseline {
                let prior = try Reports.original(LocalInput.baseline(at: path), options: options, cliDigest: before)
                request = CapabilityRequest(version: 1, operation: .verifyExisting, expected: prior.identity.pin,
                                            idempotencyKey: prior.original.idempotencyKey, original: prior.original,
                                            previousLaunchID: prior.identity.launchID, allowReplay: false)
            }
            let interrupts = Interrupts()
            defer { interrupts.finish() }
            if let request {
                let encoded = try JSONEncoder().encode(request).base64EncodedString()
                let result = await NativeCLI.run(executable: resolved, command: .capability,
                                                arguments: ["memory-v1", "--authorize", "--request", encoded],
                                                capture: true, interrupts: interrupts)
                let after = try LocalInput.fingerprint(at: resolved)
                guard before == after else { throw HarnessError.binaryChanged }
                let observations = [result.observation]
                guard result.observation.state == .exited else {
                    return Reports.make(mode: options.mode,
                                        status: result.observation.state == .cancelled ? .blocked : .fail,
                                        reasons: [result.observation.state == .cancelled ? .cancelled : .processUnavailable],
                                        binary: before, observations: observations)
                }
                let response: CapabilityResponse
                do { response = try JSONDecoder().decode(CapabilityResponse.self, from: result.bytes) }
                catch { return Reports.make(mode: options.mode, status: .notReady, reasons: [.installedCapabilityUnavailable], binary: before, observations: observations) }
                if response.version == 1, response.status == .notReady, response.failure == .notReady,
                   response.observation == nil, result.observation.exitCode == 2 {
                    return Reports.make(mode: options.mode, status: .notReady,
                                        reasons: [.installedCapabilityUnavailable, .installedIdentityUnavailable],
                                        binary: before, observations: observations)
                }
                if response.version == 1, response.status == .blocked, response.observation == nil,
                   result.observation.exitCode == 3,
                   response.failure == .cancelled || response.failure == .unauthorized || response.failure == .stopped {
                    return Reports.make(mode: options.mode, status: .blocked,
                                        reasons: [response.failure == .cancelled ? .cancelled : .authorizationRequired],
                                        binary: before, observations: observations)
                }
                if response.version == 1, response.status == .fail, response.observation == nil,
                   result.observation.exitCode == 1, let failure = response.failure {
                    let reason: Reason
                    switch failure {
                    case .identityMismatch: reason = .identityMismatch
                    case .receiptMismatch, .existingMemoryMissing: reason = .originalIdentityMismatch
                    case .restartNotObserved: reason = .restartNotObserved
                    case .notReady, .unauthorized, .invalidRequest, .busy, .stopped, .cancelled,
                         .storageUnavailable, .ambiguousWrite, .unsupportedVersion: reason = .invalidCapabilityReceipt
                    }
                    return Reports.make(mode: options.mode, status: .fail, reasons: [reason],
                                        binary: before, observations: observations)
                }
                guard result.observation.exitCode == 0, let checked = Reports.checked(response, request: request) else {
                    return Reports.make(mode: options.mode, status: .fail, reasons: [.invalidCapabilityReceipt], binary: before, observations: observations)
                }
                return Reports.make(mode: options.mode, status: .pass, reasons: [.capabilityVerified], binary: before,
                                    continuity: .matched, restarted: options.manualRestart,
                                    observations: observations, installed: checked)
            }
            guard options.mode == .inspectCLI else { throw HarnessError.invalidArguments }
            var observations: [ProcessObservation] = []
            for (command, arguments) in [(Command.version, ["--version"]), (.chainStatus, ["memory-chain", "status"])] {
                let result = await NativeCLI.run(executable: resolved, command: command, arguments: arguments, capture: false, interrupts: interrupts)
                observations.append(result.observation)
                guard result.observation.state == .exited, result.observation.exitCode == 0 else {
                    return Reports.make(mode: options.mode,
                                        status: result.observation.state == .cancelled ? .blocked : .fail,
                                        reasons: [result.observation.state == .cancelled ? .cancelled : .processUnavailable],
                                        binary: before, observations: observations)
                }
            }
            guard try LocalInput.fingerprint(at: resolved) == before else { throw HarnessError.binaryChanged }
            return Reports.make(mode: .inspectCLI, status: .notReady, reasons: [.legacyCensusOnly, .installedIdentityUnavailable],
                                binary: before, continuity: .matched, observations: observations)
        } catch is CancellationError { return Reports.make(mode: options.mode, status: .blocked, reasons: [.cancelled]) }
        catch let error as HarnessError {
            let reason: Reason
            switch error {
            case .invalidArguments: reason = .invalidArguments
            case .invalidExecutable: reason = .invalidExecutable
            case .binaryChanged: reason = .binaryChanged
            case .invalidBaseline: reason = .invalidBaseline
            case .unsupportedReportVersion: reason = .unsupportedReportVersion
            case .checksFailed: reason = .checksFailed
            }
            return Reports.make(mode: options.mode, status: .fail, reasons: [reason])
        } catch { return Reports.make(mode: options.mode, status: .fail, reasons: [.processUnavailable]) }
    }
}

private enum PureChecks {
    /// Parser/report-only fixtures. They never fingerprint, spawn, connect, open a store or prove installation.
    static func run() throws {
        try require(Options.parse([]).mode == .dryRun)
        try require(Options.parse(["--help"]).mode == .help)
        try rejects(["dry-run", "--authorize"])
        try rejects(["inspect-cli", "--authorize", "--authorize"])
        try rejects(["exercise", "--tag", "not-a-uuid"])
        try rejects(["inspect-cli", "--executable", "relative"])
        try rejects(["restart"])
        for mode in [Mode.inspectCLI, .exercise, .verifyExisting] { try require(Options(mode: mode).refusal() == .authorizationRequired) }
        guard let id = UUID(uuidString: "00000000-0000-4000-8000-000000000001") else { throw HarnessError.checksFailed }
        let pin = Pin(build: Build(binarySHA256: String(repeating: "a", count: 64), revision: String(repeating: "b", count: 40)), storeID: id)
        let receipt = Receipt(version: 1, originalMemoryID: id, idempotencyKey: id, originalPin: pin, originalLaunchID: id)
        let observation = CapabilityObservation(identity: Identity(pin: pin, launchID: id), original: receipt, replayVerified: false)
        let request = CapabilityRequest(version: 1, operation: .exercise, expected: pin, idempotencyKey: id,
                                        original: nil, previousLaunchID: nil, allowReplay: false)
        let valid = CapabilityResponse(version: 1, status: .pass, failure: nil, observation: observation)
        try require(Reports.checked(valid, request: request) == observation)
        let noObservation = CapabilityResponse(version: 1, status: .pass, failure: nil, observation: nil)
        try require(Reports.checked(noObservation, request: request) == nil)
        let read = CapabilityRequest(version: 1, operation: .verifyExisting, expected: pin, idempotencyKey: id,
                                     original: receipt, previousLaunchID: id, allowReplay: false)
        try require(Reports.checked(valid, request: read) == nil) // Same launch is not restart evidence.
        let inventory = Reports.make(mode: .inspectCLI, status: .notReady, reasons: [.legacyCensusOnly])
        try require(inventory.installedStoreIdentity == .notReady && inventory.installed == nil)
        let data = try JSONEncoder().encode(inventory)
        try require(JSONDecoder().decode(Evidence.self, from: data).scope == .cliInventory)
        try require(Set(Status.allCases) == [.notReady, .blocked, .fail, .pass])
        var options = Options(mode: .exercise, authorized: true, executable: URL(fileURLWithPath: "/acceptance-fixture/andromeda"), tag: id)
        try require(options.refusal() == .trustedIdentityRequired) // No filesystem access for this fixture.
        options.binary = pin.build.binarySHA256; options.revision = pin.build.revision; options.store = id
        try require(options.refusal() == nil)
        options.mode = .verifyExisting
        try require(options.refusal() == .existingMemoryIDRequired)
        options.memoryID = id
        try require(options.refusal() == .baselineRequired)
        options.baseline = options.executable
        try require(options.refusal() == .manualRestartRequired)
        options.manualRestart = true
        do { _ = try Reports.original(inventory, options: options, cliDigest: pin.build.binarySHA256); throw HarnessError.checksFailed }
        catch HarnessError.invalidBaseline { /* Inventory can never authorize existing-read acceptance. */ }
    }

    /// Uses a closed assertion failure without reflecting fixture or operator input.
    private static func require(_ condition: @autoclosure () throws -> Bool) throws {
        guard try condition() else { throw HarnessError.checksFailed }
    }

    /// Rejects malformed parser fixtures without performing any effectful operation.
    private static func rejects(_ arguments: [String]) throws {
        do { _ = try Options.parse(arguments); throw HarnessError.checksFailed }
        catch HarnessError.invalidArguments { /* Expected finite parse rejection. */ }
    }
}

@main private struct MemoryV1Acceptance {
    static let help = """
    Memory v1 capability acceptance. Default: dry-run. No installed acceptance is claimed.
      --help | dry-run | self-test
      inspect-cli --authorize --executable <absolute-installed-cli>
      exercise --authorize --executable <absolute-installed-cli> --tag <uuid>
        --trusted-binary-sha256 <running-app-digest> --trusted-revision <build-revision>
        --trusted-store-id <opaque-store-uuid> [--allow-replay]
      verify-existing --authorize --executable <absolute-installed-cli> --tag <original-key>
        --trusted-binary-sha256 <same-app-digest> --trusted-revision <same-build-revision>
        --trusted-store-id <same-store-uuid> --memory-id <original-id>
        --baseline <original-v2-exercise-report> --manual-restart-confirmed
    Identity expectations must come from independent trusted build/app authority, not a checkout
    or an untrusted receipt. The CLI must connect to the actual visible app-owned capability.
    Without that composition the result remains notReady. No restart, installation, repair,
    rebuild, alternate store or automatic retry exists. verify-existing is ID-specific read-only.
    Opaque continuity IDs are in reports; keep reports access-controlled. No memory text is emitted.
    self-test pass means pure protocol/parser checks only, never installed acceptance.
    Exit: 0 plan/help/pure or capability pass; 2 notReady; 3 blocked; 1 fail.
    """

    /// Emits one bounded sanitized report; never saves a receipt or selects a store itself.
    @MainActor static func main() async {
        let options: Options
        do { options = try Options.parse(Array(CommandLine.arguments.dropFirst())) }
        catch { emit(Reports.make(mode: .dryRun, status: .blocked, reasons: [.invalidArguments])); Darwin.exit(3) }
        if options.mode == .help { print(help); return }
        let evidence = await Acceptance.run(options)
        if options.authorized {
            let logger = Logger(subsystem: "ai.andromeda.memory-acceptance", category: "decision")
            logger.notice("acceptance status=\(evidence.status.rawValue, privacy: .public)")
        }
        emit(evidence)
        switch evidence.status {
        case .pass: return
        case .notReady: Darwin.exit(options.mode == .dryRun ? 0 : 2)
        case .blocked: Darwin.exit(3)
        case .fail: Darwin.exit(1)
        }
    }

    /// JSONEncoder owns escaping; only a fixed finite message can escape on encoding failure.
    private static func emit(_ evidence: Evidence) {
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(evidence), as: UTF8.self))
        } catch { FileHandle.standardError.write(Data("acceptance report encoding failed\n".utf8)); Darwin.exit(1) }
    }
}
