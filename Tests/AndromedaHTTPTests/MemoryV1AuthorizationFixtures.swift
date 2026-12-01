import AndromedaDomain
import AndromedaHTTP
import AndromedaJournal
import AndromedaMemory
import AndromedaTools
import Foundation
import Testing

/// All authority fixtures are synthetic, actor-owned, and entirely independent of installed stores.
struct MemoryAuthFixture: Sendable {
    static let marker = "SYNTHETIC-DIAGNOSTIC-MARKER/fixture-value"
    let journal: InMemoryEventJournal
    let store: MemoryAuthStore
    let runtime: MemoryRuntime

    /// Uses in-memory owners only, with no default container, credentials, network or filesystem access.
    init(failReads: Bool = false) throws {
        let journal = try InMemoryEventJournal()
        let store = MemoryAuthStore(failReads: failReads)
        self.journal = journal
        self.store = store
        self.runtime = MemoryRuntime(journal: journal, operationalStore: store)
    }

    /// Supplies deterministic opaque test scope, never inferred from an environment or a request agent_id.
    static func principal(_ authority: String, secondSession: Bool = false) throws -> MemoryCapabilityPrincipal {
        let session = secondSession ? "22222222-2222-4222-8222-222222222222" : "11111111-1111-4111-8111-111111111111"
        return try MemoryCapabilityPrincipal(
            authorityID: authority, projectID: MemoryMCPToolServer.sharedProjectID,
            privateSessionID: SessionID(rawValue: #require(UUID(uuidString: session)))
        )
    }

    /// Decodes actual dispatch receipts rather than searching for success-shaped text.
    static func decode<T: Decodable>(_ type: T.Type, _ result: ToolCallResult) throws -> T {
        #expect(!result.isError)
        let text = try #require(result.content.first?.text)
        return try JSONDecoder().decode(type, from: Data(text.utf8))
    }
}

struct MemoryAuthDiagnosticError: LocalizedError {
    /// Deliberately hostile synthetic backend detail used to test the public failure boundary.
    var errorDescription: String? { MemoryAuthFixture.marker }
}

actor MemoryAuthStore: MemoryOperationalStore {
    private var records: [MemoryID: MemoryRecord] = [:]
    private let failReads: Bool

    /// Chooses deterministic read failure without relying on filesystem permissions or provider behavior.
    init(failReads: Bool = false) { self.failReads = failReads }
    /// Projects the canonical identity into the disposable test dictionary.
    func upsert(_ record: MemoryRecord) { records[record.memoryID] = record }
    /// Returns stable rows or a synthetic diagnostic-bearing failure.
    func fetchAll() throws -> [MemoryRecord] {
        if failReads { throw MemoryAuthDiagnosticError() }
        return records.values.sorted { $0.memoryID.rawValue.uuidString < $1.memoryID.rawValue.uuidString }
    }
    /// Reads by original memory identity without manufacturing a hit on a miss.
    func record(for memoryID: MemoryID) -> MemoryRecord? { records[memoryID] }
    /// Clears only this local fixture dictionary; no external resource is referenced.
    func reset() { records.removeAll() }
    /// Counts rows without mutation.
    func recordCount() -> Int { records.count }
}

actor MemoryAuthOtherTools: MCPToolServing {
    private(set) var calls = 0
    /// Advertises one unrelated offline tool; memory ingress is deliberately not delegated to it.
    func listTools() -> [ToolDefinition] {
        [ToolDefinition(name: "fixture.echo", description: "Offline fixture", inputSchema: .object([:]))]
    }
    /// Records dispatch without provider calls, secrets or payload reflection.
    func callTool(name: String, arguments: [String: JSONValue]) -> ToolCallResult {
        calls += 1
        return ToolCallResult(text: "fixture-ok")
    }
}
