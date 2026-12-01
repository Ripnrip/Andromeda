import Foundation
import Testing
@testable import MemoryKit

@Suite("Memory legacy ingress admission")
struct MemoryV1IngressAdmissionTests {
    /// Both default and injected runners remain unavailable until a separately reviewed execution
    /// capability exists. Existing scratch bytes and directory membership must remain unchanged.
    @Test func refusedBeforeAnyMutationOrRunnerCall() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("sentinel")
        let original = Data("synthetic-scratch-original".utf8)
        try original.write(to: marker)
        let runner = ForbiddenRunner()
        let writers = [
            GitBackedLettaWriter(memfsRoot: root),
            GitBackedLettaWriter(memfsRoot: root, runner: runner)
        ]
        let fact = LettaMemoryFact(title: "Synthetic", body: "Private scratch fixture", visibility: .private, source: "test")
        for writer in writers {
            await #expect(throws: LettaIngressError.executionCapabilityUnavailable) {
                try await writer.write(fact, to: "aaaaaaaa-bbbb-cccc")
            }
            #expect(try Data(contentsOf: marker) == original)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["sentinel"])
        }
        #expect(await runner.calls == 0)
    }

    /// A fail-if-called actor supplies no native process, Git repository, interpreter or network access.
    private actor ForbiddenRunner: ProcessRunning {
        private(set) var calls = 0
        func run(executable: String, arguments: [String], workingDirectory: URL?) async throws -> ProcessRunResult {
            calls += 1
            Issue.record("Refused ingress reached execution")
            throw LettaIngressError.executionCapabilityUnavailable
        }
    }
}
