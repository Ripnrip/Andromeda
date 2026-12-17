import Foundation
import Testing
@testable import MemoryKit

@Suite("LocalProcessRunner")
struct LocalProcessRunnerTests {

    /// Admitted native leaf only. Overflow must return after teardown, not hang on a full pipe.
    /// Interpreters stay outside this runner; exact truncated success is not the contract.
    @Test("Large stdout does not deadlock (pipe drain before wait)")
    func largeStdoutDoesNotDeadlock() async {
        let runner = LocalProcessRunner(
            timeoutSeconds: 5,
            maximumOutputBytes: 2_000_000,
            trustedExecutablePaths: ["/usr/bin/yes"]
        )
        await #expect(throws: LocalProcessRunnerError.outputLimitExceeded) {
            try await runner.run(
                executable: "/usr/bin/yes",
                arguments: [],
                workingDirectory: nil
            )
        }
    }

    /// `/bin/sleep` is an admitted native leaf for this test. An unadmitted path must not
    /// satisfy the assertion by failing closed before a child exists.
    @Test("Timeout terminates hung child")
    func timeoutTerminatesHungProcess() async {
        let runner = LocalProcessRunner(
            timeoutSeconds: 0.25,
            trustedExecutablePaths: ["/bin/sleep"]
        )
        await #expect(throws: LocalProcessRunnerError.timedOut(seconds: 0.25)) {
            try await runner.run(
                executable: "/bin/sleep",
                arguments: ["30"],
                workingDirectory: nil
            )
        }
    }
}
