import AndromedaDomain
import AndromedaHTTP
import AndromedaMemory
import Foundation
import Hummingbird
import HummingbirdTesting
import NIOCore
import Testing

@Suite("AndromedaHTTP.RuntimeRouter")
struct RuntimeRouterTests {
    /// The old raw HTTP round-trip is intentionally retired: even an apparent bearer and forged scope
    /// must receive 410 without decoding content, appending a journal event or fetching private records.
    /// The fixture has no installed identity and must never be described as installed acceptance.
    @Test("legacy direct remember and recall routes are disabled")
    func directMemoryRoutesAreDisabled() async throws {
        let fixture = try MemoryAuthFixture()
        let app = Self.makeApp(runtime: fixture.runtime)
        let forged = RememberIntent(
            scope: EventScope(projectID: MemoryMCPToolServer.sharedProjectID),
            source: .init(subsystem: "fixture", actor: "forged-agent", label: "fixture"),
            content: "Synthetic forged write.", kind: .note, privacyLevel: .project,
            idempotencyKey: "fixture-key"
        )
        let body = try JSONEncoder().encode(forged)
        try await app.test(.router) { client in
            for path in ["/v1/memory/remember", "/v1/memory/recall"] {
                try await client.execute(
                    uri: path, method: .post,
                    headers: [.contentType: "application/json", .authorization: "Bearer fixture-token"],
                    body: ByteBuffer(data: body)
                ) { response in
                    #expect(response.status == .gone)
                    #expect(String(buffer: response.body).contains("memory_route_retired"))
                    #expect(!String(buffer: response.body).contains("forged-agent"))
                }
            }
            try await client.execute(uri: "/v1/memories?projectID=fixture", method: .get) { response in
                #expect(response.status == .gone)
            }
        }
        #expect(await fixture.store.recordCount() == 0)
        #expect(try await fixture.journal.replay(after: nil).isEmpty)
    }

    /// Malformed payloads used to enter decoder/raw-error bridges. Retirement now occurs before decoding,
    /// so synthetic markers cannot be reflected and no invalid-content fixture can reach persistence.
    @Test("retired routes do not decode or reflect hostile diagnostic markers")
    func retiredRoutesRejectWithoutReflection() async throws {
        let fixture = try MemoryAuthFixture(failReads: true)
        try await Self.makeApp(runtime: fixture.runtime).test(.router) { client in
            for path in ["/v1/memory/remember", "/v1/memory/recall"] {
                try await client.execute(
                    uri: path, method: .post, headers: [.contentType: "application/json"],
                    body: ByteBuffer(string: "{malformed-\(MemoryAuthFixture.marker)")
                ) { response in
                    #expect(response.status == .gone)
                    #expect(!String(buffer: response.body).contains(MemoryAuthFixture.marker))
                }
            }
            // Health remains available without authenticating, and does not touch the failing memory store.
            try await client.execute(uri: "/health", method: .get) { response in
                #expect(response.status == .ok)
                #expect(String(buffer: response.body).contains("healthy"))
            }
        }
        #expect(await fixture.store.recordCount() == 0)
        #expect(try await fixture.journal.replay(after: nil).isEmpty)
    }

    /// Constructs only the router under test; no listener, keychain, default store or service is started.
    private static func makeApp(runtime: MemoryRuntime) -> Application<RouterResponder<BasicRequestContext>> {
        Application(router: RuntimeRouter(healthProvider: StaticHealthProvider(), memoryRuntime: runtime).build())
    }
}

private struct StaticHealthProvider: HealthStatusProviding {
    /// Returns a constant payload independent of memory-store reachability.
    func healthStatus() async -> RuntimeHealthStatus {
        RuntimeHealthStatus(status: "healthy", service: "Fixture runtime", version: "fixture", journal: "fixture")
    }
}
