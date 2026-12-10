# SecretsBroker Keychain leases

**Status:** source authored; focused `AndromedaSecretsTests` added, including overlapping `resolve`. Swift toolchain absent on this cloud agent — CI must run `swift test --filter SecretsBrokerTests`.

## Scope

Additive broker surface over existing `SecretProviding` / Keychain lookup:

- Curtain IDs: `github_proxy`, `slack_proxy` only (`write.too` omitted).
- `issueLease` / `authorize` / one-shot `resolve`. The lease is removed before the provider await, so overlapping `resolve` cannot return the secret twice. A provider error does not restore the lease.
- Deny-all `SecretsBroker()` preserved for unwired runtime composition.
- Receipts never carry secret bytes.

## Non-goals

- MCP hub spawn-time env injection (next slice for pillar 2 secrets cutover).
- Migrating `CuratedToolBroker` onto leases.
- OpenAI-compat LLM proxy routes (pillar 4 follow-up).
- Skill invoke surface (observe remains the shipped SkillRegistry contract).

## ADR

[ADR-0020](../adr/ADR-0020-secrets-broker-leases.md)
