import AndromedaSecrets
import Foundation

/// Typed failure surfaced by `HubSecretLeaseInjector` without exposing secret
/// bytes or Keychain service/account references.
public enum HubSecretLeaseInjectionError: Error, Equatable, Sendable {
    case denied(capability: SecretCapabilityID, reason: HubSecretLeaseFailureReason)
}

/// Resolves one-shot `SecretsBroker` leases into a spawn-scoped environment
/// dictionary for a single upstream process launch (ADR-0020 / ADR-0021).
///
/// Resolved values live only in the returned dictionary and are passed straight
/// to `UpstreamProcessHosting.launch(...)`. Nothing is cached across spawns, and
/// partial failures abort before launch without leaving unused leases active.
public struct HubSecretLeaseInjector: Sendable {
    private let broker: SecretsBroker

    public init(broker: SecretsBroker = SecretsBroker()) {
        self.broker = broker
    }

    /// Issues and consumes one fresh lease per declared `HubSecretBinding`.
    /// Secret-free servers return `.success([:])` without contacting the broker.
    public func resolveEnvironment(
        for server: HubServerConfig,
        telemetry: HubTelemetry
    ) async -> Result<[String: String], HubSecretLeaseInjectionError> {
        guard !server.secretBindings.isEmpty else {
            return .success([:])
        }

        var injected: [String: String] = [:]
        injected.reserveCapacity(server.secretBindings.count)

        for binding in server.secretBindings {
            guard !Task.isCancelled else {
                telemetry.event(.secretLeaseDenied(
                    serverID: server.id,
                    capability: binding.capability,
                    reason: .secretUnavailable
                ))
                return .failure(.denied(capability: binding.capability, reason: .secretUnavailable))
            }

            let receipt = await broker.issueLease(for: binding.capability)
            guard receipt.granted else {
                telemetry.event(.secretLeaseDenied(
                    serverID: server.id,
                    capability: binding.capability,
                    reason: .leaseDenied
                ))
                return .failure(.denied(capability: binding.capability, reason: .leaseDenied))
            }

            let value: String
            do {
                value = try await broker.resolve(receipt.leaseID)
            } catch let error as SecretsBrokerError {
                let reason = Self.failureReason(for: error)
                telemetry.event(.secretLeaseDenied(
                    serverID: server.id,
                    capability: binding.capability,
                    reason: reason
                ))
                return .failure(.denied(capability: binding.capability, reason: reason))
            } catch {
                telemetry.event(.secretLeaseDenied(
                    serverID: server.id,
                    capability: binding.capability,
                    reason: .secretUnavailable
                ))
                return .failure(.denied(capability: binding.capability, reason: .secretUnavailable))
            }

            guard Self.isValidEnvironmentValue(value) else {
                telemetry.event(.secretLeaseDenied(
                    serverID: server.id,
                    capability: binding.capability,
                    reason: .invalidSecretValue
                ))
                return .failure(.denied(capability: binding.capability, reason: .invalidSecretValue))
            }

            injected[binding.environmentKey] = value
            telemetry.event(.secretLeaseInjected(
                serverID: server.id,
                capability: binding.capability,
                environmentKey: binding.environmentKey
            ))
        }

        return .success(injected)
    }

    private static func failureReason(for error: SecretsBrokerError) -> HubSecretLeaseFailureReason {
        switch error {
        case .leaseDenied: return .leaseDenied
        case .leaseExpired: return .leaseExpired
        case .leaseUnknown: return .leaseUnknown
        case .capabilityUnknown: return .capabilityUnknown
        case .secretUnavailable: return .secretUnavailable
        }
    }

    /// Rejects empty values and embedded NUL bytes (POSIX `execve` truncates env strings at NUL).
    private static func isValidEnvironmentValue(_ value: String) -> Bool {
        !value.isEmpty && !value.utf8.contains(0)
    }
}
