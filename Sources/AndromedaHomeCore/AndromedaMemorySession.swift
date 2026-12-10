import Foundation
import MemoryKit
import Observation
import os.log

enum AndromedaMemoryLogger {
    private static let subsystem = "com.andromeda.home"
    static let core = Logger(subsystem: subsystem, category: "MemorySession")
}

/// Stable client capability IDs; implementation selection stays behind the curtain.
public enum AndromedaMemoryCapability: String, Sendable, CaseIterable {
    case memoryRecall = "memory_recall"
    case memoryRetain = "memory_retain"
    case memoryForget = "memory_forget"
    case memoryHealth = "memory_health"
    case recall = "memory.recall"
    case store = "memory.store"
    case journal = "memory.journal"
    case sessionDump = "memory.session_dump"

    /// Human-facing command hints are exhaustive rather than derived from implementation names.
    public var verb: String {
        switch self {
        case .memoryRecall, .recall: return "recall"
        case .memoryRetain, .store: return "store"
        case .memoryForget: return "forget"
        case .memoryHealth: return "health"
        case .journal: return "journal"
        case .sessionDump: return "session dump"
        }
    }
}

/// Parsed Home command; session dumps are intentionally not collapsed into journals.
public enum AndromedaMemoryCommand: Equatable, Sendable {
    case recall(query: String)
    case store(narrative: String)
    case retain(narrative: String)
    case forget(target: String)
    case health
    case journal(body: String)
    case sessionDump(body: String)

    /// Uses the common resolver at the actual caller boundary; deprecated inference aliases are unsupported here.
    public static func parse(_ raw: String) -> AndromedaMemoryCommand? {
        guard let command = MemoryClientCommand(raw) else { return nil }
        switch command.verb {
        case .recall: return .recall(query: command.argument)
        case .forget: return .forget(target: command.argument)
        case .health: return command.argument.isEmpty ? .health : nil
        case .retain:
            guard let semantics = MemoryClientWriteSemantics(capabilityID: command.capabilityID) else { return nil }
            switch semantics.kind {
            case .journal: return .journal(body: command.argument)
            case .sessionDump: return .sessionDump(body: command.argument)
            case .episodic:
                return semantics.provenance == MemoryVerb.retain.rawValue
                    ? .retain(narrative: command.argument) : .store(narrative: command.argument)
            case .inferAliasDeprecated, .forgetTombstone: return nil
            }
        }
    }

    /// Retains the source capability needed to resolve write kind before persistence.
    public var capability: AndromedaMemoryCapability {
        switch self {
        case .recall: return .memoryRecall
        case .retain: return .memoryRetain
        case .forget: return .memoryForget
        case .health: return .memoryHealth
        case .store: return .store
        case .journal: return .journal
        case .sessionDump: return .sessionDump
        }
    }
}

/// Compatibility presentation projection; typed source evidence is retained in `lastRecall`.
public enum AndromedaMemoryOutcome: Equatable, Sendable {
    case idle
    case syncing
    case recalled(hits: [AndromedaMemoryHit], degraded: Bool, note: String?)
    case stored(idSummary: String)
    case journaled(idSummary: String)
    case empty(message: String)
    case failed(message: String)
}

public struct AndromedaMemoryHit: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let subtitle: String
    public let sourceLabel: String
    public let visibility: String?

    /// Copies only the client presentation fields from an immutable recall hit.
    public init(id: UUID, title: String, subtitle: String, sourceLabel: String, visibility: String?) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.sourceLabel = sourceLabel
        self.visibility = visibility
    }
}

/// Full model outcome, including both source statuses when no hits were returned.
public struct AndromedaMemoryRecallOutcome: Equatable, Sendable {
    public let hits: [AndromedaMemoryHit]
    public let status: MemoryClientRecallStatus
}

/// App-owned memory session. Injected clients never cause a second store to be opened.
@MainActor
@Observable
public final class AndromedaMemorySession {
    public var lastOutcome: AndromedaMemoryOutcome = .idle
    public private(set) var lastRecall: AndromedaMemoryRecallOutcome?
    public private(set) var isReady: Bool = false
    public var activeVisibility: VisibilityLevel = .private

    @ObservationIgnored private var container: SwiftDataContainer?
    @ObservationIgnored private var memoryClient: MemoryClientSession?
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private let now: @Sendable () -> Date
    private let vaultURL: URL
    private let storeURL: URL

    /// Preserves the existing app store selection; tests and installed adapters inject the same capability seam.
    public init(
        vaultPath: String = ("~/Developer/SecondBrain" as NSString).expandingTildeInPath,
        storePath: String? = nil,
        memoryClient: MemoryClientSession? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        vaultURL = URL(fileURLWithPath: vaultPath, isDirectory: true)
        let defaultStore = ("~/.multibrain/anima-hot.store" as NSString).expandingTildeInPath
        storeURL = URL(fileURLWithPath: storePath ?? defaultStore)
        self.memoryClient = memoryClient
        self.now = now
        isReady = memoryClient != nil
    }

    /// Composition-only hook for an installed capability bound to the already-open app authority.
    /// This returns the same actor, never a newly opened default store; nil means authority is unavailable.
    public var appOwnedMemoryAuthority: SwiftDataContainer? { container }

    /// Exact on-disk store path owned by this session; used to read or explicitly provision store identity.
    public var persistedStoreURL: URL { storeURL }

    /// Attaches services created by the visible app lifecycle, invalidating results from the previous session.
    public func attachMemoryServices(
        container: SwiftDataContainer,
        capture: CaptureService,
        retrieval: RetrievalService
    ) {
        generation &+= 1
        self.container = container
        memoryClient = MemoryClientSession(capture: capture, retrieval: retrieval)
        isReady = true
        lastRecall = nil
        lastOutcome = .idle
    }

    /// Opens the existing authority once; injected sessions skip all filesystem and process setup.
    public func start() async {
        guard !isReady else { return }
        do {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let container = try SwiftDataContainer.createOnDisk(at: storeURL)
            try Task.checkCancellation()
            attachMemoryServices(
                container: container,
                capture: CaptureService(container: container),
                retrieval: RetrievalService(
                    container: container,
                    vaultURL: vaultURL,
                    ripgrepExecutable: "/opt/homebrew/bin/rg"
                )
            )
            AndromedaMemoryLogger.core.info("memory_session outcome=ready")
        } catch is CancellationError {
            shutdown()
        } catch {
            isReady = false
            lastOutcome = .failed(message: "Memory store unavailable")
            AndromedaMemoryLogger.core.error("memory_session outcome=unavailable")
        }
    }

    /// Releases only this app's references and invalidates suspended results; never closes or deletes shared data.
    public func shutdown() {
        generation &+= 1
        memoryClient = nil
        container = nil
        isReady = false
        lastRecall = nil
        lastOutcome = .idle
    }

    /// Dispatches the actual parsed command through one capability client, preserving kind and provenance.
    public func execute(_ command: AndromedaMemoryCommand) async {
        guard isReady, let memoryClient else {
            lastOutcome = .failed(message: "Memory session not ready")
            return
        }
        generation &+= 1
        let token = generation
        lastRecall = nil
        lastOutcome = .syncing
        do {
            try Task.checkCancellation()
            switch command {
            case .recall(let query):
                try await runRecall(query: query, client: memoryClient, token: token)
            case .store(let narrative), .retain(let narrative):
                try await runStore(narrative: narrative, capability: command.capability, client: memoryClient, token: token)
            case .journal(let body), .sessionDump(let body):
                try await runStore(
                    narrative: body.isEmpty ? defaultCaptureBody(for: command.capability) : body,
                    capability: command.capability,
                    client: memoryClient,
                    token: token
                )
            case .forget:
                apply(.failed(message: "Memory forget is not available in this session"), token: token)
            case .health:
                apply(.empty(message: "Memory health is not available in this session"), token: token)
            }
        } catch is CancellationError {
            apply(.idle, token: token)
        } catch {
            apply(.failed(message: "Memory operation unavailable"), token: token)
            AndromedaMemoryLogger.core.error("memory_operation outcome=unavailable")
        }
    }

    /// Prevents cancelled, superseded or shutdown-session work from replacing current model state.
    private func apply(_ outcome: AndromedaMemoryOutcome, token: UInt64) {
        guard generation == token else { return }
        lastOutcome = outcome
    }

    /// Retains both typed stage statuses before projecting a backwards-compatible presentation outcome.
    private func runRecall(query: String, client: MemoryClientSession, token: UInt64) async throws {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, needle.utf8.count <= 65_536 else {
            apply(.empty(message: "Type recall <query> to search memories"), token: token)
            return
        }
        let result = try await client.recall(RecallQuery(text: needle, limit: 12, includeVaultFallback: true))
        try Task.checkCancellation()
        guard generation == token else { return }
        let rows = result.hits.prefix(12).map { hit in
            let title = hit.narrative.trimmingCharacters(in: .whitespacesAndNewlines)
            let source: String
            switch hit.source {
            case .hotStore: source = "hot"
            case .vault: source = "vault"
            case .semantic: source = "semantic"
            }
            return AndromedaMemoryHit(
                id: hit.id,
                title: title.isEmpty ? "(empty)" : String(title.prefix(120)),
                subtitle: hit.project ?? "",
                sourceLabel: source,
                visibility: hit.visibility
            )
        }
        let status = MemoryClientRecallStatus(result: result)
        lastRecall = AndromedaMemoryRecallOutcome(hits: rows, status: status)
        lastOutcome = rows.isEmpty
            ? .empty(message: status.emptyMessage)
            : .recalled(hits: rows, degraded: status.isDegraded, note: status.summary)
        AndromedaMemoryLogger.core.info("memory_recall outcome=complete hits=\(rows.count) degraded=\(status.isDegraded)")
    }

    /// Resolves the typed kind once and sends its agreed provenance/tag encoding to the app's capture authority.
    private func runStore(
        narrative: String,
        capability: AndromedaMemoryCapability,
        client: MemoryClientSession,
        token: UInt64
    ) async throws {
        let body = narrative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.utf8.count <= 65_536,
            let semantics = MemoryClientWriteSemantics(capabilityID: capability.rawValue)
        else {
            apply(.empty(message: "Type \(capability.verb) <text> to capture"), token: token)
            return
        }
        let visibility = VisibilityFilter.determineVisibility(
            for: body, suggestedVisibility: activeVisibility.rawValue, tags: semantics.tags
        )
        if let level = VisibilityLevel(rawValue: visibility) { activeVisibility = level }
        let id = try await client.store(MemoryClientWrite(
            narrative: body, project: "andromeda-home", agent: "andromeda-home",
            visibility: visibility, semantics: semantics
        ))
        // Preserve acknowledged acceptance even if cancellation arrives after commit.
        let summary = String(id.uuidString.prefix(8))
        switch semantics.kind {
        case .journal, .sessionDump: apply(.journaled(idSummary: summary), token: token)
        case .episodic, .inferAliasDeprecated, .forgetTombstone: apply(.stored(idSummary: summary), token: token)
        }
        AndromedaMemoryLogger.core.info("memory_store outcome=accepted")
    }

    /// Injected time makes empty journal/dump commands deterministic without conflating their narratives.
    private func defaultCaptureBody(for capability: AndromedaMemoryCapability) -> String {
        let stamp = ISO8601DateFormatter().string(from: now())
        switch capability {
        case .sessionDump: return "Session dump \(stamp) — captured from AndromedaHome (\(capability.rawValue))."
        default: return "Journal entry \(stamp) — captured from AndromedaHome (\(capability.rawValue))."
        }
    }
}
