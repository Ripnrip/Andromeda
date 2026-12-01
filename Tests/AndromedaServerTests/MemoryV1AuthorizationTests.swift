import AndromedaDomain
import AndromedaHTTP
import AndromedaJournal
import AndromedaMemory
import AndromedaProjections
import AndromedaSecrets
import AndromedaServer
import AndromedaTools
import Foundation
import Testing

@Suite("AndromedaServer.MemoryV1Authorization")
struct MemoryV1AuthorizationTests {
    /// Legacy bearer-only composition must leave memory fail-closed, not synthesize an identity from
    /// agent_id or the credential. The same production construction hook must still dispatch unrelated tools.
    /// No makeApplication/runService, keychain, installed store, listener or lifecycle loop is invoked.
    @Test("production composition requires a configured principal for memory only")
    func serverCompositionRequiresPrincipal() async throws {
        let rig = try Rig(principal: nil)
        defer { rig.removeScratch() }
        let other = OtherTools()
        let tools = try #require(rig.server.makeMCPToolServer(otherTools: other))
        let denied = await tools.callTool(name: "memory.store", arguments: [
            "agent_id": .string("fixture-a"), "content": .string("fixture"),
        ])
        #expect(denied.isError)
        #expect(denied.content.first?.text == "memory_authority_unavailable")
        let unrelated = await tools.callTool(name: "fixture.echo", arguments: [:])
        #expect(!unrelated.isError)
        #expect(unrelated.content.first?.text == "fixture-ok")
        #expect(await other.calls == 1)
        #expect(try await rig.store.recordCount() == 0)
    }

    /// A real composition-created dispatcher persists only configured attribution. All holders of the
    /// same endpoint credential share this authority; a forged request ID cannot become a separate owner.
    /// Hidden infer.write dispatch remains a memory write with the seeded deprecated raw kind.
    @Test("configured principal reaches production memory dispatch")
    func serverCompositionBindsPrincipalAndAliases() async throws {
        let principal = try Self.principal()
        let rig = try Rig(principal: principal)
        defer { rig.removeScratch() }
        let tools = try #require(rig.server.makeMCPToolServer(otherTools: OtherTools()))
        let result = await tools.callTool(name: "infer.write", arguments: ["content": .string("Server alias fixture.")])
        #expect(!result.isError)
        let record = try #require(await rig.store.fetchAll().first)
        #expect(record.source.actor == principal.authorityID)
        #expect(record.scope == principal.writeScope)
        #expect(record.metadata["write_kind"] == "inferAliasDeprecated")
        #expect(record.metadata["provenance"] == "infer.write")
        let denied = await tools.callTool(name: "memory.recall", arguments: [
            "query": .string("Server alias fixture"), "agent_id": .string("forged-fixture"),
        ])
        #expect(denied.content.first?.text == "memory_attribution_denied")
        let blockedIngress = await tools.callTool(name: "memory.ingress", arguments: [:])
        #expect(blockedIngress.isError)
        #expect(blockedIngress.content.first?.text == "unknown_memory_capability")
    }

    /// The state adapter is the last boundary before the existing HTTP route logs thrown errors.
    /// An injected operational count error containing a synthetic marker must become a payload-free enum,
    /// never an empty successful snapshot and never a propagated backend description.
    @Test("snapshot sanitizes arbitrary backend diagnostics")
    func snapshotFailureIsFinite() async throws {
        let rig = try Rig(principal: nil, failCount: true)
        defer { rig.removeScratch() }
        let state = ControlPlaneRuntimeState(
            configuration: rig.server.configuration, memoryRuntime: rig.runtime, projectionRuntime: rig.projections
        )
        do {
            _ = try await state.snapshot()
            Issue.record("Injected count failure must not become a successful snapshot")
        } catch {
            #expect(error as? MemoryCapabilityFailure == .unavailable)
            #expect(!String(describing: error).contains(Self.marker))
            #expect(!error.localizedDescription.contains(Self.marker))
        }
    }

    /// Malformed JSON in a newly created scratch retry file exercises the actual production adapter and
    /// ProjectionRuntime error bridge. Bytes must remain unchanged; no live queue or remote cleanup occurs.
    @Test("control drain returns finite errors and preserves malformed scratch bytes")
    func actionFailureIsFiniteAndNonDestructive() async throws {
        let rig = try Rig(principal: nil)
        defer { rig.removeScratch() }
        let bytes = Data("{malformed-\(Self.marker)\n".utf8)
        try bytes.write(to: rig.queueURL)
        let action = ControlPlaneRuntimeActions(projectionRuntime: rig.projections)
        let outcome = await action.dispatch(.drainProjections)
        #expect(outcome.status == .error)
        #expect(outcome.detail == "memory_unavailable")
        #expect(!outcome.detail.contains(Self.marker))
        #expect(try Data(contentsOf: rig.queueURL) == bytes)
    }

    /// A pre-cancelled action is deterministic and owned by the test. It cannot create/drain a retry file;
    /// cancellation is not falsely reported as an ordinary successful zero-work action.
    @Test("pre-cancelled control action performs no queue work")
    func cancelledActionIsFinite() async throws {
        let rig = try Rig(principal: nil)
        defer { rig.removeScratch() }
        let action = ControlPlaneRuntimeActions(projectionRuntime: rig.projections)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await action.dispatch(.drainProjections)
        }
        let outcome = await task.value
        #expect(outcome.status == .error)
        #expect(outcome.detail == "memory_cancelled")
        #expect(!FileManager.default.fileExists(atPath: rig.queueURL.path))
    }

    private static let marker = "SYNTHETIC-SERVER-DIAGNOSTIC/fixture-value"

    /// Creates trusted synthetic configuration only; no principal or credential is read from an environment.
    private static func principal() throws -> MemoryCapabilityPrincipal {
        try MemoryCapabilityPrincipal(
            authorityID: "fixture-a", projectID: MemoryMCPToolServer.sharedProjectID,
            privateSessionID: SessionID(rawValue: #require(UUID(uuidString: "11111111-1111-4111-8111-111111111111")))
        )
    }

    private struct Rig: Sendable {
        let directory: URL
        let queueURL: URL
        let store: Store
        let runtime: MemoryRuntime
        let projections: ProjectionRuntime
        let server: AndromedaRuntimeServer

        /// Builds only injected actors and a disposable retry path; no production convenience initializer,
        /// default SQLite/SwiftData store, Keychain provider, service loop or remote sink is constructed.
        init(principal: MemoryCapabilityPrincipal?, failCount: Bool = false) throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.directory = directory
            self.queueURL = directory.appendingPathComponent("fixture-retry.jsonl")
            let journal = try InMemoryEventJournal()
            let store = Store(failCount: failCount)
            let runtime = MemoryRuntime(journal: journal, operationalStore: store)
            let projections = ProjectionRuntime(sinks: [], queue: DurableRetryQueue(fileURL: queueURL))
            self.store = store
            self.runtime = runtime
            self.projections = projections
            self.server = AndromedaRuntimeServer(
                configuration: .init(mcp: MCPConfiguration(
                    bearerToken: "synthetic-endpoint-credential", tools: try ToolsBrokerConfiguration(), memoryPrincipal: principal
                )),
                journal: journal, memoryRuntime: runtime, projectionRuntime: projections,
                secretsBroker: SecretsBroker(), clock: LiveClock(), uuidProvider: LiveUUIDProvider()
            )
        }

        /// Deletes only the scratch directory this fixture created, never a database or installed queue.
        func removeScratch() { try? FileManager.default.removeItem(at: directory) }
    }

    private struct DiagnosticError: LocalizedError {
        /// Supplies a synthetic payload-bearing failure to prove the production egress bridge discards it.
        var errorDescription: String? { MemoryV1AuthorizationTests.marker }
    }

    private actor Store: MemoryOperationalStore {
        private var records: [MemoryID: MemoryRecord] = [:]
        private let failCount: Bool
        /// Configures pure deterministic failure injection, independent of real storage permissions.
        init(failCount: Bool) { self.failCount = failCount }
        /// Applies a disposable operational projection by canonical ID.
        func upsert(_ record: MemoryRecord) { records[record.memoryID] = record }
        /// Returns the disposable test records, without another store owner or provider.
        func fetchAll() -> [MemoryRecord] { Array(records.values) }
        /// Looks up an original canonical ID without inserting on a miss.
        func record(for memoryID: MemoryID) -> MemoryRecord? { records[memoryID] }
        /// Clears only the fixture dictionary, never an external database.
        func reset() { records.removeAll() }
        /// Injects the count failure at the exact snapshot/HTTP logging boundary under review.
        func recordCount() throws -> Int {
            if failCount { throw DiagnosticError() }
            return records.count
        }
    }

    private actor OtherTools: MCPToolServing {
        private(set) var calls = 0
        /// Advertises an unrelated offline capability to detect accidental global authorization breakage.
        func listTools() -> [ToolDefinition] {
            [ToolDefinition(name: "fixture.echo", description: "Offline fixture", inputSchema: .object([:]))]
        }
        /// Counts dispatch without using a credential, upstream, live service or request payload.
        func callTool(name: String, arguments: [String: JSONValue]) -> ToolCallResult {
            calls += 1
            return ToolCallResult(text: "fixture-ok")
        }
    }
}
