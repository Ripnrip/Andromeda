/**
 * MemoryVerbSurface — locked Andromida agent-facing memory verbs.
 *
 * Canonical IDs: memory_recall / memory_retain / memory_forget / memory_health.
 * Legacy dotted IDs remain as compatibility shims only. Session-end / daily dump
 * aliases are accepted but marked off the agent hot path.
 * infer.write remains a deprecated episodic-store alias, never LLM inference.
 */

import Foundation

/// Canonical Andromida memory verbs exposed to agents and companions.
public enum MemoryVerb: String, Sendable, Codable, CaseIterable, Equatable {
    case recall = "memory_recall"
    case retain = "memory_retain"
    case forget = "memory_forget"
    case health = "memory_health"

    /// Human-facing short form without the `memory_` prefix.
    public var shortName: String {
        switch self {
        case .recall: return "recall"
        case .retain: return "retain"
        case .forget: return "forget"
        case .health: return "health"
        }
    }
}

/// Dotted / short compatibility shims that resolve onto `MemoryVerb`.
///
/// Underscored forms are canonical (`MemoryVerb`); dotted / short forms live
/// here so both naming schemes stay greppable and call sites never re-type
/// the literals (issue #57 / swift-canon enum-design).
public enum MemoryCompatibilityAlias: String, Sendable, CaseIterable, Equatable {
    case memoryRecallDotted = "memory.recall"
    case recallShort = "recall"
    case memoryStoreDotted = "memory.store"
    case memoryStoreUnderscore = "memory_store"
    case storeShort = "store"
    case retainShort = "retain"
    case memoryForgetDotted = "memory.forget"
    case forgetShort = "forget"
    case memoryHealthDotted = "memory.health"
    case healthShort = "health"
    case memoryJournalDotted = "memory.journal"
    case journalShort = "journal"
    case memorySessionDumpDotted = "memory.session_dump"
    case sessionDumpUnderscore = "session_dump"
    case sessionDumpSpaced = "session dump"
    case inferWrite = "infer.write"
    case inferShort = "infer"

    /// Verb this alias routes to behind the curtain.
    public var verb: MemoryVerb {
        switch self {
        case .memoryRecallDotted, .recallShort:
            return .recall
        case .memoryStoreDotted, .memoryStoreUnderscore, .storeShort, .retainShort,
            .memoryJournalDotted, .journalShort, .memorySessionDumpDotted,
            .sessionDumpUnderscore, .sessionDumpSpaced, .inferWrite, .inferShort:
            return .retain
        case .memoryForgetDotted, .forgetShort:
            return .forget
        case .memoryHealthDotted, .healthShort:
            return .health
        }
    }

    /// Whether this alias stays on the agent hot path.
    public var isHotPath: Bool {
        switch self {
        case .memoryJournalDotted, .journalShort, .memorySessionDumpDotted,
            .sessionDumpUnderscore, .sessionDumpSpaced:
            return false
        default:
            return true
        }
    }
}

/// How a parsed capability maps onto the locked verb surface.
public enum MemoryVerbResolution: Sendable, Equatable {
    /// Canonical verb used on the agent hot path.
    case canonical(MemoryVerb)
    /// Deprecated or operator-only alias that still routes to a verb.
    case compatibilityShim(MemoryVerb, alias: String, hotPath: Bool)
}

/// Parses caller capability strings into the locked verb surface.
public enum MemoryVerbSurface: Sendable {
    /// Canonical capability IDs agents should prefer.
    public static let canonicalIDs: [String] = MemoryVerb.allCases.map(\.rawValue)

    /// Legacy / convenience aliases accepted as shims — derived from the enum.
    public static let compatibilityAliases: [String: MemoryVerb] = {
        Dictionary(uniqueKeysWithValues: MemoryCompatibilityAlias.allCases.map { ($0.rawValue, $0.verb) })
    }()

    /// Aliases that must not be treated as the agent hot path (session dumps / journals).
    public static let offHotPathAliases: Set<String> = [
        MemoryCompatibilityAlias.memoryJournalDotted.rawValue,
        MemoryCompatibilityAlias.journalShort.rawValue,
        MemoryCompatibilityAlias.memorySessionDumpDotted.rawValue,
        MemoryCompatibilityAlias.sessionDumpUnderscore.rawValue,
        MemoryCompatibilityAlias.sessionDumpSpaced.rawValue,
    ]

    /// Resolve a raw capability or short verb string.
    public static func resolve(_ raw: String) -> MemoryVerbResolution? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed.lowercased()

        if let verb = MemoryVerb(rawValue: key) {
            return .canonical(verb)
        }
        if let verb = compatibilityAliases[key] {
            let hotPath = !offHotPathAliases.contains(key)
            return .compatibilityShim(verb, alias: key, hotPath: hotPath)
        }
        return nil
    }

    /// Whether the raw ID is a canonical hot-path verb.
    public static func isCanonicalHotPath(_ raw: String) -> Bool {
        guard case .canonical = resolve(raw) else { return false }
        return true
    }
}

/// Write kind assigned behind the curtain — never a client capability ID.
public enum CurtainWriteKind: String, Sendable, Codable, Equatable {
    case episodic
    case journal
    case sessionDump
    case inferAliasDeprecated
    case forgetTombstone
}

/// Maps shim aliases onto curtain write kinds for retain intake.
public enum CurtainWriteKindResolver: Sendable {
    /// Uses the verb parser's normalization and closed alias set without inferring kinds from substrings.
    /// Canonical, absent, and unsupported IDs keep the episodic default; this is not dispatch validation.
    public static func resolve(capabilityAlias: String?) -> CurtainWriteKind {
        guard let capabilityAlias,
            case let .compatibilityShim(_, normalizedAlias, _)? = MemoryVerbSurface.resolve(capabilityAlias),
            let alias = MemoryCompatibilityAlias(rawValue: normalizedAlias)
        else { return .episodic }

        switch alias {
        case .memoryJournalDotted, .journalShort:
            return .journal
        case .memorySessionDumpDotted, .sessionDumpUnderscore, .sessionDumpSpaced:
            return .sessionDump
        case .inferWrite, .inferShort:
            return .inferAliasDeprecated
        case .memoryRecallDotted, .recallShort, .memoryStoreDotted, .memoryStoreUnderscore,
            .storeShort, .retainShort, .memoryForgetDotted, .forgetShort,
            .memoryHealthDotted, .healthShort:
            return .episodic
        }
    }
}

/// Typed write semantics encoded using existing provenance and tags, not a new model field.
public struct MemoryClientWriteSemantics: Sendable, Equatable {
    public let kind: CurtainWriteKind
    public let provenance: String
    public let tags: [String]

    /// Validates the capability before invoking the existing kind resolver; unsupported IDs fail closed.
    public init?(capabilityID: String) {
        guard let resolution = MemoryVerbSurface.resolve(capabilityID) else { return nil }
        let normalized: String
        switch resolution {
        case .canonical(let verb):
            guard verb == .retain else { return nil }
            normalized = verb.rawValue
        case .compatibilityShim(let verb, let alias, _):
            guard verb == .retain else { return nil }
            normalized = alias
        }
        kind = CurtainWriteKindResolver.resolve(capabilityAlias: normalized)
        switch kind {
        case .journal:
            provenance = MemoryCompatibilityAlias.memoryJournalDotted.rawValue
            tags = ["journal"]
        case .sessionDump:
            provenance = MemoryCompatibilityAlias.memorySessionDumpDotted.rawValue
            tags = ["journal", "session-dump"]
        case .inferAliasDeprecated:
            provenance = MemoryCompatibilityAlias.inferWrite.rawValue
            tags = ["infer-write"]
        case .episodic:
            if normalized == MemoryVerb.retain.rawValue
                || normalized == MemoryCompatibilityAlias.retainShort.rawValue
            {
                provenance = MemoryVerb.retain.rawValue
                tags = [MemoryVerb.retain.rawValue]
            } else {
                provenance = MemoryCompatibilityAlias.memoryStoreDotted.rawValue
                tags = []
            }
        case .forgetTombstone:
            return nil
        }
    }
}

/// Immutable intake passed by real client dispatch and fixture recorders through the same seam.
public struct MemoryClientWrite: Sendable, Equatable {
    public let narrative: String
    public let project: String
    public let agent: String
    public let visibility: String
    public let semantics: MemoryClientWriteSemantics

    /// Captures the resolved kind and its existing-field encoding before asynchronous persistence.
    public init(
        narrative: String,
        project: String,
        agent: String,
        visibility: String,
        semantics: MemoryClientWriteSemantics
    ) {
        self.narrative = narrative
        self.project = project
        self.agent = agent
        self.visibility = visibility
        self.semantics = semantics
    }
}

/// Injected capability client; construction never opens a store or selects another default authority.
public struct MemoryClientSession: Sendable {
    public let store: @Sendable (MemoryClientWrite) async throws -> UUID
    public let recall: @Sendable (RecallQuery) async throws -> RecallResult

    /// Supplies deterministic dependencies or an app-owned installed capability adapter.
    public init(
        store: @escaping @Sendable (MemoryClientWrite) async throws -> UUID,
        recall: @escaping @Sendable (RecallQuery) async throws -> RecallResult
    ) {
        self.store = store
        self.recall = recall
    }

    /// Reuses the app's existing capture and retrieval actors; kind is encoded in persisted fields.
    public init(capture: CaptureService, retrieval: RetrievalService) {
        store = { request in
            try Task.checkCancellation()
            // No cancellation check after the acknowledged save: acceptance must not be negated.
            return try await capture.storeMemory(
                narrative: request.narrative,
                project: request.project,
                agent: request.agent,
                provenance: request.semantics.provenance,
                visibility: request.visibility,
                tags: request.semantics.tags
            )
        }
        recall = { query in
            try Task.checkCancellation()
            return try await retrieval.recallMemory(query)
        }
    }
}

/// Finite client-facing recall stage vocabulary; implementation diagnostics never cross this boundary.
public enum MemoryClientStageStatus: Sendable, Equatable {
    case completed
    case skipped(RecallStageSkipReason)
    case degraded

    /// Unknown legacy evidence is incomplete, never upgraded to a healthy completed search.
    public init(_ status: RecallStageStatus) {
        switch status {
        case .completed: self = .completed
        case .skipped(let reason): self = .skipped(reason)
        case .degraded, .unreported: self = .degraded
        }
    }

    /// Stable provider-free status label for presentation and payload-free telemetry.
    public var label: String {
        switch self {
        case .completed: return "completed"
        case .skipped: return "skipped"
        case .degraded: return "degraded"
        }
    }
}

/// Status for both optional sources, retained independently of hit count in each client model.
public struct MemoryClientRecallStatus: Sendable, Equatable {
    public let vault: MemoryClientStageStatus
    public let semantic: MemoryClientStageStatus

    /// Uses typed evidence only; legacy free-form degradation strings are deliberately ignored.
    public init(result: RecallResult) {
        vault = MemoryClientStageStatus(result.vaultStatus)
        semantic = MemoryClientStageStatus(result.semanticStatus)
    }

    /// Indicates partial recall even when the hot source returned useful results.
    public var isDegraded: Bool { vault == .degraded || semantic == .degraded }

    /// Deliberate skips stay visible and are not described as completed searches.
    public var summary: String {
        "Vault: \(vault.label). Semantic: \(semantic.label)."
    }

    /// Zero-hit copy distinguishes healthy no-match from an unavailable or deliberately skipped source.
    public var emptyMessage: String {
        if isDegraded { return "Memory search incomplete. \(summary)" }
        if case .skipped = vault { return "No matches in searched sources. \(summary)" }
        if case .skipped = semantic { return "No matches in searched sources. \(summary)" }
        return "No memories matched. \(summary)"
    }
}

/// A resolved leading capability and its unmodified argument, shared by Home and HUD dispatchers.
public struct MemoryClientCommand: Sendable, Equatable {
    public let verb: MemoryVerb
    public let capabilityID: String
    public let argument: String

    /// Matches the longest known ID at a whitespace boundary, including the historical compact dump spelling.
    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 65_536 else { return nil }
        let lower = trimmed.lowercased()
        let candidates = (MemoryVerbSurface.canonicalIDs
            + MemoryCompatibilityAlias.allCases.map(\.rawValue) + ["sessiondump"])
            .sorted { lhs, rhs in lhs.count == rhs.count ? lhs < rhs : lhs.count > rhs.count }
        guard let matched = candidates.first(where: { candidate in
            guard lower.hasPrefix(candidate) else { return false }
            return lower.count == candidate.count
                || lower.dropFirst(candidate.count).first?.isWhitespace == true
        }) else { return nil }
        let identifier = matched == "sessiondump"
            ? MemoryCompatibilityAlias.sessionDumpSpaced.rawValue : matched
        guard let resolution = MemoryVerbSurface.resolve(identifier) else { return nil }
        switch resolution {
        case .canonical(let verb): self.verb = verb
        case .compatibilityShim(let verb, _, _): self.verb = verb
        }
        capabilityID = identifier
        argument = String(trimmed.dropFirst(matched.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Finite capability failures for adapters; cancellation remains `CancellationError`, never an unavailable receipt.
public enum MemoryClientFailure: Error, Sendable, Equatable {
    case notReady
    case invalidRequest
    case unavailable
}
