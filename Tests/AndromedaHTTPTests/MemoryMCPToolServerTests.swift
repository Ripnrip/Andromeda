import AndromedaDomain
import AndromedaHTTP
import AndromedaJournal
import AndromedaMemory
import AndromedaTools
import Foundation
import Testing

@Suite("AndromedaHTTP.MemoryMCPToolServer")
struct MemoryMCPToolServerTests {
    /// Missing trusted authority cannot be repaired by agent_id. Every write/recall name must fail
    /// before touching the injected journal or operational store; this is not installed acceptance.
    @Test("missing principal fails closed before persistence")
    func missingPrincipalFailsClosed() async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime)
        for name in ["memory.store", "memory.journal", "memory.session_dump", "infer.write", "memory.recall"] {
            let result = await server.callTool(name: name, arguments: ["agent_id": .string("fixture-a")])
            #expect(result.isError)
            #expect(result.content.first?.text == "memory_authority_unavailable")
        }
        #expect(await fixture.store.recordCount() == 0)
        #expect(try await fixture.journal.replay(after: nil).isEmpty)
    }

    /// A shared endpoint is one authority, not per-agent isolation. An optional matching assertion is
    /// accepted; a different agent_id cannot select a different session or forge persisted provenance.
    @Test("caller cannot select private identity")
    func callerCannotSelectIdentity() async throws {
        let fixture = try MemoryAuthFixture()
        let principal = try MemoryAuthFixture.principal("fixture-a")
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: principal)
        let write = await server.callTool(name: "memory.store", arguments: ["content": .string("Owned private fixture.")])
        #expect(!write.isError)
        for name in ["memory.store", "memory.recall"] {
            let denied = await server.callTool(name: name, arguments: ["agent_id": .string("fixture-b")])
            #expect(denied.isError)
            #expect(denied.content.first?.text == "memory_attribution_denied")
        }
        let record = try #require(await fixture.store.fetchAll().first)
        #expect(record.source.actor == principal.authorityID)
        #expect(record.scope == principal.writeScope)
        #expect(record.privacyLevel == .private)
        let read = await server.callTool(name: "memory.recall", arguments: ["query": .string("Owned private fixture")])
        #expect(try MemoryAuthFixture.decode(MemoryRecallResponse.self, read).records.count == 1)
    }

    /// These are two separately configured authenticated authorities, NOT two caller IDs behind one token.
    /// Explicit project records can be shared, whereas private records require the configured owner session.
    @Test("configured authorities isolate private rows and allow explicit project sharing")
    func trustedAuthoritiesIsolatePrivateRows() async throws {
        let fixture = try MemoryAuthFixture()
        let a = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let b = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-b", secondSession: true))
        let privateWrite = await a.callTool(name: "memory.store", arguments: ["content": .string("Isolation fixture private.")])
        let sharedWrite = await a.callTool(name: "memory.store", arguments: [
            "content": .string("Isolation fixture shared."), "privacy": .string("project"),
        ])
        #expect(!privateWrite.isError)
        #expect(!sharedWrite.isError)
        let privateRead = await b.callTool(name: "memory.recall", arguments: ["query": .string("Isolation fixture")])
        #expect(try MemoryAuthFixture.decode(MemoryRecallResponse.self, privateRead).records.isEmpty)
        let sharedRead = await b.callTool(name: "memory.recall", arguments: [
            "query": .string("Isolation fixture"), "privacy_ceiling": .string("project"),
        ])
        let hits = try MemoryAuthFixture.decode(MemoryRecallResponse.self, sharedRead).records
        #expect(hits.count == 1)
        #expect(hits.first?.record.content == "Isolation fixture shared.")
    }

    /// Exercises each real name through the production hidden-alias router, not just a parser.
    /// Both canonical event and operational row retain raw curtain kind, semantic kind and provenance.
    @Test(arguments: ["memory.store", "memory.journal", "memory.session_dump", "infer.write"])
    func realDispatchPreservesWriteKind(capability: String) async throws {
        let fixture = try MemoryAuthFixture()
        let memory = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let router = MemoryCapabilityToolRouter(memory: memory, otherTools: MemoryAuthOtherTools())
        let result = await router.callTool(name: capability, arguments: [
            "content": .string("Canonical kind fixture."), "kind": .string("decision"), "idempotency_key": .string("same-key"),
        ])
        #expect(!result.isError)
        let expected: String
        switch capability {
        case "memory.journal": expected = "journal"
        case "memory.session_dump": expected = "sessionDump"
        case "infer.write": expected = "inferAliasDeprecated"
        default: expected = "episodic"
        }
        let record = try #require(await fixture.store.fetchAll().first)
        #expect(record.metadata["write_kind"] == expected)
        #expect(record.metadata["provenance"] == capability)
        #expect(record.metadata["capability"] == capability)
        #expect(record.source.label == capability)
        #expect(record.kind == .decision)
        let event = try #require(await fixture.journal.replay(after: nil).first)
        guard case let .memoryRemembered(payload) = event.envelope.payload else {
            Issue.record("Expected canonical memory event")
            return
        }
        #expect(payload.metadata["write_kind"] == expected)
        #expect(payload.metadata["provenance"] == capability)
        #expect(payload.sourceLabel == capability)
        let names = await router.listTools().map(\.name)
        #expect(!names.contains("infer.write"), "Deprecated memory alias is callable but not advertised as inference")
        #expect(names.contains("memory.journal"))
        #expect(names.contains("memory.session_dump"))
    }

    /// Preserves the original replay-conflict regression with a finite error oracle. A replay reuses the
    /// durable ID; changing the same-key intent cannot silently acknowledge discarded content.
    @Test("replay preserves identity and rejects changed intent")
    func storeRejectsConflictingIdempotentReplay() async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let args: [String: JSONValue] = ["content": .string("Canonical fixture."), "idempotency_key": .string("fixture-key")]
        let first = await server.callTool(name: "memory.store", arguments: args)
        let replay = await server.callTool(name: "memory.store", arguments: args)
        let firstReceipt = try MemoryAuthFixture.decode(MemoryRememberResponse.self, first)
        let replayReceipt = try MemoryAuthFixture.decode(MemoryRememberResponse.self, replay)
        #expect(firstReceipt.memoryID == replayReceipt.memoryID)
        let conflict = await server.callTool(name: "memory.store", arguments: [
            "content": .string("Changed fixture."), "idempotency_key": .string("fixture-key"),
        ])
        #expect(conflict.isError)
        #expect(conflict.content.first?.text == "invalid_memory_arguments")
        #expect(await fixture.store.recordCount() == 1)
    }

    /// Same caller key belongs to the configured authority, not optional agent attribution. Two genuinely
    /// different principals receive independent IDs; adding a matching assertion reuses the original ID.
    @Test("idempotency keys use trusted authority")
    func idempotencyKeysAreAuthorityNamespaced() async throws {
        let fixture = try MemoryAuthFixture()
        let a = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let b = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-b", secondSession: true))
        let args: [String: JSONValue] = ["content": .string("Namespace fixture."), "idempotency_key": .string("same-key")]
        let first = await a.callTool(name: "memory.store", arguments: args)
        var asserted = args
        asserted["agent_id"] = .string("fixture-a")
        let same = await a.callTool(name: "memory.store", arguments: asserted)
        let other = await b.callTool(name: "memory.store", arguments: args)
        let firstID = try MemoryAuthFixture.decode(MemoryRememberResponse.self, first).memoryID
        #expect(firstID == (try MemoryAuthFixture.decode(MemoryRememberResponse.self, same).memoryID))
        #expect(firstID != (try MemoryAuthFixture.decode(MemoryRememberResponse.self, other).memoryID))
        #expect(await fixture.store.recordCount() == 2)
    }

    /// Keeps the existing store-key namespace so an old canonical intent cannot be duplicated merely
    /// by upgrading ingress. Untrusted legacy provenance is not silently reassigned to the new principal:
    /// a conflicting intent fails closed and its original memory/event identity stays untouched.
    @Test("legacy store-key conflicts do not silently append a second memory")
    func legacyKeyConflictDoesNotDuplicate() async throws {
        let fixture = try MemoryAuthFixture()
        let principal = try MemoryAuthFixture.principal("fixture-a")
        let original = try await fixture.runtime.remember(RememberIntent(
            scope: principal.writeScope,
            source: .init(subsystem: "mcp", actor: principal.authorityID, label: "authenticated-agent"),
            content: "Legacy fixture.", kind: .note, privacyLevel: .private,
            idempotencyKey: "mcp.memory.store:fixture-a:legacy-key"
        ))
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: principal)
        let result = await server.callTool(name: "memory.store", arguments: [
            "content": .string("Legacy fixture."), "idempotency_key": .string("legacy-key"),
        ])
        #expect(result.isError)
        #expect(result.content.first?.text == "invalid_memory_arguments")
        let events = try await fixture.journal.replay(after: nil)
        #expect(events.count == 1)
        #expect(events.first?.envelope.id == original.eventID)
        #expect(await fixture.store.recordCount() == 1)
    }

    /// Tests the agreed runtime-policy dependency from actual HTTP memory dispatch: classification may
    /// raise a shared request to internal, but must retain trusted owner scope. Explicit public intent
    /// is not consent to export a prefixed synthetic credential or cloak marker.
    @Test(arguments: ["SERVICE_API_KEY=fixture-only", "ordinary cloaked fixture"])
    func raisedPrivacyRetainsTrustedOwner(content: String) async throws {
        let fixture = try MemoryAuthFixture()
        let principal = try MemoryAuthFixture.principal("fixture-a")
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: principal)
        let result = await server.callTool(name: "memory.store", arguments: [
            "content": .string(content), "privacy": .string("public"),
            "tags": .array(content.contains("cloaked") ? [.string("cloak")] : []),
        ])
        #expect(!result.isError)
        let record = try #require(await fixture.store.fetchAll().first)
        #expect(record.privacyLevel.rawValue == "internal")
        #expect(record.scope == principal.writeScope)
    }

    /// Missing/unknown privacy is private. The internal case depends explicitly on the policy lane's
    /// additive enum and must not be weakened to private merely to make a pre-integration seed pass.
    @Test(arguments: ["missing", "unrecognized", "private", "internal"])
    func defaultPrivateIngress(privacy: String) async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        var args: [String: JSONValue] = ["content": .string("Privacy fixture.")]
        if privacy != "missing" { args["privacy"] = .string(privacy) }
        let result = await server.callTool(name: "memory.store", arguments: args)
        #expect(!result.isError)
        let record = try #require(await fixture.store.fetchAll().first)
        #expect(record.privacyLevel.rawValue == (privacy == "internal" ? "internal" : "private"))
    }

    /// Missing/unknown recall ceiling cannot casually return internal rows. Explicit internal recall
    /// must remain owner-bound in the policy lane's runtime, with no export or installed-access claim.
    @Test(arguments: ["missing", "unrecognized", "internal"])
    func defaultPrivateRecallCeiling(ceiling: String) async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let internalWrite = await server.callTool(name: "memory.store", arguments: [
            "content": .string("Ceiling fixture internal."), "privacy": .string("internal"),
        ])
        let privateWrite = await server.callTool(name: "memory.store", arguments: ["content": .string("Ceiling fixture private.")])
        #expect(!internalWrite.isError)
        #expect(!privateWrite.isError)
        var args: [String: JSONValue] = ["query": .string("Ceiling fixture")]
        if ceiling != "missing" { args["privacy_ceiling"] = .string(ceiling) }
        let result = await server.callTool(name: "memory.recall", arguments: args)
        let records = try MemoryAuthFixture.decode(MemoryRecallResponse.self, result).records
        #expect(records.count == (ceiling == "internal" ? 2 : 1))
        if ceiling != "internal" { #expect(records.allSatisfy { $0.record.privacyLevel == .private }) }
    }

    /// Preserves the original oversized-number guard and extends it to malformed types and all conversion
    /// boundaries. NaN/infinity are in-process injected values, never claimed as legal JSON wire numbers.
    @Test(arguments: ["huge", "negative", "zero", "fraction", "type", "infinity", "nan"])
    func recallRejectsOversizedLimit(kind: String) async throws {
        let value: JSONValue
        switch kind {
        case "huge": value = .number(1e300)
        case "negative": value = .number(-1)
        case "zero": value = .number(0)
        case "fraction": value = .number(1.5)
        case "type": value = .string("5")
        case "infinity": value = .number(.infinity)
        default: value = .number(.nan)
        }
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let result = await server.callTool(name: "memory.recall", arguments: ["query": .string("fixture"), "limit": value])
        #expect(result.isError)
        #expect(result.content.first?.text == "invalid_memory_arguments")
    }

    /// Rejects forbidden raw authority fields and resource excess before append, rather than accepting
    /// partial malformed tags or silently trusting caller-provided provenance metadata.
    @Test("malformed and excessive writes cannot smuggle authority")
    func rejectsAuthoritySmugglingAndResourceExcess() async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let invalid: [[String: JSONValue]] = [
            ["content": .string("fixture"), "scope": .object([:])],
            ["content": .string("fixture"), "metadata": .object(["write_kind": .string("forged")])],
            ["content": .string("fixture"), "source": .string("forged")],
            ["content": .string("fixture"), "tags": .array([.number(1)])],
            ["content": .string("fixture"), "tags": .array(Array(repeating: .string("fixture"), count: 65))],
            ["content": .string(String(repeating: "x", count: 262_145))], ["content": .string(" ")],
        ]
        for args in invalid {
            let result = await server.callTool(name: "memory.store", arguments: args)
            #expect(result.isError)
            #expect(result.content.first?.text == "invalid_memory_arguments")
        }
        #expect(await fixture.store.recordCount() == 0)
    }

    /// A deliberately hostile synthetic storage error and unknown capability name must never be rendered
    /// into client diagnostics. The entire recall call chain uses a real runtime with an injected store.
    @Test("synthetic diagnostic markers cannot escape")
    func syntheticDiagnosticMarkerIsRejected() async throws {
        let fixture = try MemoryAuthFixture(failReads: true)
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let result = await server.callTool(name: "memory.recall", arguments: ["query": .string("fixture")])
        #expect(result.isError)
        #expect(result.content.first?.text == "memory_unavailable")
        let unknown = await server.callTool(name: MemoryAuthFixture.marker, arguments: [:])
        #expect(unknown.content.first?.text == "unknown_memory_capability")
        #expect(!result.content.contains { $0.text.contains(MemoryAuthFixture.marker) })
        #expect(!unknown.content.contains { $0.text.contains(MemoryAuthFixture.marker) })
    }

    /// The owned, awaited task cancels itself before dispatch, avoiding sleeps or scheduling races.
    /// Neither canonical nor operational state may change on a pre-cancelled write.
    @Test("pre-cancelled memory call cannot append")
    func cancellationBeforeAppend() async throws {
        let fixture = try MemoryAuthFixture()
        let server = MemoryMCPToolServer(runtime: fixture.runtime, principal: try MemoryAuthFixture.principal("fixture-a"))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await server.callTool(name: "memory.store", arguments: ["content": .string("Cancelled fixture.")])
        }
        let result = await task.value
        #expect(result.content.first?.text == "memory_cancelled")
        #expect(try await fixture.journal.replay(after: nil).isEmpty)
        #expect(await fixture.store.recordCount() == 0)
    }

    /// Legacy runtime cases carry arbitrary strings; classification must discard every associated marker.
    @Test("finite error taxonomy discards arbitrary associated diagnostics")
    func finiteErrorTaxonomy() {
        let marker = MemoryAuthFixture.marker
        let errors: [any Error] = [MemoryAuthDiagnosticError(), AndromedaRuntimeError.journalIOFailed(marker),
            AndromedaRuntimeError.journalCorrupted(marker), AndromedaRuntimeError.operationalStoreFailed(marker),
            AndromedaRuntimeError.invalidMemoryContent(marker), AndromedaRuntimeError.invalidRecallQuery(marker),
            AndromedaRuntimeError.invalidRuntimeRequest(marker), AndromedaRuntimeError.invalidEventSource(marker), CancellationError()]
        for error in errors {
            let code = MemoryCapabilityFailure.classify(error)
            #expect(!code.rawValue.contains(marker))
            #expect(!code.localizedDescription.contains(marker))
        }
    }
}
