import AndromedaMCPHub
import Foundation
import MemoryKit
import Observation
import os.log

enum HUDLogger {
    private static let subsystem = "com.andromeda.hud"
    static let core = Logger(subsystem: subsystem, category: "🧠 HUDModel")
}

/// 🩺 Injectable probe behind `memory_health` (HAB-599) — tests fixture the
/// report; the live default reads the hub census + telemetry + proof state.
public typealias ChainHealthProvider = @Sendable () async throws -> MemoryChainHealthReport

/// Typed `memory_health` failures surfaced on the HUD glass.
public enum ChainHealthError: LocalizedError, Sendable, Equatable {
    case hubConfigMissing(path: String)

    public var errorDescription: String? {
        switch self {
        case let .hubConfigMissing(path):
            "no hub config at \(path) — see ADR-0019 (mcp-hub-config-schema)"
        }
    }
}

/// 🌟 Stable client capability IDs — never tracker brands.
///
/// Canonical Andromida verbs use underscore form (`memory_recall` …).
/// Dotted `memory.*` / `infer.write` remain compatibility shims (BIN-247).
public enum HUDCapabilityID: String, Sendable {
    case memoryRecall = "memory_recall"
    case memoryRetain = "memory_retain"
    case memoryForget = "memory_forget"
    case memoryHealth = "memory_health"
    /// Compatibility shim → `memory_recall`.
    case recall = "memory.recall"
    /// Compatibility shim → `memory_retain`.
    case store = "memory.store"
    case journal = "memory.journal"
    case sessionDump = "memory.session_dump"
    case inferWrite = "infer.write"
    case project = "project.state"

    /// Exact match or `rawValue` followed by a space (command-line verb form).
    func matchesExactOrSpaced(_ lower: String) -> Bool {
        lower == rawValue || lower.hasPrefix(rawValue + " ")
    }

    /// Argument text after this capability verb on a trimmed command line.
    func argument(from trimmed: String) -> String {
        String(trimmed.dropFirst(rawValue.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 🌟 Parsed HUD submit verbs (retain/recall/forget/health + legacy shims).
public enum HUDCommand: Equatable, Sendable {
    case store(narrative: String)
    case retain(narrative: String)
    case forget(target: String)
    case health
    case journal(body: String)
    case sessionDump(body: String)
    case inferWrite(thought: String)
    /// List / filter projects (`project.state` / `project` / `project.state list`).
    case project(query: String)
    /// Create a draft item (`project.state create <title>`).
    case projectCreate(title: String)
    /// Update an item title (`project.state update <id> <title>`).
    case projectUpdate(id: String, title: String)
    case recall(query: String)

    /// 🔮 Parse leading verbs; bare text defaults to recall.
    public static func parse(_ raw: String) -> HUDCommand? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        // Resolve memory commands at the real dispatcher, not a parallel substring parser.
        if let memory = MemoryClientCommand(trimmed) {
            switch memory.verb {
            case .recall: return .recall(query: memory.argument)
            case .forget: return .forget(target: memory.argument)
            case .health: return memory.argument.isEmpty ? .health : nil
            case .retain:
                guard let semantics = MemoryClientWriteSemantics(capabilityID: memory.capabilityID) else { return nil }
                switch semantics.kind {
                case .journal: return .journal(body: memory.argument)
                case .sessionDump: return .sessionDump(body: memory.argument)
                case .inferAliasDeprecated: return .inferWrite(thought: memory.argument)
                case .episodic:
                    return semantics.provenance == MemoryVerb.retain.rawValue
                        ? .retain(narrative: memory.argument) : .store(narrative: memory.argument)
                case .forgetTombstone: return nil
                }
            }
        }

        // project.state create <title>  |  project create <title>
        let projectCreate = HUDCapabilityID.project.rawValue + " create"
        if lower.hasPrefix(projectCreate) || lower.hasPrefix("project create") {
            let prefix = lower.hasPrefix(projectCreate) ? projectCreate : "project create"
            let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return .projectCreate(title: rest)
        }

        // project.state update <id> <title>  |  project update <id> <title>
        let projectUpdate = HUDCapabilityID.project.rawValue + " update"
        if lower.hasPrefix(projectUpdate) || lower.hasPrefix("project update") {
            let prefix = lower.hasPrefix(projectUpdate) ? projectUpdate : "project update"
            let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            let id = parts.first.map(String.init) ?? ""
            let title = parts.count > 1 ? String(parts[1]) : ""
            return .projectUpdate(id: id, title: title)
        }

        if lower.hasPrefix(HUDCapabilityID.project.rawValue) || lower.hasPrefix("project ") || lower == "project" {
            let prefixLen = lower.hasPrefix(HUDCapabilityID.project.rawValue)
                ? HUDCapabilityID.project.rawValue.count
                : "project".count
            let rest = String(trimmed.dropFirst(prefixLen)).trimmingCharacters(in: .whitespacesAndNewlines)
            let restLower = rest.lowercased()
            // Bare verbs with no args still route to mutate (empty → hint).
            if restLower == "create" {
                return .projectCreate(title: "")
            }
            if restLower == "update" {
                return .projectUpdate(id: "", title: "")
            }
            return .project(query: rest)
        }
        if lower.hasPrefix("recall ") || lower == "recall" {
            let rest = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            return .recall(query: rest)
        }
        return .recall(query: trimmed)
    }

    public var capabilityID: HUDCapabilityID {
        switch self {
        case .retain: return .memoryRetain
        case .forget: return .memoryForget
        case .health: return .memoryHealth
        case .store: return .store
        case .journal: return .journal
        case .sessionDump: return .sessionDump
        case .inferWrite: return .inferWrite
        case .project, .projectCreate, .projectUpdate: return .project
        case .recall: return .memoryRecall
        }
    }
}

public enum HUDOutcome: Equatable, Sendable {
    case idle
    case syncing
    case recalled(hits: [MemoryHit])
    case stored(idSummary: String)
    case journaled(idSummary: String)
    /// 🌐 Capability `project.state.list` result — titles/status only, no tracker brands.
    case projects(states: [ProjectState])
    /// ✨ Capability `project.state.create` confirmation.
    case created(title: String)
    /// ✨ Capability `project.state.update` confirmation.
    case updated(title: String)
    /// 🩺 Capability `memory_health` — operator memory-chain census (HAB-599/BIN-287).
    case chainHealth(MemoryChainHealthReport)
    case empty(message: String)
    case failed(message: String)

    /// Whether the frosted results panel should appear below search.
    public var showsResultsPanel: Bool {
        switch self {
        case .idle:
            return false
        case .syncing, .recalled, .projects, .stored, .journaled, .created, .updated, .chainHealth, .empty, .failed:
            return true
        }
    }
}

/// Complete recall model outcome; status survives even when the compatibility tray has no rows.
public struct HUDMemoryRecallOutcome: Sendable, Equatable {
    public let hits: [MemoryHit]
    public let status: MemoryClientRecallStatus
}

/// Compact fleet pulse for the HUD chip (headline only — no roster).
public struct HUDFleetPulse: Equatable, Sendable {
    public var status: FleetHealthStatus
    public var attentionCount: Int
    public var detail: String

    public init(
        status: FleetHealthStatus = .unknown,
        attentionCount: Int = 0,
        detail: String = "fleet idle"
    ) {
        self.status = status
        self.attentionCount = attentionCount
        self.detail = detail
    }

    public static func from(report: FleetObserveReport) -> HUDFleetPulse {
        let attention = report.attentionRows.count
        let status: FleetHealthStatus = {
            if report.attentionRows.contains(where: { $0.attention == .critical }) {
                return .red
            }
            if !report.attentionRows.isEmpty {
                return .yellow
            }
            return report.health.status
        }()
        let detail = report.headlineWhy
            ?? "Fleet pulse \(report.health.status.rawValue) · \(attention) attention(s)"
        return HUDFleetPulse(status: status, attentionCount: attention, detail: detail)
    }
}

@MainActor
@Observable
public final class HUDModel {
    public var lastOutcome: HUDOutcome = .idle
    public private(set) var isReady: Bool = false
    public private(set) var lastRecall: HUDMemoryRecallOutcome?

    /// Last N submitted queries (shown when field empty + expanded).
    public private(set) var recentQueries: [String] = []

    /// Transient UX after Enter on a recall hit (open path / copy narrative).
    public var activationFeedback: String?

    /// Compact fleet-observe / health pulse for the HUD chip.
    public var fleetPulse: HUDFleetPulse = HUDFleetPulse()

    /// Mirror of the search-field text — the App Control window into the
    /// glass (HAB-838). `HUDView` writes it as the user types; the App
    /// Control dispatcher writes it on `hud.submit-query` so the field and
    /// the live-search chain see programmatic submits exactly as typed ones.
    /// SwiftUI's `onChange` fires only on real value changes, so the two-way
    /// mirror converges without looping.
    public var fieldQuery: String = ""

    /// 🔮 Capability surface for `project.state.*` — live Studio bridge by default.
    public private(set) var projectSurface: any ProjectStateSurface

    /// 🩺 Capability probe for `memory_health` — live hub census by default
    /// (config + socket probe + telemetry tail + proof state); injectable for tests.
    @ObservationIgnored private let chainHealthProvider: ChainHealthProvider

    /// UserDefaults key for persisted recent queries — exposed for test isolation.
    public static let recentQueriesDefaultsKey = "andromeda.hud.recentQueries"
    private static let recentQueriesLimit = 8

    @ObservationIgnored private var container: SwiftDataContainer?
    @ObservationIgnored private var capture: CaptureService?
    @ObservationIgnored private var retrieval: RetrievalService?
    @ObservationIgnored private var memoryClient: MemoryClientSession?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var feedbackClearTask: Task<Void, Never>?
    @ObservationIgnored private var submitTask: Task<Void, Never>?
    @ObservationIgnored private var submitTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var submitGate: SubmitFinishGate?
    /// Bumped on each submit / cancel so stale recalls cannot leave `.syncing` forever.
    @ObservationIgnored private var submitGeneration: UInt64 = 0

    /// Hard wall-clock budget for any submit (recall / store / project.state).
    public var submitTimeoutNanoseconds: UInt64 = 2_500_000_000

    /// - Parameters:
    ///   - projectSurface: Capability surface for `project.state.*` (defaults to live Studio bridge).
    ///   - chainHealthProvider: Capability probe for `memory_health` (defaults to live hub census).
    ///   - memorySessionReady: When `true`, skips on-disk MemoryKit boot in `.task` — use for
    ///     unit/perf tests so SwiftUI appearance does not retain the model via `start()`.
    ///   - recentQueries: When non-`nil`, seeds the in-memory list and skips UserDefaults load
    ///     (snapshot / unit fixtures). Pass `[]` for an empty hermetic slate.
    ///   - memoryClient: App-owned capability adapter; when supplied, start never opens another store.
    ///   - now: Clock used only to create journal-family default narratives.
    public init(
        projectSurface: (any ProjectStateSurface)? = nil,
        chainHealthProvider: @escaping ChainHealthProvider = HUDModel.liveChainHealth,
        memorySessionReady: Bool = false,
        recentQueries: [String]? = nil,
        memoryClient: MemoryClientSession? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.projectSurface = projectSurface ?? ProjectStateBridgeFactory.makeStudioBridge()
        self.chainHealthProvider = chainHealthProvider
        self.memoryClient = memoryClient
        self.now = now
        if let recentQueries {
            self.recentQueries = Array(recentQueries.prefix(Self.recentQueriesLimit))
        } else {
            self.recentQueries = Self.loadRecentQueries()
        }
        self.isReady = memorySessionReady || memoryClient != nil
    }

    /// Clears persisted recent queries — call from test setUp/tearDown for hermetic snapshots.
    public static func clearPersistedRecentQueries() {
        UserDefaults.standard.removeObject(forKey: recentQueriesDefaultsKey)
    }

    /// Composition-only reference to the already-open app authority; never constructs a second store.
    public var appOwnedMemoryAuthority: SwiftDataContainer? { container }

    /// Attaches the app's existing services and invalidates suspended work from the previous session.
    public func attachMemoryServices(
        container: SwiftDataContainer,
        capture: CaptureService,
        retrieval: RetrievalService
    ) {
        cancelInFlightWork()
        self.container = container
        self.capture = capture
        self.retrieval = retrieval
        memoryClient = MemoryClientSession(capture: capture, retrieval: retrieval)
        isReady = true
        lastRecall = nil
        lastOutcome = .idle
    }

    /// Boots only the existing app-owned authority; injected capability sessions perform no disk setup.
    public func start() async {
        guard !isReady else { return }
        do {
            try Task.checkCancellation()
            let defaultStore = ("~/.multibrain/anima-hot.store" as NSString).expandingTildeInPath
            let storeURL = URL(fileURLWithPath: defaultStore)
            let vaultPath = ("~/Developer/SecondBrain" as NSString).expandingTildeInPath
            let vaultURL = URL(fileURLWithPath: vaultPath, isDirectory: true)

            let parent = storeURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

            try Task.checkCancellation()
            let container = try SwiftDataContainer.createOnDisk(at: storeURL)
            try Task.checkCancellation()
            self.container = container
            self.capture = CaptureService(container: container)
            self.retrieval = RetrievalService(
                container: container,
                vaultURL: vaultURL,
                ripgrepExecutable: "/opt/homebrew/bin/rg"
            )
            if let capture, let retrieval {
                memoryClient = MemoryClientSession(capture: capture, retrieval: retrieval)
            }
            isReady = true
            refreshFleetPulse()
            HUDLogger.core.info("🎉 ✨ HUD MEMORY SESSION AWAKENS")
        } catch is CancellationError {
            shutdown()
            HUDLogger.core.info("🌙 HUD session boot cancelled")
        } catch {
            isReady = false
            lastOutcome = .failed(message: "Memory store unavailable")
            HUDLogger.core.error("memory_session outcome=unavailable")
        }
    }

    /// Drop session services and cancel in-flight work so the model can deallocate.
    public func shutdown() {
        cancelInFlightWork()
        feedbackClearTask?.cancel()
        feedbackClearTask = nil
        capture = nil
        retrieval = nil
        container = nil
        memoryClient = nil
        isReady = false
        lastRecall = nil
        lastOutcome = .idle
        activationFeedback = nil
    }

    #if DEBUG
    /// Test seam — inject a deterministic capture/retrieval session so integration and
    /// snapshot tests can drive the real `submitQuery` → recall/store → `applyOutcome`
    /// pipeline against an in-memory store (no on-disk boot, no live vault ripgrep).
    /// Never called in production; the real session is built in `start()`.
    func injectSessionForTesting(retrieval: RetrievalService, capture: CaptureService? = nil) {
        self.retrieval = retrieval
        if let capture {
            self.capture = capture
            memoryClient = MemoryClientSession(capture: capture, retrieval: retrieval)
        } else {
            memoryClient = MemoryClientSession(
                store: { _ in throw MemoryClientFailure.notReady },
                recall: { query in try await retrieval.recallMemory(query) }
            )
        }
        isReady = true
    }
    #endif

    /// 👁️ Compact FleetObserveComposer pulse (local health.json × launchctl — no paid paths).
    public func refreshFleetPulse() {
        let report = FleetObserveComposer.observeLive(observingHostRole: .hub)
        fleetPulse = HUDFleetPulse.from(report: report)
    }

    /// Owns one submit and one bounded timeout; cancellation never leaves an unowned recall behind.
    public func submitQuery(_ query: String, recordRecent: Bool = true) async {
        guard query.utf8.count <= 65_536, !Task.isCancelled,
            let command = HUDCommand.parse(query) else { return }

        if recordRecent {
            recordRecentQuery(query)
        }

        cancelInFlightWork()
        submitGeneration &+= 1
        let token = submitGeneration
        lastRecall = nil
        activationFeedback = nil
        lastOutcome = .syncing

        let timeout = min(30_000_000_000, max(1_000_000, submitTimeoutNanoseconds))
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let gate = SubmitFinishGate(continuation: continuation)
                submitGate = gate
                submitTask = Task { @MainActor [weak self] in
                    guard let self, !Task.isCancelled else {
                        gate.finish()
                        return
                    }
                    await self.executeCommand(command, token: token)
                    if self.submitGeneration == token {
                        self.submitTask = nil
                        self.submitTimeoutTask?.cancel()
                        self.submitTimeoutTask = nil
                        self.submitGate = nil
                    }
                    gate.finish()
                }
                submitTimeoutTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds: timeout) }
                    catch { return }
                    guard let self, self.submitGeneration == token else { return }
                    self.submitTask?.cancel()
                    self.submitTask = nil
                    self.submitTimeoutTask = nil
                    self.submitGeneration &+= 1
                    self.lastRecall = nil
                    self.lastOutcome = .failed(message: "Timed out — try a more specific query")
                    self.submitGate = nil
                    HUDLogger.core.error("memory_submit outcome=timed_out")
                    gate.finish()
                }
            }
        } onCancel: {
            // MainActor owns all task handles; this bounded hop performs teardown only.
            Task { @MainActor [weak self] in
                guard let self, self.submitGeneration == token else { return }
                self.cancelInFlightWork()
            }
        }
    }

    /// Cancel in-flight submit and clear Working / results without tearing down the session.
    public func dismissResults() {
        cancelInFlightWork()
        lastOutcome = .idle
        lastRecall = nil
        activationFeedback = nil
    }

    /// Escape / collapse: abandon Working and any pending recall.
    public func cancelInFlightWork() {
        submitGeneration &+= 1
        submitTask?.cancel()
        submitTask = nil
        submitTimeoutTask?.cancel()
        submitTimeoutTask = nil
        submitGate?.finish()
        submitGate = nil
        lastRecall = nil
        if case .syncing = lastOutcome {
            lastOutcome = .idle
        }
    }

    /// Apply only if this submit is still the active generation (timeout / Escape / supersede).
    private func applyOutcome(_ outcome: HUDOutcome, token: UInt64) {
        guard submitGeneration == token, !Task.isCancelled else { return }
        lastOutcome = outcome
    }

    /// Runs real model dispatch against the injected capability boundary, not fixture-only parser logic.
    private func executeCommand(_ command: HUDCommand, token: UInt64) async {
        switch command {
        case .project(let needle):
            await runProject(query: needle, token: token)
        case .projectCreate(let title):
            await runProjectCreate(title: title, token: token)
        case .projectUpdate(let id, let title):
            await runProjectUpdate(id: id, title: title, token: token)
        case .store(let narrative), .retain(let narrative), .inferWrite(let narrative):
            guard isReady, let memoryClient else {
                applyOutcome(.failed(message: "Memory session not ready"), token: token)
                return
            }
            await runStore(
                narrative: narrative, client: memoryClient,
                capability: command.capabilityID, token: token
            )
        case .forget(let target):
            let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                applyOutcome(
                    .empty(message: "Usage: \(HUDCapabilityID.memoryForget.rawValue) <memory-id>"),
                    token: token
                )
                return
            }
            // Tombstone path lands fully when HUD is wired to MemoryComplexityCurtain.
            applyOutcome(
                .empty(
                    message: "\(HUDCapabilityID.memoryForget.rawValue) accepted for \(trimmed) — curtain tombstone path 🚧"
                ),
                token: token
            )
        case .health:
            await runChainHealth(token: token)
        case .journal(let body), .sessionDump(let body):
            guard isReady, let memoryClient else {
                applyOutcome(.failed(message: "Memory session not ready"), token: token)
                return
            }
            await runStore(
                narrative: body.isEmpty ? defaultCaptureBody(for: command.capabilityID) : body,
                client: memoryClient, capability: command.capabilityID, token: token
            )
        case .recall(let needle):
            guard isReady, let memoryClient else {
                applyOutcome(.failed(message: "Memory session not ready"), token: token)
                return
            }
            await runRecall(query: needle, client: memoryClient, token: token)
        }
    }

    // MARK: - memory_health (HAB-599 / BIN-287)

    /// Capability: `memory_health` — operator memory-chain census. The chain
    /// report is read-only observation (config census + socket probe +
    /// telemetry tail + proof state); the HUD never mutates hub state.
    private func runChainHealth(token: UInt64) async {
        HUDLogger.core.info("🌐 🩺 memory_health AWAKENS")
        do {
            let report = try await chainHealthProvider()
            applyOutcome(.chainHealth(report), token: token)
            HUDLogger.core.info("🎉 🩺 memory_health COMPLETE overall=\(report.overall.rawValue)")
        } catch is CancellationError {
            return
        } catch {
            applyOutcome(
                .failed(message: "memory_health failed: \(error.localizedDescription)"),
                token: token
            )
            HUDLogger.core.error("💥 🩺 memory_health failed: \(error.localizedDescription)")
        }
    }

    /// Live chain-health probe: ADR-0019 hub config census, real socket
    /// probes, telemetry tail, and the ADR-0020 proof document. A missing
    /// config is an honest failure with the ADR pointer — never a fake
    /// all-green report.
    nonisolated public static func liveChainHealth() throws -> MemoryChainHealthReport {
        guard FileManager.default.fileExists(
            atPath: (MCPHubConfiguration.defaultPath as NSString).expandingTildeInPath
        ) else {
            throw ChainHealthError.hubConfigMissing(path: MCPHubConfiguration.defaultPath)
        }
        let configuration = try MCPHubConfiguration.load(from: MCPHubConfiguration.defaultPath)

        var telemetry: (records: [HubTelemetryRecord], skippedLines: Int) = ([], 0)
        do {
            telemetry = try HubTelemetryReader.tail(path: configuration.telemetryLogPath)
            if telemetry.skippedLines > 0 {
                HUDLogger.core.warning(
                    "🧹 memory_health telemetry tail skipped \(telemetry.skippedLines) malformed line(s)"
                )
            }
        } catch {
            // Unreadable telemetry degrades to an empty tail — the census
            // (sockets) is still truth — but say so, never silently.
            HUDLogger.core.error("💥 memory_health telemetry tail failed: \(error.localizedDescription)")
        }

        let proof: MemoryChainProofState?
        do {
            proof = try MemoryChainProofStore.load(from: MemoryChainProofStore.defaultPath)
        } catch {
            HUDLogger.core.error("💥 memory_health proof state unreadable: \(error.localizedDescription)")
            throw error
        }

        return MemoryChainHealth.build(
            configuration: configuration,
            probe: HubSocketProbe.probeListening(path:),
            telemetryRecords: telemetry.records,
            proof: proof
        )
    }

    public func showActivationFeedback(_ message: String) {        activationFeedback = message
        feedbackClearTask?.cancel()
        feedbackClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.activationFeedback = nil
        }
    }

    public func recordRecentQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var next = recentQueries.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        next.insert(trimmed, at: 0)
        if next.count > Self.recentQueriesLimit {
            next = Array(next.prefix(Self.recentQueriesLimit))
        }
        recentQueries = next
        UserDefaults.standard.set(recentQueries, forKey: Self.recentQueriesDefaultsKey)
    }

    private static func loadRecentQueries() -> [String] {
        (UserDefaults.standard.array(forKey: recentQueriesDefaultsKey) as? [String]) ?? []
    }

    /// Capability: `project.state.list` — filter by project/item title when needle present.
    private func runProject(query: String, token: UInt64) async {
        HUDLogger.core.info("🌐 ✨ project.state AWAKENS")
        do {
            var projects = try await projectSurface.listProjects()
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !needle.isEmpty {
                projects = Self.filterProjects(projects, matching: needle)
            }
            projects = projects.map { project in
                var copy = project
                let activeItems = project.items.filter { $0.status == .active }
                let otherOpen = project.items.filter { $0.status == .backlog || $0.status == .blocked }
                let rest = project.items.filter { $0.status == .done }
                copy.items = activeItems + otherOpen + rest
                return copy
            }

            if projects.isEmpty {
                applyOutcome(.empty(message: "No projects matched — try project.state"), token: token)
            } else {
                applyOutcome(.projects(states: projects), token: token)
            }
            HUDLogger.core.info("🎉 ✨ project.state COMPLETE hits=\(projects.count)")
        } catch is CancellationError {
            return
        } catch {
            applyOutcome(
                .failed(message: "project.state.list failed: \(Self.clientSafeProjectMessage(from: error))"),
                token: token
            )
            HUDLogger.core.error("💥 project.state failed: \(error.localizedDescription)")
        }
    }

    /// Capability: `project.state.create` — draft into first listed project (client-safe copy).
    private func runProjectCreate(title: String, token: UInt64) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            applyOutcome(
                .empty(message: "project.state.create needs a title — try project.state create <title>"),
                token: token
            )
            return
        }
        HUDLogger.core.info("🌐 ✨ project.state.create AWAKENS")
        do {
            let projects = try await projectSurface.listProjects()
            guard let projectID = projects.first?.id else {
                applyOutcome(
                    .empty(message: "project.state.create needs a project — try project.state first"),
                    token: token
                )
                return
            }
            let draft = ProjectStateDraft(projectID: projectID, title: trimmed, status: .backlog)
            _ = try await projectSurface.createItem(draft)
            applyOutcome(.created(title: trimmed), token: token)
            HUDLogger.core.info("🎉 ✨ project.state.create COMPLETE")
        } catch is CancellationError {
            return
        } catch {
            applyOutcome(
                .failed(message: "project.state.create failed: \(Self.clientSafeProjectMessage(from: error))"),
                token: token
            )
            HUDLogger.core.error("💥 project.state.create failed: \(error.localizedDescription)")
        }
    }

    /// Capability: `project.state.update` — patch item title (client-safe copy).
    private func runProjectUpdate(id: String, title: String, token: UInt64) async {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            applyOutcome(
                .empty(message: "project.state.update needs an id — try project.state update <id> <title>"),
                token: token
            )
            return
        }
        guard !trimmedTitle.isEmpty else {
            applyOutcome(
                .empty(message: "project.state.update needs a title — try project.state update <id> <title>"),
                token: token
            )
            return
        }
        HUDLogger.core.info("🌐 ✨ project.state.update AWAKENS")
        do {
            let patch = ProjectStatePatch(title: trimmedTitle)
            _ = try await projectSurface.updateItem(ProjectStateItemID(rawValue: trimmedID), patch)
            applyOutcome(.updated(title: trimmedTitle), token: token)
            HUDLogger.core.info("🎉 ✨ project.state.update COMPLETE")
        } catch {
            applyOutcome(
                .failed(message: "project.state.update failed: \(Self.clientSafeProjectMessage(from: error))"),
                token: token
            )
            HUDLogger.core.error("💥 project.state.update failed: \(error.localizedDescription)")
        }
    }

    /// 🧹 Filter projects whose title or any item title contains `needle`.
    static func filterProjects(_ projects: [ProjectState], matching needle: String) -> [ProjectState] {
        projects.compactMap { project in
            let titleHit = project.title.lowercased().contains(needle)
            let matchingItems = project.items.filter { $0.title.lowercased().contains(needle) }
            if titleHit {
                return project
            }
            guard !matchingItems.isEmpty else { return nil }
            var copy = project
            copy.items = matchingItems
            return copy
        }
    }

    /// 🧹 Strip accidental tracker brand leakage from error copy shown on glass.
    public static func clientSafeProjectMessage(from error: Error) -> String {
        ProjectStatePanelModel.clientSafeMessage(from: error)
    }

    /// Keeps completed/skipped/degraded evidence for both sources, including zero-hit results.
    private func runRecall(query: String, client: MemoryClientSession, token: UInt64) async {
        guard !query.isEmpty, query.utf8.count <= 65_536 else {
            applyOutcome(.empty(message: "Type a query to search memories"), token: token)
            return
        }

        do {
            try Task.checkCancellation()
            let result = try await client.recall(
                RecallQuery(text: query, limit: 12, includeVaultFallback: true)
            )
            try Task.checkCancellation()
            guard submitGeneration == token else { return }
            let hits = Array(result.hits.prefix(12))
            let status = MemoryClientRecallStatus(result: result)
            lastRecall = HUDMemoryRecallOutcome(hits: hits, status: status)
            if hits.isEmpty {
                applyOutcome(.empty(message: status.emptyMessage), token: token)
            } else {
                applyOutcome(.recalled(hits: hits), token: token)
                // Existing nonvisual model feedback carries the safe summary without a View redesign.
                activationFeedback = status.summary
            }
            HUDLogger.core.info("memory_recall outcome=complete hits=\(hits.count) degraded=\(status.isDegraded)")
        } catch is CancellationError {
            // Timed out / Escape — outcome already applied by submit/cancel.
            if submitGeneration == token {
                lastRecall = nil
                lastOutcome = .idle
            }
            return
        } catch {
            applyOutcome(.failed(message: "Memory recall unavailable"), token: token)
            HUDLogger.core.error("memory_recall outcome=unavailable")
        }
    }

    /// Resolves kind before capture and persists the shared provenance/tag encoding without schema changes.
    private func runStore(
        narrative: String,
        client: MemoryClientSession,
        capability: HUDCapabilityID,
        token: UInt64
    ) async {
        let body = narrative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.utf8.count <= 65_536,
            let semantics = MemoryClientWriteSemantics(capabilityID: capability.rawValue)
        else {
            applyOutcome(.empty(message: "Type \(capability.rawValue) <text> to capture"), token: token)
            return
        }

        let resolvedVisibility = VisibilityFilter.determineVisibility(
            for: body,
            suggestedVisibility: VisibilityClass.private.rawValue,
            tags: semantics.tags
        )

        do {
            try Task.checkCancellation()
            let id = try await client.store(MemoryClientWrite(
                narrative: body,
                project: "andromeda-hud",
                agent: "andromeda-hud",
                visibility: resolvedVisibility,
                semantics: semantics
            ))
            let summary = String(id.uuidString.prefix(8))
            // A completed save remains accepted, even if the caller cancelled after the durable boundary.
            guard submitGeneration == token else { return }
            switch semantics.kind {
            case .journal, .sessionDump: lastOutcome = .journaled(idSummary: summary)
            case .episodic, .inferAliasDeprecated, .forgetTombstone: lastOutcome = .stored(idSummary: summary)
            }
            HUDLogger.core.info("memory_store outcome=accepted")
        } catch is CancellationError {
            if submitGeneration == token { lastOutcome = .idle }
            return
        } catch {
            applyOutcome(.failed(message: "Memory capture unavailable"), token: token)
            HUDLogger.core.error("memory_store outcome=unavailable")
        }
    }

    /// Uses injected time and distinct narratives for journal versus session-dump intake.
    private func defaultCaptureBody(for capability: HUDCapabilityID) -> String {
        let stamp = ISO8601DateFormatter().string(from: now())
        switch capability {
        case .journal:
            return "Journal entry \(stamp) — captured from AndromedaHUD (\(capability.rawValue))."
        case .sessionDump:
            return "Session dump \(stamp) — captured from AndromedaHUD (\(capability.rawValue))."
        default:
            return "Journal entry \(stamp) — captured from AndromedaHUD."
        }
    }
}

/// One-shot resume so work + timeout never double-resume `submitQuery`'s continuation.
/// Sendability invariant: the only mutable value is lock-protected and is removed before resuming outside the lock.
private final class SubmitFinishGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    /// Owns one waiting submit continuation, shared by its work and timeout teardown paths.
    init(continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    /// Resumes at most once; no suspension or external callback occurs while holding the lock.
    func finish() {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }
}
