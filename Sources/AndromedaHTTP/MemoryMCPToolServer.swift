import AndromedaDomain
import AndromedaMemory
import AndromedaTools
import Foundation

/// Provider-neutral memory capabilities. Authentication is enforced by MCPRoute;
/// this server additionally requires a trusted configured endpoint authority.
public actor MemoryMCPToolServer: MCPToolServing {
    public static let storeTool = "memory.store"
    public static let recallTool = "memory.recall"
    public static let journalTool = "memory.journal"
    public static let sessionDumpTool = "memory.session_dump"
    public static let inferWriteTool = "infer.write"

    /// Legacy product identifier retained for source compatibility, never an implicit authority grant.
    public static let sharedProjectID = ProjectID(
        rawValue: UUID(uuidString: "a11d0000-1111-4000-8000-000000000001")!
    )

    private static let maxRecallLimit = 100
    private let runtime: MemoryRuntime
    private let principal: MemoryCapabilityPrincipal?

    /// Missing principal deliberately fails closed while leaving unrelated MCP tools usable.
    public init(runtime: MemoryRuntime, principal: MemoryCapabilityPrincipal? = nil) {
        self.runtime = runtime
        self.principal = principal
    }

    /// Advertises real write/recall dispatch; the deprecated infer alias is accepted but not promoted.
    public func listTools() -> [ToolDefinition] {
        [Self.writeDefinition(.episodic), Self.writeDefinition(.journal),
         Self.writeDefinition(.sessionDump), Self.recallDefinition]
    }

    /// Includes the hidden compatibility alias so composition does not depend on menu advertisement.
    public nonisolated static func supports(_ name: String) -> Bool {
        name == recallTool || WriteKind(capability: name) != nil
    }

    /// Validates finite inputs and invokes the append-first runtime without reflecting raw diagnostics.
    public func callTool(name: String, arguments: [String: JSONValue]) async -> ToolCallResult {
        do {
            guard Self.supports(name) else { throw MemoryCapabilityFailure.unknownCapability }
            try Task.checkCancellation()
            guard let principal else { throw MemoryCapabilityFailure.authorityUnavailable }
            try principal.authorizeAttribution(try Self.optionalString("agent_id", in: arguments, maxBytes: 128))
            if let writeKind = WriteKind(capability: name) {
                return try await store(arguments, principal: principal, writeKind: writeKind)
            }
            return try await recall(arguments, principal: principal)
        } catch {
            return ToolCallResult(text: MemoryCapabilityFailure.classify(error).rawValue, isError: true)
        }
    }

    /// Persists dispatch-selected kind/provenance in existing metadata fields, never caller-selected attribution.
    private func store(
        _ arguments: [String: JSONValue],
        principal: MemoryCapabilityPrincipal,
        writeKind: WriteKind
    ) async throws -> ToolCallResult {
        try Self.validateKeys(arguments, allowed: ["content", "agent_id", "idempotency_key", "kind", "privacy", "tags"])
        let content = try Self.requiredString("content", in: arguments, maxBytes: 262_144)
        let privacy = try Self.privacy("privacy", in: arguments)
        let callerKey = try Self.optionalString("idempotency_key", in: arguments, maxBytes: 512)
        if let callerKey, callerKey.isEmpty { throw MemoryCapabilityFailure.invalidArguments }
        let semanticKind = try Self.optionalString("kind", in: arguments, maxBytes: 64)
        let tags = try Self.tags(in: arguments) + writeKind.tags
        let response = try await runtime.remember(RememberIntent(
            scope: principal.writeScope,
            source: .init(subsystem: "mcp", actor: principal.authorityID, label: writeKind.capability),
            content: content,
            kind: MemoryKind(rawValue: semanticKind ?? "note") ?? .note,
            privacyLevel: privacy,
            tags: tags,
            metadata: [
                "write_kind": writeKind.rawValue,
                "provenance": writeKind.capability,
                "capability": writeKind.capability,
            ],
            idempotencyKey: Self.namespacedIdempotencyKey(
                principal: principal, writeKind: writeKind, callerKey: callerKey
            )
        ))
        // No post-commit cancellation check: an acknowledged append must not be relabeled as cancelled.
        return try Self.encoded(response)
    }

    /// Defaults absent/unknown ceilings to private and derives all scope from the configured principal.
    private func recall(
        _ arguments: [String: JSONValue], principal: MemoryCapabilityPrincipal
    ) async throws -> ToolCallResult {
        try Self.validateKeys(arguments, allowed: ["query", "purpose", "agent_id", "limit", "privacy_ceiling"])
        let ceiling = try Self.privacy("privacy_ceiling", in: arguments)
        let response = try await runtime.recall(RecallRequest(
            query: try Self.requiredString("query", in: arguments, maxBytes: 8_192),
            purpose: try Self.optionalString("purpose", in: arguments, maxBytes: 512),
            scope: principal.recallScope(ceiling: ceiling),
            privacyCeiling: ceiling,
            resultLimit: try Self.positiveLimit(arguments["limit"])
        ))
        return try Self.encoded(response)
    }

    /// Preserves the legacy store prefix for safe conflict admission while binding its identity component
    /// to trusted authority. A scope/provenance change conflicts rather than silently duplicating an old key.
    private static func namespacedIdempotencyKey(
        principal: MemoryCapabilityPrincipal, writeKind: WriteKind, callerKey: String?
    ) -> IdempotencyKey {
        IdempotencyKey(rawValue: "\(writeKind.idempotencyNamespace):\(principal.authorityID):\(callerKey ?? UUID().uuidString)")
    }

    /// Missing/unknown wire privacy is private; a structured value is invalid rather than silently trusted.
    private static func privacy(_ key: String, in arguments: [String: JSONValue]) throws -> PrivacyLevel {
        let value = try optionalString(key, in: arguments, maxBytes: 64)
        return PrivacyLevel(rawValue: value ?? "private") ?? .private
    }

    /// Rejects nonnumeric, fractional, nonfinite and excessive limits before conversion to Int.
    private static func positiveLimit(_ value: JSONValue?) throws -> Int {
        guard let value else { return 5 }
        guard let raw = value.numberValue, raw.isFinite, raw >= 1,
              raw <= Double(maxRecallLimit), raw.rounded(.towardZero) == raw
        else { throw MemoryCapabilityFailure.invalidArguments }
        return Int(raw)
    }

    /// Validates optional strings with fixed byte budgets before persistence or scope checks.
    private static func optionalString(
        _ key: String, in arguments: [String: JSONValue], maxBytes: Int
    ) throws -> String? {
        guard let raw = arguments[key] else { return nil }
        guard let value = raw.stringValue, value.utf8.count <= maxBytes else {
            throw MemoryCapabilityFailure.invalidArguments
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Rejects absent/blank required strings with a finite, payload-free error code.
    private static func requiredString(
        _ key: String, in arguments: [String: JSONValue], maxBytes: Int
    ) throws -> String {
        guard let value = try optionalString(key, in: arguments, maxBytes: maxBytes), !value.isEmpty else {
            throw MemoryCapabilityFailure.invalidArguments
        }
        return value
    }

    /// Rejects malformed or excessive tags instead of dropping values and accepting a partial intent.
    private static func tags(in arguments: [String: JSONValue]) throws -> [String] {
        guard let raw = arguments["tags"] else { return [] }
        guard let values = raw.arrayValue, values.count <= 64 else { throw MemoryCapabilityFailure.invalidArguments }
        return try values.map { value in
            guard let tag = value.stringValue, tag.utf8.count <= 256 else {
                throw MemoryCapabilityFailure.invalidArguments
            }
            return tag
        }
    }

    /// Forbids raw scope/source/metadata smuggling; dispatch owns canonical identity and provenance.
    private static func validateKeys(_ arguments: [String: JSONValue], allowed: Set<String>) throws {
        guard arguments.keys.allSatisfy({ allowed.contains($0) }) else {
            throw MemoryCapabilityFailure.invalidArguments
        }
    }

    /// Uses Codable and a fixed wire-byte budget; encoding/output failures remain finite at the outer boundary.
    /// The runtime owns historical record loading; this guard limits transport, not its internal store scan.
    private static func encoded(_ value: some Encodable) throws -> ToolCallResult {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 4 * 1024 * 1024 else { throw MemoryCapabilityFailure.responseTooLarge }
        return ToolCallResult(text: String(decoding: data, as: UTF8.self))
    }

    /// Mirrors the seeded CurtainWriteKind raw vocabulary without adding a dependency on a different package.
    private enum WriteKind: String, Sendable {
        case episodic
        case journal
        case sessionDump
        case inferAliasDeprecated

        /// Resolves only the explicitly supported MCP dispatch names, not substrings or arbitrary aliases.
        init?(capability: String) {
            switch capability {
            case MemoryMCPToolServer.storeTool: self = .episodic
            case MemoryMCPToolServer.journalTool: self = .journal
            case MemoryMCPToolServer.sessionDumpTool: self = .sessionDump
            case MemoryMCPToolServer.inferWriteTool: self = .inferAliasDeprecated
            default: return nil
            }
        }

        /// Keeps the original ingress capability as canonical provenance, including the deprecated alias.
        var capability: String {
            switch self {
            case .episodic: MemoryMCPToolServer.storeTool
            case .journal: MemoryMCPToolServer.journalTool
            case .sessionDump: MemoryMCPToolServer.sessionDumpTool
            case .inferAliasDeprecated: MemoryMCPToolServer.inferWriteTool
            }
        }

        /// Retains existing store keys, with explicit independent namespaces for newly implemented aliases.
        var idempotencyNamespace: String {
            switch self {
            case .episodic: "mcp.memory.store"
            case .journal: "mcp.memory.journal"
            case .sessionDump: "mcp.memory.sessionDump"
            case .inferAliasDeprecated: "mcp.memory.inferAliasDeprecated"
            }
        }

        /// Adds compatibility tags while preserving the distinct, case-sensitive write_kind metadata value.
        var tags: [String] {
            switch self {
            case .episodic: []
            case .journal: ["journal"]
            case .sessionDump: ["session-dump"]
            case .inferAliasDeprecated: ["infer-write"]
            }
        }
    }

    /// Defines real memory writes with default-private semantics and optional legacy identity assertion.
    private static func writeDefinition(_ kind: WriteKind) -> ToolDefinition {
        ToolDefinition(name: kind.capability, description: "Store memory for the configured endpoint authority. Missing or unknown privacy is private.", inputSchema: .object([
            "type": .string("object"), "properties": .object([
                "content": .object(["type": .string("string")]), "agent_id": .object(["type": .string("string")]),
                "idempotency_key": .object(["type": .string("string")]), "kind": .object(["type": .string("string")]),
                "privacy": .object(["type": .string("string")]),
                "tags": .object(["type": .string("array"), "items": .object(["type": .string("string")])]),
            ]), "required": .array([.string("content")]), "additionalProperties": .bool(false),
        ]))
    }

    private static let recallDefinition = ToolDefinition(name: recallTool, description: "Recall memory within the configured authority. Missing or unknown privacy ceiling is private.", inputSchema: .object([
        "type": .string("object"), "properties": .object([
            "query": .object(["type": .string("string")]), "purpose": .object(["type": .string("string")]),
            "agent_id": .object(["type": .string("string")]),
            "limit": .object(["type": .string("number")]), "privacy_ceiling": .object(["type": .string("string")]),
        ]), "required": .array([.string("query")]), "additionalProperties": .bool(false),
    ]))
}
