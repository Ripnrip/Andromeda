# ADR-0020 — SecretsBroker capability leases

**Status:** Accepted  
**Date:** 2026-12-03  
**Related:** BIN-43 lane, `docs/plans/SHARED-MCP-HUB.md` §3 Phase 3, ADR-0019

## Context

`SecretsBroker` was a deny-all stub (`authorize` always `granted: false`) while
`SecretProviding` / macOS Keychain lookup already resolved host-held tokens for
`CuratedToolBroker`. MCP hub config still rejects secret-looking environment keys
until the broker can inject at spawn time. Clients must never see raw Keychain
references or secret bytes — only curtain IDs (`github_proxy`, `slack_proxy`).

## Decision

Evolve `SecretsBroker` (additive API) to:

1. Keep `SecretsBroker()` as a deny-all default (runtime composition unchanged).
2. Accept an injected `SecretProviding` + capability→`SecretReference` catalog.
3. `issueLease(for:)` probes presence via the provider, then records a short-lived
   lease without returning secret bytes.
4. `authorize(leaseID:)` reports whether the lease is still active.
5. `resolve(leaseID:)` removes the lease before awaiting the provider, then
   returns secret bytes to that caller only. An overlapping `resolve` throws
   `leaseUnknown` and does not receive bytes. A provider error throws
   `secretUnavailable` and does not restore the lease.
6. Bound active leases and require a positive finite TTL.
7. Omit `write.too` from this slice.

`SecretLeaseReceipt` gains an optional `capability` field (nil on deny stubs).

## Consequences

- Unlocks MCP hub Phase 3 host-side injection work without putting tokens in
  client configs; hub wiring remains a follow-up.
- Does not replace `CuratedToolBroker`'s direct `SecretProviding` path in this
  slice; migration onto leases is follow-up integrator work (see PR #113 read-policy
  integration packet).
- Does not register live client capabilities or change MCP hub validation yet.
- A resolve attempt consumes the lease whether the provider returns or throws.
  Retry is a new `issueLease`.
