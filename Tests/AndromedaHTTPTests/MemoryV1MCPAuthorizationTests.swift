import AndromedaHTTP
import AndromedaMemory
import AndromedaTools
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdTesting
import NIOCore
import Testing

@Suite("AndromedaHTTP.MemoryV1MCPAuthorization")
struct MemoryV1MCPAuthorizationTests {
    private static let token = "synthetic-endpoint-credential"

    /// Authentication precedes parsing, memory classification and all provider work. Neither a valid
    /// forged memory payload nor a malformed payload with a synthetic marker may bypass the bearer gate.
    @Test("missing or incorrect bearer cannot dispatch memory or unrelated tools")
    func bearerRequiredBeforeDispatch() async throws {
        let fixture = try MemoryAuthFixture()
        let other = MemoryAuthOtherTools()
        let app = Self.app(fixture: fixture, other: other, principal: try MemoryAuthFixture.principal("fixture-a"))
        try await app.test(.router) { client in
            for authorization in ["", "Bearer wrong-fixture"] {
                try await client.execute(
                    uri: "/mcp", method: .post,
                    headers: [.contentType: "application/json", .authorization: authorization],
                    body: ByteBuffer(string: "{malformed-\(MemoryAuthFixture.marker)")
                ) { response in
                    #expect(response.status == .unauthorized)
                    #expect(!String(buffer: response.body).contains(MemoryAuthFixture.marker))
                }
            }
        }
        #expect(await other.calls == 0)
        #expect(await fixture.store.recordCount() == 0)
    }

    /// The new principal prerequisite is memory-specific. A bearer-only legacy configuration keeps
    /// unrelated curated tools working while memory returns an observable fail-closed status.
    @Test("missing memory principal leaves unrelated MCP tools usable")
    func missingPrincipalDoesNotBreakOtherTools() async throws {
        let fixture = try MemoryAuthFixture()
        let other = MemoryAuthOtherTools()
        try await Self.app(fixture: fixture, other: other, principal: nil).test(.router) { client in
            try await client.execute(
                uri: "/mcp", method: .post, headers: Self.headers,
                body: Self.call("memory.store", arguments: ["agent_id": .string("fixture-a"), "content": .string("fixture")])
            ) { response in
                let reply = try Self.reply(response.body)
                #expect(reply.result?.isError == true)
                #expect(reply.result?.content.first?.text == "memory_authority_unavailable")
            }
            try await client.execute(
                uri: "/mcp", method: .post, headers: Self.headers, body: Self.call("fixture.echo")
            ) { response in
                let reply = try Self.reply(response.body)
                #expect(reply.result?.isError == false)
                #expect(reply.result?.content.first?.text == "fixture-ok")
            }
        }
        #expect(await other.calls == 1)
        #expect(await fixture.store.recordCount() == 0)
    }

    /// Exercises each supported write name through HTTP -> MCPRoute -> production memory router ->
    /// canonical runtime. infer.write is a hidden episodic compatibility alias, not an inference tool.
    @Test(arguments: ["memory.store", "memory.journal", "memory.session_dump", "infer.write"])
    func actualMCPDispatchPreservesAlias(capability: String) async throws {
        let fixture = try MemoryAuthFixture()
        let principal = try MemoryAuthFixture.principal("fixture-a")
        let app = Self.app(fixture: fixture, other: MemoryAuthOtherTools(), principal: principal)
        try await app.test(.router) { client in
            try await client.execute(
                uri: "/mcp", method: .post, headers: Self.headers,
                body: Self.call(capability, arguments: ["content": .string("HTTP dispatch fixture."), "idempotency_key": .string("wire-key")])
            ) { response in
                #expect(response.status == .ok)
                let result = try #require(Self.reply(response.body).result)
                #expect(!result.isError)
                _ = try MemoryAuthFixture.decode(MemoryRememberResponse.self, result)
            }
            try await client.execute(
                uri: "/mcp", method: .post, headers: Self.headers,
                body: Self.call("memory.recall", arguments: ["query": .string("HTTP dispatch fixture"), "agent_id": .string("fixture-b")])
            ) { response in
                let result = try #require(Self.reply(response.body).result)
                #expect(result.isError)
                #expect(result.content.first?.text == "memory_attribution_denied")
            }
        }
        let record = try #require(await fixture.store.fetchAll().first)
        #expect(record.source.actor == principal.authorityID)
        #expect(record.scope == principal.writeScope)
        #expect(record.metadata["provenance"] == capability)
        #expect(record.privacyLevel == .private)
    }

    /// Tests finite errors at the actual wire boundary, with no synthetic marker placed in id (a legal
    /// correlation ID must still be echoed by JSON-RPC). Malformed type, unknown method/tool and a real
    /// runtime read failure must not leak their caller/backend descriptions.
    @Test("wire errors never render synthetic diagnostic markers")
    func finiteWireErrorsDiscardMarkers() async throws {
        let fixture = try MemoryAuthFixture(failReads: true)
        let app = Self.app(fixture: fixture, other: MemoryAuthOtherTools(), principal: try MemoryAuthFixture.principal("fixture-a"))
        let malformed = ByteBuffer(string: #"{"id":7,"method":{"SYNTHETIC-DIAGNOSTIC-MARKER/fixture-value":true}}"#)
        let unknownMethod = ByteBuffer(data: try JSONEncoder().encode(MethodRequest(id: 7, method: MemoryAuthFixture.marker)))
        let unknownTool = try Self.call(MemoryAuthFixture.marker)
        let failingRead = try Self.call("memory.recall", arguments: ["query": .string("fixture")])
        try await app.test(.router) { client in
            for body in [malformed, unknownMethod, unknownTool, failingRead] {
                try await client.execute(uri: "/mcp", method: .post, headers: Self.headers, body: body) { response in
                    #expect(response.status == .ok)
                    let text = String(buffer: response.body)
                    #expect(!text.contains(MemoryAuthFixture.marker))
                    #expect(!text.contains("NSCocoaError"))
                    #expect(!text.contains("localizedDescription"))
                    let reply = try Self.reply(response.body)
                    #expect(reply.error != nil || reply.result?.isError == true)
                }
            }
        }
    }

    /// Oversized batches and malformed tool-argument shapes must stop before the first provider call.
    /// The bounded fixed-size array tests dispatch admission, not concurrency or an installed endpoint.
    @Test("batch and argument budgets reject before provider work")
    func batchAndArgumentBounds() async throws {
        let fixture = try MemoryAuthFixture()
        let other = MemoryAuthOtherTools()
        let app = Self.app(fixture: fixture, other: other, principal: try MemoryAuthFixture.principal("fixture-a"))
        let batch = Array(repeating: ToolRequest(id: 7, method: "tools/call", params: .init(name: "fixture.echo", arguments: [:])), count: 33)
        let malformedArguments = ByteBuffer(string: #"{"id":7,"method":"tools/call","params":{"name":"fixture.echo","arguments":"bad"}}"#)
        try await app.test(.router) { client in
            try await client.execute(
                uri: "/mcp", method: .post, headers: Self.headers,
                body: ByteBuffer(data: try JSONEncoder().encode(batch))
            ) { response in
                let reply = try Self.reply(response.body)
                #expect(reply.error?.message == "Invalid batch size")
            }
            try await client.execute(uri: "/mcp", method: .post, headers: Self.headers, body: malformedArguments) { response in
                let reply = try Self.reply(response.body)
                #expect(reply.error?.code == -32602)
            }
        }
        #expect(await other.calls == 0)
    }

    /// Supplies transport auth only; this fixture credential conveys exactly the one configured authority.
    private static var headers: HTTPFields {
        [.contentType: "application/json", .authorization: "Bearer \(token)"]
    }

    /// Constructs only a router-backed test application: no service, listener, default store or upstream access.
    private static func app(
        fixture: MemoryAuthFixture, other: MemoryAuthOtherTools, principal: MemoryCapabilityPrincipal?
    ) -> Application<RouterResponder<BasicRequestContext>> {
        let tools = MemoryCapabilityToolRouter(
            memory: MemoryMCPToolServer(runtime: fixture.runtime, principal: principal), otherTools: other
        )
        let router = Router(context: BasicRequestContext.self)
        MCPRoute(broker: tools, auth: MCPBearerAuth(token: token), serverVersion: "fixture").register(on: router)
        return Application(router: router)
    }

    /// Encodes the known tools/call envelope through Codable, leaving raw bytes only for negative fixtures.
    private static func call(_ name: String, arguments: [String: JSONValue] = [:]) throws -> ByteBuffer {
        ByteBuffer(data: try JSONEncoder().encode(ToolRequest(id: 7, method: "tools/call", params: .init(name: name, arguments: arguments))))
    }

    /// Decodes the actual tool response and finite RPC errors without relying on object member ordering.
    private static func reply(_ body: ByteBuffer) throws -> Reply {
        try JSONDecoder().decode(Reply.self, from: Data(body.readableBytesView))
    }

    private struct MethodRequest: Encodable {
        let id: Int
        let method: String
    }
    private struct ToolRequest: Encodable {
        struct Params: Encodable {
            let name: String
            let arguments: [String: JSONValue]
        }
        let id: Int
        let method: String
        let params: Params
    }
    private struct Reply: Decodable {
        struct RPCError: Decodable {
            let code: Int
            let message: String
        }
        let result: ToolCallResult?
        let error: RPCError?
    }
}
