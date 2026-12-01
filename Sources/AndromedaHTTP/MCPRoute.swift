import AndromedaTools
import Foundation
import HTTPTypes
import Hummingbird

/// Bearer-token gate for one endpoint authority. Possession of a shared token
/// does not distinguish agents; memory identity is configured at composition.
public struct MCPBearerAuth: Sendable {
    public let token: String

    /// Preserves the existing bearer format without deriving any identity from caller arguments.
    public init(token: String) {
        self.token = token
    }

    /// Rejects an absent configured credential before dispatching any capability.
    func isAuthorized(_ request: Request) -> Bool {
        guard !token.isEmpty else { return false }
        return request.headers[.authorization] == "Bearer \(token)"
    }
}

/// MCP (Model Context Protocol) server endpoint — streamable-HTTP flavor:
/// JSON-RPC 2.0 over POST /mcp. This is the single door VM agents use; their
/// MCP config contains only this URL and a bearer token, never upstream keys.
public struct MCPRoute: Sendable {
    public static let protocolVersion = "2025-03-26"

    private let broker: any MCPToolServing
    private let auth: MCPBearerAuth
    private let serverName: String
    private let serverVersion: String

    /// Injects the authenticated capability router; memory authority remains server configured.
    public init(
        broker: any MCPToolServing,
        auth: MCPBearerAuth,
        serverName: String = "andromeda",
        serverVersion: String
    ) {
        self.broker = broker
        self.auth = auth
        self.serverName = serverName
        self.serverVersion = serverVersion
    }

    /// Authenticates before collecting a bounded body and never returns decoding/backend diagnostic text.
    public func register(on router: Router<BasicRequestContext>) {
        let broker = self.broker
        let auth = self.auth
        let serverName = self.serverName
        let serverVersion = self.serverVersion

        router.post("/mcp") { request, _ -> Response in
            guard auth.isAuthorized(request) else {
                return Self.unauthorized()
            }

            let data: Data
            do {
                try Task.checkCancellation()
                let body = try await request.body.collect(upTo: 4 * 1024 * 1024)
                data = Data(body.readableBytesView)
            } catch is CancellationError {
                return Self.rpcResponse(.failure(id: .null, code: -32603, message: "Request cancelled"))
            } catch {
                return Self.rpcResponse(.failure(id: .null, code: -32600, message: "Request body unavailable or too large"))
            }

            switch Self.decodePayload(data) {
            case let .success(payload):
                return await Self.dispatch(
                    payload,
                    broker: broker,
                    serverName: serverName,
                    serverVersion: serverVersion
                )
            case .parse:
                return Self.rpcResponse(
                    JSONRPCMessage.failure(id: .null, code: -32700, message: "Parse error")
                )
            case let .invalid(evidence, id):
                return Self.rpcResponse(
                    JSONRPCMessage.failure(
                        id: id,
                        code: -32600,
                        message: "Invalid request: \(evidence.rawValue)"
                    )
                )
            }
        }
    }

    /// Distinguishes syntax from envelope failure while exposing only finite diagnostic evidence.
    /// A legal request ID is echoed for protocol correlation, never included in diagnostic prose.
    private static func decodePayload(_ data: Data) -> PayloadDecode {
        // This syntax-only probe intentionally classifies any JSON parser failure identically;
        // it is not optional-field decoding and no diagnostic is rendered externally.
        guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else {
            return .parse
        }
        do {
            return .success(try JSONDecoder().decode(MCPPayload.self, from: data))
        } catch let error as DecodingError {
            return .invalid(error.brief, id: Self.salvageID(from: data))
        } catch {
            return .invalid(.invalidEnvelope, id: Self.salvageID(from: data))
        }
    }

    /// Lenient second pass after an envelope decode failure: only spec-legal
    /// ids (number or string) are echoed; null, absent, or non-scalar ids
    /// leave the reply `id`-less (`.null`), as do non-object frames (a batch
    /// has no single detectable id).
    private static func salvageID(from data: Data) -> JSONValue {
        struct Salvage: Decodable {
            let id: JSONValue?

            private enum CodingKeys: String, CodingKey { case id }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let number = try? container.decode(Double.self, forKey: .id) {
                    id = .number(number)
                } else if let string = try? container.decode(String.self, forKey: .id) {
                    id = .string(string)
                } else {
                    id = nil
                }
            }
        }
        guard let salvage = try? JSONDecoder().decode(Salvage.self, from: data) else {
            return .null
        }
        return salvage.id ?? .null
    }

    /// Limits batch work and stops scheduling capabilities when the request task is cancelled.
    private static func dispatch(
        _ payload: MCPPayload,
        broker: any MCPToolServing,
        serverName: String,
        serverVersion: String
    ) async -> Response {
            switch payload {
            case let .single(envelope):
                if envelope.id == nil {
                    // Pure notification (e.g. notifications/initialized): accept, no reply.
                    return Response(status: .accepted)
                }
                let message = await Self.handle(envelope, broker: broker, serverName: serverName, serverVersion: serverVersion)
                return Self.rpcResponse(message)
            case let .batch(envelopes):
                guard !envelopes.isEmpty, envelopes.count <= 32 else {
                    return Self.rpcResponse(.failure(id: .null, code: -32600, message: "Invalid batch size"))
                }
                let withIDs = envelopes.filter { $0.id != nil }
                if withIDs.isEmpty {
                    return Response(status: .accepted)
                }
                var messages: [JSONRPCMessage] = []
                for envelope in withIDs {
                    messages.append(await Self.handle(envelope, broker: broker, serverName: serverName, serverVersion: serverVersion))
                }
                return Self.rpcBatchResponse(messages)
            }
    }

    // MARK: - Method handling

    /// Routes authenticated MCP methods without reflecting unknown method/tool names or invalid values.
    private static func handle(
        _ envelope: JSONRPCEnvelope,
        broker: any MCPToolServing,
        serverName: String,
        serverVersion: String
    ) async -> JSONRPCMessage {
        let id = envelope.id.flatMap { $0 } ?? JSONValue.null
        guard !Task.isCancelled else {
            return .failure(id: id, code: -32603, message: "Request cancelled")
        }
        switch envelope.method {
        case "initialize":
            // We answer with the newest version we support; clients that
            // requested an older compatible version accept this per spec.
            return .success(id: id, result: .object([
                "protocolVersion": .string(protocolVersion),
                "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
                "serverInfo": .object([
                    "name": .string(serverName),
                    "version": .string(serverVersion),
                ]),
            ]))
        case "ping":
            return .success(id: id, result: .object([:]))
        case "tools/list":
            let tools = await broker.listTools().map { tool -> JSONValue in
                .object([
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "inputSchema": tool.inputSchema,
                ])
            }
            return .success(id: id, result: .object(["tools": .array(tools)]))
        case "tools/call":
            guard let params = envelope.params?.objectValue,
                  let name = params["name"]?.stringValue, !name.isEmpty, name.utf8.count <= 128
            else {
                return .failure(id: id, code: -32602, message: "Invalid params: 'name' is required.")
            }
            if let rawArguments = params["arguments"], rawArguments.objectValue == nil {
                return .failure(id: id, code: -32602, message: "Invalid params: arguments must be an object")
            }
            let knownTools = await broker.listTools()
            guard knownTools.contains(where: { $0.name == name }) || name == MemoryMCPToolServer.inferWriteTool else {
                return .failure(id: id, code: -32602, message: "Unknown capability")
            }
            let arguments = params["arguments"]?.objectValue ?? [:]
            let result = await broker.callTool(name: name, arguments: arguments)
            return .success(id: id, result: .object([
                "content": .array(result.content.map { content in
                    .object(["type": .string(content.type), "text": .string(content.text)])
                }),
                "isError": .bool(result.isError),
            ]))
        default:
            if envelope.method.hasPrefix("notifications/") {
                // Notifications with an id are unusual but legal to answer.
                return .success(id: id, result: .object([:]))
            }
            return .failure(id: id, code: -32601, message: "Method not found")
        }
    }

    // MARK: - Responses

    /// Encodes one JSON-RPC reply with the existing transport status contract.
    private static func rpcResponse(_ message: JSONRPCMessage) -> Response {
        encode(message, status: .ok)
    }

    /// Encodes a bounded batch of JSON-RPC replies.
    private static func rpcBatchResponse(_ messages: [JSONRPCMessage]) -> Response {
        encode(messages, status: .ok)
    }

    /// Returns fixed authentication evidence without inspecting the request payload.
    private static func unauthorized() -> Response {
        encode(["error": "unauthorized: valid bearer token required"], status: .unauthorized)
    }

    /// Uses Codable and a fixed empty-object fallback; encoder diagnostics never cross the wire.
    private static func encode(_ value: some Encodable, status: HTTPResponse.Status) -> Response {
        let data = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        var headers = HTTPFields()
        headers[.contentType] = "application/json"
        return Response(status: status, headers: headers, body: .init(byteBuffer: .init(data: data)))
    }
}

// MARK: - JSON-RPC wire types

private enum PayloadDecode {
    case success(MCPPayload)
    case parse
    case invalid(EnvelopeFailure, id: JSONValue)
}

/// Deliberately excludes arbitrary coding paths, debug descriptions and malformed input values.
private enum EnvelopeFailure: String {
    case missingMethod = "missing method"
    case invalidEnvelope = "invalid envelope"
}

private extension DecodingError {
    /// Returns finite schema evidence only; even dataCorrupted diagnostics can contain caller payloads.
    var brief: EnvelopeFailure {
        switch self {
        case .keyNotFound(let key, _) where key.stringValue == "method": return .missingMethod
        default: return .invalidEnvelope
        }
    }
}

private enum MCPPayload: Decodable {
    case single(JSONRPCEnvelope)
    case batch([JSONRPCEnvelope])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let batch = try? container.decode([JSONRPCEnvelope].self) {
            self = .batch(batch)
        } else {
            self = .single(try container.decode(JSONRPCEnvelope.self))
        }
    }
}

private struct JSONRPCEnvelope: Decodable {
    let id: JSONValue??
    let method: String
    let params: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case id, method, params
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Distinguish "no id field" (notification) from explicit null id.
        if container.contains(.id) {
            id = try container.decode(JSONValue.self, forKey: .id)
        } else {
            id = nil
        }
        method = try container.decode(String.self, forKey: .method)
        params = try container.decodeIfPresent(JSONValue.self, forKey: .params)
    }
}

private enum JSONRPCMessage: Encodable {
    case success(id: JSONValue, result: JSONValue)
    case failure(id: JSONValue, code: Int, message: String)

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("2.0", forKey: .jsonrpc)
        switch self {
        case let .success(id, result):
            try container.encode(id, forKey: .id)
            try container.encode(result, forKey: .result)
        case let .failure(id, code, message):
            try container.encode(id, forKey: .id)
            try container.encode(RPCErrorBody(code: code, message: message), forKey: .error)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc, id, result, error
    }

    private struct RPCErrorBody: Encodable {
        let code: Int
        let message: String
    }
}
