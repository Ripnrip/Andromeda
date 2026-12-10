import AndromedaDomain
import Foundation

#if canImport(OSLog)
import OSLog
#endif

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
public enum SecretsBrokerError: Error, Equatable, Sendable, LocalizedError {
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

    #if canImport(OSLog)
    private let logger = Logger(subsystem: "com.andromeda.secrets", category: "broker")
    #endif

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
            logDecision("🔐 issueLease denied", capability: capability, detail: "uncatalogued_or_deny_all")
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        do {
            _ = try await provider.secret(for: reference)
        } catch {
            logDecision("🔐 issueLease denied", capability: capability, detail: "probe_failed")
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        if activeLeaseCount() >= maxActiveLeases {
            logDecision("🔐 issueLease denied", capability: capability, detail: "budget_exhausted")
            return SecretLeaseReceipt(leaseID: LeaseID(rawValue: UUID()), granted: false, capability: capability)
        }
        let id = UUID()
        let expiresAt = clock().addingTimeInterval(leaseTTL)
        leases[id] = LeaseRecord(
            capability: capability,
            reference: reference,
            expiresAt: expiresAt
        )
        logDecision("🔐 issueLease granted", capability: capability, detail: "ok")
        return SecretLeaseReceipt(leaseID: LeaseID(rawValue: id), granted: true, capability: capability)
    }

    /// Returns whether an issued lease is still active. Never resolves secret bytes.
    public func authorize(leaseID: LeaseID) -> SecretLeaseReceipt {
        guard let record = leases[leaseID.rawValue] else {
            logDecision("🔐 authorize denied", capability: nil, detail: "unknown_lease")
            return SecretLeaseReceipt(leaseID: leaseID, granted: false, capability: nil)
        }
        if record.expiresAt <= clock() {
            leases.removeValue(forKey: leaseID.rawValue)
            logDecision("🔐 authorize denied", capability: record.capability, detail: "expired")
            return SecretLeaseReceipt(leaseID: leaseID, granted: false, capability: record.capability)
        }
        logDecision("🔐 authorize granted", capability: record.capability, detail: "active")
        return SecretLeaseReceipt(leaseID: leaseID, granted: true, capability: record.capability)
    }

    /// Resolves secret bytes for an active lease once.
    ///
    /// The record is removed before the provider is awaited. A second overlapping
    /// call throws `leaseUnknown` and does not receive bytes. If the provider
    /// throws, the lease stays consumed and the error is `secretUnavailable`;
    /// retry with a new `issueLease`. Call-time only — do not cache the returned
    /// value beyond the immediate upstream call.
    public func resolve(_ leaseID: LeaseID) async throws -> String {
        guard let provider else {
            logDecision("🔐 resolve denied", capability: nil, detail: "deny_all")
            throw SecretsBrokerError.leaseDenied
        }
        // Consume before the suspension. Actor reentrancy would otherwise let a
        // second resolve pass the same checks and return the secret too.
        guard let record = leases.removeValue(forKey: leaseID.rawValue) else {
            logDecision("🔐 resolve denied", capability: nil, detail: "unknown_lease")
            throw SecretsBrokerError.leaseUnknown
        }
        if record.expiresAt <= clock() {
            logDecision("🔐 resolve denied", capability: record.capability, detail: "expired")
            throw SecretsBrokerError.leaseExpired
        }
        do {
            let value = try await provider.secret(for: record.reference)
            logDecision("🔐 resolve ok", capability: record.capability, detail: "consumed")
            return value
        } catch {
            logDecision("🔐 resolve denied", capability: record.capability, detail: "backend_unavailable")
            throw SecretsBrokerError.secretUnavailable
        }
    }

    /// Privacy-safe decision log: curtain ID + outcome only — never secret bytes or Keychain refs.
    private func logDecision(_ event: String, capability: SecretCapabilityID?, detail: String) {
        #if canImport(OSLog)
        let cap = capability?.rawValue ?? "none"
        logger.info("\(event, privacy: .public) capability=\(cap, privacy: .public) detail=\(detail, privacy: .public)")
        #endif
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
