import AndromedaDomain
import AndromedaMemory
import AndromedaTools
import Foundation

/// One configured endpoint authority, not an identity selected from tool arguments.
/// Every holder of the endpoint credential acts as this same principal. Independent
/// private authorities require separately authenticated doors and distinct sessions.
public struct MemoryCapabilityPrincipal: Sendable, Equatable {
    public let authorityID: String
    public let projectID: ProjectID
    public let privateSessionID: SessionID

    /// Accepts only a bounded opaque authority label; scope identifiers come from trusted composition.
    public init(authorityID: String, projectID: ProjectID, privateSessionID: SessionID) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")
        guard !authorityID.isEmpty, authorityID.utf8.count <= 128,
              authorityID.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { throw MemoryCapabilityFailure.invalidPrincipal }
        self.authorityID = authorityID
        self.projectID = projectID
        self.privateSessionID = privateSessionID
    }

    /// Always attaches ownership before classification can raise a shared write to private/internal.
    public var writeScope: EventScope {
        EventScope(projectID: projectID, sessionID: privateSessionID)
    }

    /// Shared ceilings use the configured project; private/internal ceilings additionally bind ownership.
    public func recallScope(ceiling: PrivacyLevel) -> EventScope {
        ceiling >= .private ? writeScope : EventScope(projectID: projectID)
    }

    /// Legacy agent_id is an optional identity assertion, never a selector or delegation mechanism.
    public func authorizeAttribution(_ assertedIdentity: String?) throws {
        guard let assertedIdentity else { return }
        guard assertedIdentity == authorityID else { throw MemoryCapabilityFailure.attributionDenied }
    }
}

/// Closed, payload-free diagnostics for ingress responses and server telemetry.
/// Associated backend strings, caller keys, decoding contexts and paths are deliberately discarded.
public enum MemoryCapabilityFailure: String, Error, Sendable, Codable, LocalizedError {
    case invalidPrincipal = "invalid_principal"
    case authorityUnavailable = "memory_authority_unavailable"
    case attributionDenied = "memory_attribution_denied"
    case invalidArguments = "invalid_memory_arguments"
    case invalidContent = "invalid_memory_content"
    case invalidQuery = "invalid_memory_query"
    case idempotencyConflict = "memory_idempotency_conflict"
    case unavailable = "memory_unavailable"
    case responseTooLarge = "memory_response_too_large"
    case cancelled = "memory_cancelled"
    case unknownCapability = "unknown_memory_capability"

    /// Emits only a member of the finite diagnostic vocabulary.
    public var errorDescription: String? { rawValue }

    /// Classifies a failure without rendering arbitrary Error/LocalizedError payloads.
    public static func classify(_ error: any Error) -> Self {
        if error is CancellationError { return .cancelled }
        if let failure = error as? Self { return failure }
        if error is MemoryRecallValidationError { return .invalidArguments }
        guard let runtimeError = error as? AndromedaRuntimeError else { return .unavailable }
        switch runtimeError {
        case .invalidMemoryContent: return .invalidContent
        case .invalidRecallQuery: return .invalidQuery
        case .duplicateIdempotencyConflict: return .idempotencyConflict
        case .invalidRuntimeRequest: return .invalidArguments
        case .invalidEventSource, .unsupportedSchemaVersion, .journalCorrupted,
             .journalIOFailed, .operationalStoreFailed:
            return .unavailable
        }
    }
}

/// Keeps the deprecated, unadvertised memory alias callable through real composite dispatch.
/// Other capabilities remain owned by their existing providers, including when memory is unavailable.
public struct MemoryCapabilityToolRouter: MCPToolServing {
    private let memory: MemoryMCPToolServer
    private let otherTools: any MCPToolServing

    /// Injects the single memory authority and the independently configured non-memory broker.
    public init(memory: MemoryMCPToolServer, otherTools: any MCPToolServing) {
        self.memory = memory
        self.otherTools = otherTools
    }

    /// Advertises supported memory tools without promoting infer.write as inference or a new menu entry.
    public func listTools() async -> [ToolDefinition] {
        let memoryTools = await memory.listTools()
        return memoryTools + (await otherTools.listTools()).filter { !Self.isMemoryName($0.name) }
    }

    /// Routes the closed memory family first so a fallback cannot accidentally reintroduce unsafe ingress.
    public func callTool(name: String, arguments: [String: JSONValue]) async -> ToolCallResult {
        if MemoryMCPToolServer.supports(name) {
            return await memory.callTool(name: name, arguments: arguments)
        }
        if Self.isMemoryName(name) {
            return ToolCallResult(text: MemoryCapabilityFailure.unknownCapability.rawValue, isError: true)
        }
        return await otherTools.callTool(name: name, arguments: arguments)
    }

    /// Reserves memory namespaces so an unrelated provider cannot bypass principal enforcement.
    private static func isMemoryName(_ name: String) -> Bool {
        name.hasPrefix("memory.") || name.hasPrefix("memory_") || name == MemoryMCPToolServer.inferWriteTool
    }
}
