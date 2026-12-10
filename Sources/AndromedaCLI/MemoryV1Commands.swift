import ArgumentParser
import Foundation
import MemoryKit

/// The root must register this command explicitly; it never opens a store or starts an app.
struct MemoryV1Command: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory-v1",
        abstract: "Authorized installed-memory capability protocol over the authenticated local app transport."
    )

    @Flag(name: .long, help: "Explicitly authorize this one bounded capability request; not an authentication credential.")
    var authorize = false

    @Option(name: .long, help: "Base64 versioned request. Contains only opaque continuity IDs and trusted identity expectations.")
    var request: String

    /// Connects only to the running attested app's same-user Unix socket; never opens a store or launches an app.
    func run() async throws {
        let capability: (any MemoryV1InstalledClient)? = MemoryV1UnixClient.forCurrentUser()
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

/// Explicit operator CLI for one-time store-identity sidecar provisioning and read-only pin inspection.
/// Never starts an app, mutates SQLite tables, or silently creates metadata during inspection.
struct MemoryV1StoreCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory-v1-store",
        abstract: "Explicit store-identity sidecar provisioning and read-only pin inspection for installed memory.",
        subcommands: [
            Provision.self,
            InspectPin.self,
        ]
    )

    struct Provision: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "provision",
            abstract: "Explicitly provision a version-1 NSStoreUUID-pinned identity sidecar once for an existing store."
        )

        @Option(name: .long, help: "Path to the existing on-disk SwiftData/CoreData store file.")
        var storePath: String

        func run() async throws {
            let response = MemoryV1StoreCommandRunner.provision(
                storeURL: URL(fileURLWithPath: storePath)
            )
            try MemoryV1StoreCommandRunner.printAndExit(response)
        }
    }

    struct InspectPin: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "inspect-pin",
            abstract: "Read-only inspection of the store's verified sidecar pin and optional signed app bundle."
        )

        @Option(name: .long, help: "Path to the existing on-disk SwiftData/CoreData store file.")
        var storePath: String

        @Option(name: .long, help: "Optional path to a signed .app bundle to verify and report revision + binarySHA256.")
        var appBundle: String?

        @Option(name: .long, help: "Expected CFBundleIdentifier when verifying --app-bundle.")
        var bundleID: String = "com.andromeda.home"

        func run() async throws {
            let response = MemoryV1StoreCommandRunner.inspectPin(
                storeURL: URL(fileURLWithPath: storePath),
                appBundleURL: appBundle.map { URL(fileURLWithPath: $0) },
                expectedBundleIdentifier: bundleID
            )
            try MemoryV1StoreCommandRunner.printAndExit(response)
        }
    }
}

/// Sanitized machine response for `andromeda memory-v1-store` subcommands.
struct MemoryV1StoreCommandResponse: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case pass, notReady, fail }

    let version: Int
    let status: Status
    let failure: MemoryV1InstalledFailure?
    let storeID: UUID?
    let backingStoreUUID: UUID?
    let build: MemoryV1RunningBuild?

    init(
        status: Status,
        failure: MemoryV1InstalledFailure? = nil,
        storeID: UUID? = nil,
        backingStoreUUID: UUID? = nil,
        build: MemoryV1RunningBuild? = nil
    ) {
        version = 1
        self.status = status
        self.failure = failure
        self.storeID = storeID
        self.backingStoreUUID = backingStoreUUID
        self.build = build
    }
}

/// Pure testable runners for `andromeda memory-v1-store`.
enum MemoryV1StoreCommandRunner {
    static func provision(
        storeURL: URL,
        storeID: UUID = UUID(),
        backingUUIDReader: MemoryV1StoreIdentityStore.BackingUUIDReader = MemoryV1StoreIdentityStore.defaultBackingStoreUUID
    ) -> MemoryV1StoreCommandResponse {
        do {
            let record = try MemoryV1StoreIdentityStore.provision(
                for: storeURL,
                storeID: storeID,
                backingUUIDReader: backingUUIDReader
            )
            return .init(
                status: .pass,
                storeID: record.storeID,
                backingStoreUUID: record.backingStoreUUID
            )
        } catch let failure as MemoryV1InstalledFailure {
            return .init(status: .fail, failure: failure)
        } catch {
            return .init(status: .fail, failure: .storageUnavailable)
        }
    }

    static func inspectPin(
        storeURL: URL,
        appBundleURL: URL? = nil,
        expectedBundleIdentifier: String? = "com.andromeda.home",
        backingUUIDReader: MemoryV1StoreIdentityStore.BackingUUIDReader = MemoryV1StoreIdentityStore.defaultBackingStoreUUID,
        verifyBundle: (URL, String?) throws -> MemoryV1RunningBuild = MemoryV1BuildAttestation.verifyBundle
    ) -> MemoryV1StoreCommandResponse {
        do {
            guard let record = try MemoryV1StoreIdentityStore.loadRecord(
                for: storeURL,
                backingUUIDReader: backingUUIDReader
            ) else {
                return .init(status: .notReady, failure: .notReady)
            }
            let verifiedBuild: MemoryV1RunningBuild?
            if let appBundleURL {
                verifiedBuild = try verifyBundle(appBundleURL, expectedBundleIdentifier)
            } else {
                verifiedBuild = nil
            }
            return .init(
                status: .pass,
                storeID: record.storeID,
                backingStoreUUID: record.backingStoreUUID,
                build: verifiedBuild
            )
        } catch let failure as MemoryV1InstalledFailure {
            let status: MemoryV1StoreCommandResponse.Status = failure == .notReady ? .notReady : .fail
            return .init(status: status, failure: failure)
        } catch {
            return .init(status: .fail, failure: .storageUnavailable)
        }
    }

    static func printAndExit(_ response: MemoryV1StoreCommandResponse) throws {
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
        case .fail: throw ExitCode.failure
        }
    }
}
