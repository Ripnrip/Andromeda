import AndromedaDomain
import Foundation
import Testing
@testable import AndromedaSecrets

/// SecretsBroker Keychain-lease slice — presence probe, authorize, one-shot resolve.
@Suite("AndromedaSecrets.SecretsBroker")
struct SecretsBrokerTests: Sendable {
    private let github = SecretReference(service: "andromeda.github", account: "token")
    private let slack = SecretReference(service: "andromeda.slack", account: "token")

    @Test("deny-all stub never grants")
    func denyAllStubNeverGrants() async {
        let broker = SecretsBroker()
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == false)
        #expect(issued.capability == .githubProxy)

        let auth = await broker.authorize(leaseID: issued.leaseID)
        #expect(auth.granted == false)

        await #expect(throws: SecretsBrokerError.leaseDenied) {
            _ = try await broker.resolve(issued.leaseID)
        }
        #expect(await broker.listedCapabilities().isEmpty)
    }

    @Test("issueLease grants when Keychain reference resolves")
    func issueLeaseGrantsWhenPresent() async {
        let provider = InMemorySecretProvider(values: [github: "gh-secret-value"])
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: github],
            leaseTTL: 30
        )
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == true)
        #expect(issued.capability == .githubProxy)

        let auth = await broker.authorize(leaseID: issued.leaseID)
        #expect(auth.granted == true)
        #expect(auth.capability == .githubProxy)
        #expect(await broker.listedCapabilities() == [.githubProxy])
    }

    @Test("issueLease denies missing Keychain reference")
    func issueLeaseDeniesMissing() async {
        let provider = InMemorySecretProvider(values: [:])
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: github])
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == false)
    }

    @Test("issueLease denies uncatalogued capability")
    func issueLeaseDeniesUncatalogued() async {
        let provider = InMemorySecretProvider(values: [github: "x"])
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: github])
        let issued = await broker.issueLease(for: .slackProxy)
        #expect(issued.granted == false)
        #expect(issued.capability == .slackProxy)
    }

    @Test("resolve returns value once then consumes lease")
    func resolveIsOneShot() async throws {
        let provider = InMemorySecretProvider(values: [
            github: "gh-secret-value",
            slack: "slack-secret-value",
        ])
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: github, .slackProxy: slack]
        )
        let issued = await broker.issueLease(for: .slackProxy)
        #expect(issued.granted == true)

        let value = try await broker.resolve(issued.leaseID)
        #expect(value == "slack-secret-value")

        let after = await broker.authorize(leaseID: issued.leaseID)
        #expect(after.granted == false)

        await #expect(throws: SecretsBrokerError.leaseUnknown) {
            _ = try await broker.resolve(issued.leaseID)
        }
    }

    @Test("authorize and resolve fail after TTL")
    func leaseExpires() async throws {
        final class ClockBox: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_000)
        }
        let box = ClockBox()
        let provider = InMemorySecretProvider(values: [github: "gh-secret-value"])
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: github],
            leaseTTL: 10,
            clock: { box.now }
        )
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == true)
        #expect(await broker.authorize(leaseID: issued.leaseID).granted == true)

        box.now = box.now.addingTimeInterval(11)
        #expect(await broker.authorize(leaseID: issued.leaseID).granted == false)

        // Re-issue then expire without authorize prune, so resolve reports expiry.
        let second = await broker.issueLease(for: .githubProxy)
        #expect(second.granted == true)
        box.now = box.now.addingTimeInterval(11)
        await #expect(throws: SecretsBrokerError.leaseExpired) {
            _ = try await broker.resolve(second.leaseID)
        }
    }

    @Test("active lease budget is bounded")
    func leaseBudgetBounded() async {
        let provider = InMemorySecretProvider(values: [github: "gh-secret-value"])
        let broker = SecretsBroker(
            provider: provider,
            catalog: [.githubProxy: github],
            maxActiveLeases: 1
        )
        let first = await broker.issueLease(for: .githubProxy)
        #expect(first.granted == true)
        let second = await broker.issueLease(for: .githubProxy)
        #expect(second.granted == false)
    }

    @Test("receipt never echoes secret material")
    func receiptHasNoSecretBytes() async {
        let secret = "super-secret-token-value"
        let provider = InMemorySecretProvider(values: [github: secret])
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: github])
        let issued = await broker.issueLease(for: .githubProxy)
        let auth = await broker.authorize(leaseID: issued.leaseID)
        let issuedDump = String(describing: issued)
        let authDump = String(describing: auth)
        #expect(!issuedDump.contains(secret))
        #expect(!authDump.contains(secret))
    }

    /// Two overlapping resolves must not both receive the secret. The provider
    /// suspends after the issue probe, so the first resolve is parked inside
    /// `secret(for:)` while the second call enters the actor. Removing the lease
    /// only after that await lets both calls return the value.
    @Test("overlapping resolve returns the secret once")
    func overlappingResolveReturnsSecretOnce() async throws {
        let secret = "one-shot-secret"
        let provider = SuspendingSecretProvider(value: secret)
        defer { provider.releaseAll() }
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: github])
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == true)

        let first = Task { try await broker.resolve(issued.leaseID) }
        let firstParked = try await waitUntil { provider.parkedCount() == 1 }
        #expect(firstParked)

        let secondDone = FlagBox()
        let second = Task { () -> OverlapResolve in
            defer { secondDone.mark() }
            do {
                return .secret(try await broker.resolve(issued.leaseID))
            } catch let error as SecretsBrokerError {
                return .denied(error)
            } catch {
                return .unexpected
            }
        }
        let secondObserved = try await waitUntil {
            provider.parkedCount() >= 2 || secondDone.isSet()
        }
        #expect(secondObserved)
        // The in-flight grant is already consumed, so authorize must deny
        // before the parked read is released.
        #expect(await broker.authorize(leaseID: issued.leaseID).granted == false)

        provider.releaseAll()
        let secondResult = await second.value
        let firstValue = try await first.value
        #expect(firstValue == secret)
        #expect(provider.readCount() == 2)
        #expect(secondResult == .denied(.leaseUnknown))
        #expect(await broker.authorize(leaseID: issued.leaseID).granted == false)
    }

    /// A provider failure consumes the lease too. Leaving it in the map would
    /// allow another resolve to replay the same grant.
    @Test("failed resolve consumes the lease")
    func failedResolveConsumesLease() async {
        let provider = FailingAfterProbeProvider()
        let broker = SecretsBroker(provider: provider, catalog: [.githubProxy: github])
        let issued = await broker.issueLease(for: .githubProxy)
        #expect(issued.granted == true)

        await #expect(throws: SecretsBrokerError.secretUnavailable) {
            _ = try await broker.resolve(issued.leaseID)
        }
        #expect(await broker.authorize(leaseID: issued.leaseID).granted == false)
        await #expect(throws: SecretsBrokerError.leaseUnknown) {
            _ = try await broker.resolve(issued.leaseID)
        }
    }
}

/// Suspends reads after the issue probe so two `resolve` calls can overlap.
/// `@unchecked Sendable` because `NSLock` guards the counters and continuations.
/// `releaseAll` takes waiters under the lock and resumes each once; a suspend
/// that arrives after release resumes immediately instead of parking forever.
private final class SuspendingSecretProvider: SecretProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let value: String
    private var reads = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var released = false

    init(value: String) {
        self.value = value
    }

    func secret(for _: SecretReference) async throws -> String {
        let suspend = lock.withLock { () -> Bool in
            reads += 1
            return reads > 1
        }
        if suspend {
            await withCheckedContinuation { continuation in
                let resumeNow = lock.withLock { () -> Bool in
                    if released { return true }
                    waiters.append(continuation)
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        }
        return value
    }

    func parkedCount() -> Int {
        lock.withLock { waiters.count }
    }

    func readCount() -> Int {
        lock.withLock { reads }
    }

    func releaseAll() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            released = true
            let copy = waiters
            waiters.removeAll()
            return copy
        }
        for waiter in pending {
            waiter.resume()
        }
    }
}

/// Probe succeeds once so `issueLease` can grant; every later read throws.
/// `@unchecked Sendable` because `NSLock` guards the read counter.
private final class FailingAfterProbeProvider: SecretProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0

    func secret(for _: SecretReference) async throws -> String {
        let n = lock.withLock { () -> Int in
            reads += 1
            return reads
        }
        if n == 1 { return "probe-ok" }
        throw SecretProviderError.backendUnavailable("unavailable")
    }
}

/// Cross-task flag. `@unchecked Sendable` because `NSLock` guards `set`.
private final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var set = false

    func mark() {
        lock.withLock { set = true }
    }

    func isSet() -> Bool {
        lock.withLock { set }
    }
}

/// One overlapping resolve's outcome. `SecretsBrokerError` is `Sendable`, so the
/// task can return this across the test's await without erasing the broker error.
private enum OverlapResolve: Sendable, Equatable {
    case secret(String)
    case denied(SecretsBrokerError)
    case unexpected
}

/// Poll until `condition` is true, or about two seconds have passed.
private func waitUntil(
    _ condition: @Sendable @escaping () -> Bool,
    attempts: Int = 200
) async throws -> Bool {
    for _ in 0..<attempts {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
