import Foundation
@testable import MemoryKit
import Testing

/// Counts runner calls. Withdrawn ingress must not reach Git or an interpreter.
private actor CountingRunner: ProcessRunning {
    private(set) var calls = 0

    func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
        calls += 1
        Issue.record("Withdrawn ingress reached execution")
        throw LettaIngressError.executionCapabilityUnavailable
    }
}

/// Scratch directory with one sentinel file. No Git repository and no process.
private func makeScratch() throws -> (root: URL, sentinel: URL) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("letta-ingress-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let sentinel = root.appendingPathComponent("sentinel")
    try Data("synthetic-scratch-original".utf8).write(to: sentinel)
    return (root, sentinel)
}

private let sampleFact = LettaMemoryFact(
    title: "Process Identity Canon",
    body: "TCC dialogs name the requesting binary's code identity.",
    visibility: .internal,
    tags: ["canon", "tcc"],
    source: "test-suite"
)

@Test("write refuses before publishing system/knowledge")
func writeRefusesBeforePublication() async throws {
    let (root, sentinel) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = CountingRunner()
    let writer = GitBackedLettaWriter(memfsRoot: root, runner: runner)

    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
    }

    #expect(await runner.calls == 0)
    #expect(try Data(contentsOf: sentinel) == Data("synthetic-scratch-original".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["sentinel"])
}

@Test("repeated refusal does not publish a receipt")
func repeatedRefusalDoesNotPublish() async throws {
    let (root, sentinel) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = GitBackedLettaWriter(memfsRoot: root)

    for _ in 0..<2 {
        await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
            _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
        }
    }

    #expect(try Data(contentsOf: sentinel) == Data("synthetic-scratch-original".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["sentinel"])
}

@Test("visibility tag is mandatory in the rendered file")
func visibilityIsRendered() throws {
    let rendered = try GitBackedLettaWriter.render(
        fact: LettaMemoryFact(title: "Visibility Check", body: "x", visibility: .public, source: "test-suite"),
        slug: "visibility-check"
    )
    #expect(rendered.contains("- visibility: public"))
    let lines = rendered.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    #expect(lines.first == "---")
    let closing = lines.dropFirst().firstIndex(of: "---")
    #expect(closing != nil)
    if let closing {
        let frontmatter = Array(lines[1..<closing])
        #expect(frontmatter.contains { $0.hasPrefix("description:") })
        #expect(!frontmatter.contains { $0.hasPrefix("title:") })
        #expect(!frontmatter.contains { $0.hasPrefix("visibility:") })
    }
}

@Test("Ingress refuses before empty-title validation")
func emptyTitleDoesNotPublish() async throws {
    let (root, sentinel) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = GitBackedLettaWriter(memfsRoot: root)
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(
            LettaMemoryFact(title: "   ", body: "x", visibility: .private, source: "test-suite"),
            to: "0000aabb-1234-cccc"
        )
    }
    #expect(try Data(contentsOf: sentinel) == Data("synthetic-scratch-original".utf8))
}

@Test("slug derivation is kebab-case and safe")
func slugDerivation() {
    #expect(LettaMemoryFact(title: "Hello, World!", body: "b", visibility: .internal, source: "t").slug == "hello-world")
    #expect(LettaMemoryFact(title: "TCC & Canon — v2", body: "b", visibility: .internal, source: "t").slug == "tcc-canon-v2")
}

@Test("HIGH regression: newline-bearing title cannot inject frontmatter keys")
func frontmatterInjectionRejected() {
    let hostile = LettaMemoryFact(
        title: "x\nread_only: true\nlimit: 0",
        body: "b",
        visibility: .private,
        source: "test-suite"
    )
    #expect(throws: LettaIngressError.titleUnsafeForFrontmatter) {
        _ = try GitBackedLettaWriter.render(fact: hostile, slug: hostile.slug)
    }
    for hostileTitle in ["- reads like a flag", "key: value title", "# comment-ish"] {
        #expect(throws: LettaIngressError.titleUnsafeForFrontmatter) {
            _ = try GitBackedLettaWriter.render(
                fact: LettaMemoryFact(title: hostileTitle, body: "b", visibility: .private, source: "test-suite"),
                slug: "hostile"
            )
        }
    }
}

@Test("MEDIUM regression: traversal-bearing agentIDs are rejected")
func agentIDAllowlist() async throws {
    for badID in ["../../etc", "foo/../bar", "/absolute", "a b", "id;rm", ""] {
        #expect(!GitBackedLettaWriter.isValidAgentID(badID))
    }
    #expect(GitBackedLettaWriter.isValidAgentID("4fd6a77b-6439-4f2a-8605-01e131d15536"))
    #expect(GitBackedLettaWriter.isValidAgentID("0000aabb-1234-cccc"))

    let (root, _) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = GitBackedLettaWriter(memfsRoot: root)
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "../../etc")
    }
}

@Test("cliTokens verification does not bypass the execution gate")
func cliVerificationCannotBypassGate() async throws {
    let (root, sentinel) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let runner = CountingRunner()
    let writer = GitBackedLettaWriter(
        memfsRoot: root,
        runner: runner,
        verification: .cliTokens(lettaJS: URL(fileURLWithPath: "/fake/letta.js"), node: "/fake/node")
    )
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
    }
    #expect(await runner.calls == 0)
    #expect(try Data(contentsOf: sentinel) == Data("synthetic-scratch-original".utf8))
}

@Test("omitted token census does not publish either")
func omittedCensusStillRefuses() async throws {
    let (root, _) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = GitBackedLettaWriter(
        memfsRoot: root,
        verification: .cliTokens(lettaJS: URL(fileURLWithPath: "/fake/letta.js"), node: "/fake/node")
    )
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
    }
}

@Test("cloak markers force internal visibility before seal")
func cloakForcesInternal() async throws {
    let fact = LettaMemoryFact(
        title: "Public Looking Fact",
        body: "Contains [cloak] customer token details.",
        visibility: .public,
        tags: ["share"],
        source: "test-suite"
    )
    #expect(fact.effectiveVisibility == .internal)
    let rendered = try GitBackedLettaWriter.render(fact: fact.cloaked, slug: fact.slug)
    #expect(rendered.contains("- visibility: internal"))
    #expect(!rendered.contains("- visibility: public"))

    let (root, sentinel) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = GitBackedLettaWriter(memfsRoot: root)
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(fact, to: "0000aabb-1234-cccc")
    }
    #expect(try Data(contentsOf: sentinel) == Data("synthetic-scratch-original".utf8))
}

@Test("credential markers in title, source, or tags force internal")
func credentialMetadataForcesInternal() {
    let titled = LettaMemoryFact(
        title: "sk-abcdefghijklmnopqrstuvwxyz",
        body: "benign note about the fleet",
        visibility: .public,
        source: "hub"
    )
    #expect(titled.effectiveVisibility == .internal)

    let sourced = LettaMemoryFact(
        title: "Benign title",
        body: "benign note about the fleet",
        visibility: .friends,
        source: "xoxb-1234567890abcdef"
    )
    #expect(sourced.effectiveVisibility == .internal)

    let tagged = LettaMemoryFact(
        title: "Benign title",
        body: "benign note about the fleet",
        visibility: .public,
        tags: ["AKIAIOSFODNN7EXAMPLE"],
        source: "hub"
    )
    #expect(tagged.effectiveVisibility == .internal)
}

@Test("ingress refusal emits no start or ok telemetry")
func telemetryStaysSilentOnRefusal() async throws {
    let (root, _) = try makeScratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let recorder = RecordingTelemetryClient()
    let writer = GitBackedLettaWriter(memfsRoot: root, telemetry: recorder)
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
    }
    #expect(await recorder.names().isEmpty)
}

@Test("missing memfs refusal emits no error telemetry")
func telemetryStaysSilentWhenMemfsIsMissing() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("letta-ingress-tel-err-\(UUID().uuidString)", isDirectory: true)
    let recorder = RecordingTelemetryClient()
    let writer = GitBackedLettaWriter(memfsRoot: root, telemetry: recorder)
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(sampleFact, to: "0000aabb-1234-cccc")
    }
    #expect(await recorder.names().isEmpty)
    let blob = await recorder.snapshot().map { $0.attributes.values.joined(separator: " ") }.joined(separator: " ")
    #expect(!blob.contains(root.path))
}

/// Live ingress stays closed. The flag must not publish into an agent store.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LETTA_LIVE_E2E"] == "1"))
func liveE2ERemainsUnavailable() async throws {
    let writer = GitBackedLettaWriter()
    let fact = LettaMemoryFact(
        title: "Phase 1 live E2E",
        body: "Synthetic fixture that must not be published.",
        visibility: .internal,
        tags: ["proof"],
        source: "memorykit-test-suite"
    )
    await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
        _ = try await writer.write(fact, to: "local-4fd6a77b-6439-4f2a-8605-01e131d15536")
    }
}
