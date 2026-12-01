import ArgumentParser
import Foundation
import MemoryKit

/// The root must register this command explicitly; it never opens a store or starts an app.
struct MemoryV1Command: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory-v1",
        abstract: "Authorized installed-memory capability protocol; unavailable until app-session composition."
    )

    @Flag(name: .long, help: "Explicitly authorize this one bounded capability request; not an authentication credential.")
    var authorize = false

    @Option(name: .long, help: "Base64 versioned request. Contains only opaque continuity IDs and trusted identity expectations.")
    var request: String

    /// Accepts no ambient credentials, default store, checkout revision or ephemeral proof fallback.
    func run() async throws {
        // Integration hook: replace the explicit unavailable connector only after a trusted,
        // finite app-owned IPC client exists. Do not construct MemoryKit storage in this command.
        let capability: (any MemoryV1InstalledClient)? = nil
        let response = await MemoryV1CommandRunner.run(
            encodedRequest: request, authorized: authorize, capability: capability
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(response), as: UTF8.self))
        } catch {
            throw ExitCode.failure
        }
        switch response.status {
        case .pass: return
        case .notReady: throw ExitCode(2)
        case .blocked: throw ExitCode(3)
        case .fail: throw ExitCode.failure
        }
    }
}

/// Versioned machine protocol. A transport/status success alone cannot create an observation.
struct MemoryV1CommandResponse: Codable, Sendable {
    enum Status: String, Codable, Sendable { case pass, notReady, blocked, fail }
    let version: Int
    let status: Status
    let failure: MemoryV1InstalledFailure?
    let observation: MemoryV1InstalledObservation?

    /// Keeps success/failure mutually exclusive at construction and carries no raw diagnostics.
    init(status: Status, failure: MemoryV1InstalledFailure? = nil,
         observation: MemoryV1InstalledObservation? = nil) {
        version = 1
        self.status = status
        self.failure = failure
        self.observation = observation
    }
}

/// Pure decoding plus an explicitly injected actual app capability; no static mutable connector.
enum MemoryV1CommandRunner {
    /// Limits input before allocation and checks opt-in before any app capability call.
    static func run(encodedRequest: String, authorized: Bool,
                    capability: (any MemoryV1InstalledClient)?) async -> MemoryV1CommandResponse {
        guard authorized else { return .init(status: .blocked, failure: .unauthorized) }
        guard encodedRequest.utf8.count <= 16_384,
              let bytes = Data(base64Encoded: encodedRequest), bytes.count <= 12_288 else {
            return .init(status: .blocked, failure: .invalidRequest)
        }
        let request: MemoryV1InstalledRequest
        do {
            request = try JSONDecoder().decode(MemoryV1InstalledRequest.self, from: bytes)
            try request.validate()
        } catch let failure as MemoryV1InstalledFailure {
            return .init(status: .blocked, failure: failure)
        } catch {
            return .init(status: .blocked, failure: .invalidRequest)
        }
        guard let capability else { return .init(status: .notReady, failure: .notReady) }
        do {
            let observation = try await capability.perform(request)
            return .init(status: .pass, observation: observation)
        } catch is CancellationError {
            return .init(status: .blocked, failure: .cancelled)
        } catch let failure as MemoryV1InstalledFailure {
            let status: MemoryV1CommandResponse.Status
            switch failure {
            case .notReady: status = .notReady
            case .unauthorized, .stopped, .cancelled: status = .blocked
            case .invalidRequest, .identityMismatch, .receiptMismatch, .existingMemoryMissing,
                 .restartNotObserved, .busy, .storageUnavailable, .ambiguousWrite, .unsupportedVersion:
                status = .fail
            }
            return .init(status: status, failure: failure)
        } catch {
            return .init(status: .fail, failure: .storageUnavailable)
        }
    }
}
