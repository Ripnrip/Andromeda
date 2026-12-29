# ADR: Versioned minimized memory export metadata

- Date: 2026-11-30
- Status: Source policy implemented; deployment, remote schema promotion, remediation and replication activation remain separately gated.
- Scope: Local capture privacy/cancellation and one-way logical-record export. No local model, journal or persisted configuration format change.

## Context

An exportable visibility label is not proof that either content or metadata is safe to export. Capture previously accepted that label without content forcing. The replica writer also copied local operational attribution and filesystem metadata, then saved a fetched remote record whose unknown or stale fields could survive the local policy check.

Removing fields from a populated remote record, replacing that record, changing identity, or purging a replica is a remote-state migration. None is authorized merely by introducing a smaller serializer. Skipping a restricted local row does not revoke an older replica.

## Decision

### Capture remains a local, durable boundary

The existing `storeMemory` signature and persisted `AnimaEpisodicRecord` schema remain unchanged. Capture applies the existing `VisibilityFilter` to narrative, tags and local attribution before insertion. Credential assignments, prefixed configuration keys and cloak markers force `internal`, even with an explicit `public` or `friends` suggestion. Unknown/missing visibility remains `private`. Tags and provenance retain their local values and existing write-kind conventions; no new persisted kind field is introduced.

Cancellation is checked before work and before insertion, and `CancellationError` is preserved from storage. The proven operation-local explicit-save contexts, rollback and precommit cancellation in storage are retained. Following a successful insert, sealing and returning the durable ID perform no suspension or cancellation check: cancellation must not manufacture a failure after an accepted local commit. Capture diagnostics accept only a finite outcome category and a fixed operation count; narratives, hashes, durable IDs, seals and arbitrary error descriptions are not logged or printed.

Legacy string-carrying storage error cases remain source-compatible. Production fetch/mutation bridges fill them with constant reasons only, and public error descriptions ignore arbitrary legacy associated strings. This does not make unrelated callers' debug rendering of arbitrary constructed errors safe.

### Wire metadata version 1

The record type and opaque record ID remain unchanged. The complete allowlist of application user fields is:

| Key | Type | Meaning |
| --- | --- | --- |
| `metadataVersion` | Integer, exactly `1` | Explicit user-field contract version |
| `createdAt` | Date | Original captured event time |
| `narrative` | String | Explicitly exportable content from the checked immutable snapshot |
| `visibility` | String | Normalized `public` or `friends` classification |

There are no optional user fields. A save is skipped when all four already match. Each permitted save overwrites all four fields from the immutable local snapshot. The record ID provides replay identity; local content hashes and seals are not extra wire metadata. `project`, `agent`, `provenance`, `tags` and `materializedPath` are local-only and are never copied to user fields. No substituted hash of operational attribution is exported either.

CloudKit-managed system identity, version/change-tag and account metadata are outside the application user-field schema. They are not fabricated, stripped or represented as anonymous. Records carrying parent/share references are refused rather than silently carrying a remote relationship forward. Encrypted user fields and pending encrypted changes are also refused; encryption alone does not authorize exporting extra metadata.

All local textual fields remain inputs to conservative credential/cloak classification, including fields omitted from the wire. Metadata omission cannot weaken the established prefixed-credential regressions. The same value snapshot is reclassified again immediately before save, after lookup/prerequisite suspension. This is snapshot consistency, not a transactional revocation barrier against a policy change during transport. The narrative is user content, not an automatically sanitized projection of arbitrary prose; this ADR does not claim general-purpose personal-data detection.

### Explicit migration and compatibility state machine

No local database/schema or persisted configuration migration is required. Existing local values remain untouched. The remote user-field migration is deliberately **blocked unless already compatible**, not silently executed:

| Observed record | Source behavior | Mutation authorization |
| --- | --- | --- |
| Explicit missing-item lookup result | Create the same opaque record identity with the four version-1 fields | Normal new-record export only |
| Existing record with no user fields, no pending unallowlisted changes, no encrypted values/changes and no parent/share | Add the four fields | Additive empty-shell adoption only; no old application field is removed or replaced |
| Version 1, exactly the four allowlisted fields, no extra/pending unallowlisted/encrypted fields or references | Overwrite every allowlisted value from the checked local snapshot | Normal compatible replay |
| Populated legacy/unversioned record | Throw `remoteMetadataRequiresRemediation` before save | No migration, cleanup or replacement |
| Unknown/future version, incomplete schema, extra field, wrong type/identity, encrypted value/change or parent/share reference | Throw the same finite blocked outcome before save | No migration, cleanup or replacement |

A pending removal of an unallowlisted field is itself a cleanup operation. Validation checks `changedKeys` as well as live keys, so a tombstone cannot be smuggled through an otherwise minimized record. Lookup/provider errors are never treated as absence. Blocked schema/policy outcomes are not retried as transient outages. No query, enumeration, deletion, nil assignment to remote fields, identity substitution, or record replacement is added to product export code.

The database protocol requires the complete native record, including encrypted fields; desired-key projections cannot establish that old fields are absent. An adapter that cannot honor that contract must refuse export rather than return a partial or empty record. The native full-record lookup is retained. Push remains per-record, not atomic across a batch: compatible records saved before a later blocked record may already exist remotely. No all-or-nothing or exactly-once receipt is claimed.

Old wire consumers must explicitly support version 1 and omitted local metadata before any activation. They must not infer tags, write-kind, attribution, local paths or provenance from their absence. Older exporters are unsafe rollback targets: they can reintroduce the old metadata. Deployment rollback therefore keeps export disabled rather than restoring an unversioned serializer. This document does not assert that older remote copies have been removed.

### Separately authorized legacy remediation prerequisite

There is intentionally no cleanup executor in this change. If a later owner authorizes migration, it must first define a bounded read-only inventory and protected backup/retention plan, classify existing replica fields, approve an exact transformation and identity/conflict policy, document recovery without revoking local canonical data, and obtain the required explicit authorization before changing remote state. A later ADR and independently verified migration receipt must name which legacy states can then advance to version 1. Until that evidence exists, populated legacy exports remain blocked. No remote enumeration or cleanup is performed as part of this decision.

### SwiftData's automatic sync stays off (2026-12-28)

`CloudKitSyncEngine` is the only permitted export path. SwiftData infers a CloudKit container from the host app's entitlements unless told otherwise, which would mirror every local row without the policy above. `SwiftDataContainer` therefore passes `cloudKitDatabase: .none` in every configuration, and the `swiftdata-implicit-cloudkit` lint rule enforces it. This must hold before any build carries an iCloud entitlement.

### Bounded source policy

Updated 2026-12-28: the store is no longer capped at 1,000 records. One attempt checks every row before any transport, then reads and uploads the exportable ones in groups of at most 100 records and 1 MiB of text, inside CloudKit's limits of 400 records and 2 MB per request. Rows are classified again when their group is read, so a memory made private in between is skipped. A seal verifier must see the whole chain at once, so a sealed sync keeps the 1,000-record limit and throws `exportLimitExceeded` past it. Each record has at most 128 tags and 262,144 total UTF-8 bytes across all policy text fields. Oversized input is blocked, not silently truncated or represented as a completed export.

Every record in a group is looked up and validated before any of that group is written. A record that already holds exactly what would be sent is left alone, which is also how an interrupted sync continues: there is no saved cursor. Groups are not atomic, and each record reports its own outcome.

The existing retry configuration format is unchanged. Supported execution values are now checked before transport and again after transport suspension: one to five attempts, finite delay from zero through 60 seconds, and finite minimum battery level from zero through one. Invalid values throw `invalidConfiguration` before integer delay conversion. A wait requested by CloudKit overrides a shorter configured delay; one longer than 60 seconds ends the attempt, and `nextSyncAllowedAt` holds later calls back until it passes. That time is kept in memory only, so a restarted app may ask once more. `DeadlineCloudKitDatabase` gives real requests a 30-second idle and 120-second total deadline.

## Consequences and verification boundary

The root runtime privacy-policy API is a separate implementation path; standalone MemoryKit continues to use its existing visibility recognizer without introducing a package dependency. Full ingress and projection parity requires integration with the runtime's independently supplied internal/privacy policy, not treating these tests as proof of the entire control plane.

`MemoryV1CaptureBoundaryTests` authors pre-cancelled same-actor/reopened scratch comparisons, sensitive-field forcing under both exportable suggestions, metadata compatibility, read-only save refusal and finite diagnostic fixtures. `MemoryV1SyncMetadataTests` authors exact allowlist, replay, legacy/tombstone/encrypted-field blocking, immutable-snapshot suspension, zero-transport sensitive input and finite resource-policy fixtures. Existing operation-local persistence and prefixed-credential tests remain unchanged.

These tests are authored but not executed by this change. Compiler/sendability verification and focused execution remain required. An injected database proves only source policy; it is not an installed acceptance, account access, remote migration, live egress, revocation or replication receipt. No replication activation is authorized or claimed.
