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
}
