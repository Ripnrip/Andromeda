# Memory v1 remaining gates — policy receipts

**Status (2026-12-27): source policy and composition closed for the three post-acceptance gates.**
Live CloudKit account push, cross-device replica survival, and multi-host durability remain **separately gated** and are not claimed here.

Since then (2026-12-28), a separate test app has uploaded made-up memories to CloudKit's development environment: see [Tools/MemorySyncProbe](../../Tools/MemorySyncProbe/README.md). The product app still has no iCloud entitlement and never calls the upload.

Companion proofs: [installed acceptance](memory-v1-acceptance.md) (local single-host **PASSED** 2026-12-17, repeated and signed off for one Mac 2026-12-27) · [testing runbook](memory-v1-testing-pass.md).

## Gate matrix

| Gate | Closed as | Evidence | Still open |
| --- | --- | --- | --- |
| Privacy / egress | **Policy-closed** | `MemoryV1RemainingGatesTests` + existing `MemoryV1PrivacyTests` / `MemoryV1SyncMetadataTests` | Live CK account / entitlement push |
| Replication / fanout | **Local-only / fanout-disabled** | Installed retain leaves `materializedPath` nil; knowledge-sync observe-only; `syncDisabled` zero transport | Live replica activation, knowledge-sync invoke |
| `infer.write` alias provenance | **Installed encoding closed (scratch + protocol)** | `MemoryV1InstalledEncoding.inferAliasDeprecated` persists `infer.write` / `infer-write`; scratch reopen + verify-existing | Operator live pass on signed Home with `--encoding inferAliasDeprecated` (optional confirmation) |

## What these receipts prove

1. **Egress policy** — cloak, credential, `private`, and `internal` rows never reach a scripted CloudKit transport; exportable `public` rows emit only the four allowlisted wire fields (`metadataVersion`, `createdAt`, `narrative`, `visibility`).
2. **Fanout disabled** — the installed synthetic retain path writes a private local row with no projection path; `skill.knowledge-sync` remains an observe plan with no invoke payload; disabled sync throws `syncDisabled` with zero lookups/saves.
3. **Alias provenance** — installed exercise with `encoding: inferAliasDeprecated` stores ADR client semantics (`provenance = infer.write`, leading tag `infer-write`), stays private, and survives a scratch reopen + `verify-existing` across distinct launch IDs. Historical request bytes without `encoding` still decode as `capabilityCheck`.

## What they deliberately do not prove

- A real CloudKit private-database account, entitlements, or network round-trip.
- Remediation of legacy remote metadata (still blocked by `remoteMetadataRequiresRemediation`).
- Cross-device or multi-host replica survival.
- Knowledge-sync destination invoke/fan-out (still 📐).
- That `infer.write` is inference or a client menu item — it remains a deprecated episodic-store alias.

## Focused verification

```console
swift test --package-path Packages/MemoryKit --filter MemoryV1RemainingGatesTests
swift test --package-path Packages/MemoryKit --filter MemoryV1InstalledCapabilityTests
swift test --package-path Packages/MemoryKit --filter MemoryV1PrivacyTests
swift test --package-path Packages/MemoryKit --filter MemoryV1SyncMetadataTests
```

These filters are source/composition receipts. They are not an installed signed-app ceremony and do not authorize enabling product CloudKit sync.
