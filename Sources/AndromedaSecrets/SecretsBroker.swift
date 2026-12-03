import AndromedaDomain
import Foundation

/// Stable curtain capability IDs the broker may lease.
/// Clients see these IDs only — never raw Keychain service/account or env key names.
/// `write.too` is intentionally omitted from this slice.
public enum SecretCapabilityID: String, Sendable, CaseIterable, Hashable, Codable {
    case githubProxy = "github_proxy"
    case slackProxy = "slack_proxy"
}

/// Lease response for brokered secret access. Never carries resolved secret bytes.
public struct SecretLeaseReceipt: Sendable, Equatable {
    public let leaseID: LeaseID
    public let granted: Bool
    /// Present when a lease was issued for a known capability; nil on deny-all stubs.
    public let capability: SecretCapabilityID?

    public init(leaseID: LeaseID, granted: Bool, capability: SecretCapabilityID? = nil) {
        self.leaseID = leaseID
        self.granted = granted
        self.capability = capability
    }
}

/// Errors from lease resolve. Messages never include secret values.
public enum SecretsBrokerError: Error, Equatable, LocalizedError {
    case leaseDenied
    case leaseExpired
    case leaseUnknown
    case capabilityUnknown
    case secretUnavailable

    public var errorDescription: String? {
        switch self {
        case .leaseDenied: return "Secret lease was not granted."
        case .leaseExpired: return "Secret lease expired."
        case .leaseUnknown: return "Secret lease is unknown."
        case .capabilityUnknown: return "Secret capability is not registered."
        case .secretUnavailable: return "Secret backend could not resolve the capability."
        }
    }
}

/// Host-side secrets broker: issues short-lived leases against Keychain-backed
/// references, authorizes active leases, and resolves values only at call time.
///
/// Deny-all default (`init()`) preserves prior stub behavior for unwired runtimes.
/// A catalogued provider may grant leases after a presence probe; values are never
/// logged, cached on the receipt, or returned from `authorize` / `issueLease`.
public actor SecretsBroker {
    private struct LeaseRecord: Sendable {
        let capability: SecretCapabilityID
        let reference: SecretReference
        let expiresAt: Date
    }

    private let provider: (any SecretProviding)?
    private let catalog: [SecretCapabilityID: SecretReference]
    private let leaseTTL: TimeInterval
    private let maxActiveLeases: Int
    private let clock: @Sendable () -> Date
    private var leases: [UUID: LeaseRecord] = [:]

    /// Deny-all stub — no provider, no catalog, every authorize/issue fails closed.
    public init() {
        self.provider = nil
        self.catalog = [:]
        self.leaseTTL = 60
        self.maxActiveLeases = 32
        self.clock = { Date() }
    }

    /// Wires a secret provider and capability→Keychain catalog.
    /// Empty catalog remains fail-closed. Lease TTL must be positive and finite.
    public init(
        provider: any SecretProviding,
        catalog: [SecretCapabilityID: SecretReference],
        leaseTTL: TimeInterval = 60,
        maxActiveLeases: Int = 32,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        precondition(leaseTTL > 0 && leaseTTL.isFinite, "secret lease TTL must be positive and finite")
        precondition(maxActiveLeases > 0, "secret lease budget must be positive")
        self.provider = provider
        self.catalog = catalog
        self.leaseTTL = leaseTTL
        self.maxActiveLeases = maxActiveLeases
        self.clock = clock
    }

    /// Probes the catalogued Keychain reference and, on success, issues a short lease.
    /// Failure modes (unknown capability, missing secret, busy backend) deny without leaking values.
    public func issueLease(for capability: SecretCapabilityID) async -> SecretLeaseReceipt {
        pruneExpiredLeases()
        guard let provider, let reference = catalog[capability] else {
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        do {
            _ = try await provider.secret(for: reference)
        } catch {
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        if activeLeaseCount() >= maxActiveLeases {
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        let id = UUID()
        let expiresAt = clock().addingTimeInterval(leaseTTL)
        leases[id] = LeaseRecord(
            capability: capability,
            reference: reference,
            expiresAt: expiresAt
        )
        return SecretLeaseReceipt(leaseID: LeaseID(rawValue: id), granted: true, capability: capability)
    }

    /// Returns whether an issued lease is still active. Never resolves secret bytes.
    public func authorize(leaseID: LeaseID) -> SecretLeaseReceipt {
        guard let record = leases[leaseID.rawValue] else {
            return SecretLeaseReceipt(leaseID: leaseID, granted: false, capability: nil)
        }
        if record.expiresAt <= clock() {
            leases.removeValue(forKey: leaseID.rawValue)
            return SecretLeaseReceipt(leaseID: leaseID, granted: false, capability: record.capability)
        }
        return SecretLeaseReceipt(leaseID: leaseID, granted: true, capability: record.capability)
    }

    /// Resolves secret bytes for an active lease once, then consumes the lease.
    /// Call-time only — do not cache the returned value beyond the immediate upstream call.
    public func resolve(_ leaseID: LeaseID) async throws -> String {
        guard let provider else { throw SecretsBrokerError.leaseDenied }
        guard let record = leases[leaseID.rawValue] else { throw SecretsBrokerError.leaseUnknown }
        if record.expiresAt <= clock() {
            leases.removeValue(forKey: leaseID.rawValue)
            throw SecretsBrokerError.leaseExpired
        }
        do {
            let value = try await provider.secret(for: record.reference)
            leases.removeValue(forKey: leaseID.rawValue)
            return value
        } catch {
            throw SecretsBrokerError.secretUnavailable
        }
    }

    /// Lists curtain IDs present in the wired catalog (not proof the Keychain item exists).
    public func listedCapabilities() -> [SecretCapabilityID] {
        SecretCapabilityID.allCases.filter { catalog[$0] != nil }
    }

    private func pruneExpiredLeases() {
        let now = clock()
        leases = leases.filter { _, record in
            record.expiresAt > now
        }
    }

    private func activeLeaseCount() -> Int {
        leases.count
    }
}
