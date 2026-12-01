import AndromedaMemory
import Foundation
import HTTPTypes
import Hummingbird

/// Health router with retired direct memory routes. Memory is available only
/// through the bearer-authenticated, principal-bound MCP capability door.
public struct RuntimeRouter: Sendable {
    private let healthProvider: any HealthStatusProviding

    /// Retains the old source-level initializer while deliberately not retaining direct memory authority.
    public init(healthProvider: any HealthStatusProviding, memoryRuntime: MemoryRuntime) {
        self.healthProvider = healthProvider
    }

    /// Rejects old ingress paths before reading a body, preventing caller-supplied scope or diagnostic reflection.
    public func build() -> Router<BasicRequestContext> {
        let router = Router(context: BasicRequestContext.self)
        let healthProvider = self.healthProvider
        router.get("/health") { _, _ -> Response in
            try Self.encodeJSON(await healthProvider.healthStatus())
        }
        router.post("/v1/memory/remember") { _, _ -> Response in Self.retiredMemoryRoute() }
        router.post("/v1/memory/recall") { _, _ -> Response in Self.retiredMemoryRoute() }
        router.get("/v1/memories") { _, _ -> Response in Self.retiredMemoryRoute() }
        return router
    }

    /// Produces a fixed migration response; neither bearer presence nor a forged payload re-enables this path.
    private static func retiredMemoryRoute() -> Response {
        var headers = HTTPFields()
        headers[.contentType] = "application/json"
        return Response(
            status: .gone, headers: headers,
            body: .init(byteBuffer: .init(string: #"{"error":"memory_route_retired","capability":"memory.*"}"#))
        )
    }

    /// Encodes only health data; this router has no memory decoding or raw backend-error bridge.
    private static func encodeJSON(_ value: some Encodable) throws -> Response {
        let data = try JSONEncoder().encode(value)
        var headers = HTTPFields()
        headers[.contentType] = "application/json"
        return Response(status: .ok, headers: headers, body: .init(byteBuffer: .init(data: data)))
    }
}
