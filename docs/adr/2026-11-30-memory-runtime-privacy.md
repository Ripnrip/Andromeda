# Runtime memory privacy floor and bounded recency

- Date: 2026-11-30
- Status: implementation proposed; focused compiler and behavioral verification pending
- Scope: runtime memory models, canonical ingress, local reconstruction, recall and projection authorization

## Context

Runtime memory and the separate application memory package have distinct persistence and visibility contracts. Runtime memory previously encoded `public`, `project` and `private`. The application package also recognizes local-only `internal` content. These models must not be silently equated: runtime `project` continues to mean project-scoped sharing, not an automatic conversion to a different package's sharing label.

An explicitly exportable label does not establish permission to export credential-bearing or cloak-marked data. A classifier is an injected normalizer, not an authority to lower the privacy floor. Historical canonical records may already carry an insufficiently restrictive label, so checking only newly accepted requests is insufficient.

The caller-controlled recency window also needs a validated finite domain before arithmetic. Integer representability in a decoded request does not make a day-to-second multiplication safe.

## Decision

### Additive privacy encoding

`PrivacyLevel` adds the raw string case `internal`. Existing raw strings are unchanged. The strictness order is:

`public < project < private < internal`

`internal` is local-only. It never authorizes an export. A default recall ceiling remains `private`, which does not include internal rows. An internal recall must explicitly select the internal ceiling and supply every recorded session/user ownership dimension, with at least one such dimension present. A recorded project must also match explicitly. The ordinary private ownership predicate is unchanged. These predicates are not authentication: the ingress must bind request scopes to a trusted principal.

Swift request initializers default missing privacy/ceiling arguments to private. `PrivacyLevel.parse(_:)` is available to optional-string ingress adapters and defaults unknown or absent labels to private. Synthesized enum `Codable` remains closed: unsupported raw values throw a decoding error rather than granting exportability. Historical canonical reconstruction retains exact raw-label lookup with unknown values defaulting to private; it does not reinterpret previously unknown whitespace/casing as new sharing consent. Generic request `Codable` does not silently replace a missing required field; ingress adapters own explicit optional-field defaults.

### Mandatory pure policy

`MemoryPrivacyPolicy` publicly exposes:

- `effectivePrivacy(for intent: RememberIntent) -> PrivacyLevel`
- `effectivePrivacy(for record: MemoryRecord) -> PrivacyLevel`
- `isExportable(_ record: MemoryRecord) -> Bool`

Cloak, secret and credential markers or recognized credential assignments force internal, including in content, tags, metadata keys and values. Source attribution, related context and derived summaries are inspected as well, because they can cross the same sink boundary. Credential assignment matching intentionally retains sensitive suffix recognition in prefixed identifiers such as synthetic `DATABASE_PASSWORD`, `SERVICE_API_KEY` and `OAUTH_CLIENT_SECRET`. Quoting does not bypass matching. Split metadata assignments are checked without serializing arbitrary dictionaries into ad hoc wire formats.

The recognizer uses operation-local compile-time regex literals. Each inspection pass has a 65,536-byte UTF-8 budget and a 512-field budget. Exhausting either budget conservatively classifies the payload internal; it never scans only a prefix and treats the unexamined remainder as safe. This is a privacy inspection bound, not a general memory-store capacity limit or a claim that all preexisting classification/storage work has become bounded.

Runtime acceptance combines the floor from the original intent with the complete normalized record fields before computing a new checksum and appending the canonical event. An injected classifier cannot erase the forcing evidence or introduce an unchecked sensitive summary/tag/metadata field. `MemoryClassifying` preserves initializer injection while the existing `DefaultMemoryClassifier` remains the default normalizer.

### Derived historical policy migration

There is **no canonical journal rewrite, privacy-label backfill, checksum replacement, record deletion, database reset, or remote cleanup** in this change. The existing string-valued canonical privacy field can carry the additive case; the envelope version and existing field layout do not change. Existing canonical IDs, checksums, timestamps, source, scope and payload text remain authoritative evidence.

On materialization and reconciliation, the runtime derives a record view using current policy and upserts that view into the operational store. A stronger derived label retains the historical checksum: that checksum describes the original canonical fact, not a new claim that the derived label was present in its original bytes. Recall also derives this view on read, without repairing rows, so an unreconciled historical project/public credential record cannot escape through a casual private-ceiling recall. The original journal bytes remain unchanged. Reconciliation stays resumable and non-destructive and retains non-journal operational rows.

Idempotency still validates normalized content, full source attribution, kind, full scope, normalized tags/metadata and related context before materializing the canonical winner. Privacy comparison now uses the current effective floor on both sides. This permits the original same-key intent to recover historical or newly forced-internal records without inventing a new identity or checksum. Requested labels that normalize to the same mandatory internal classification are privacy-equivalent; the original weaker suggestion is not a separately persisted field. Changes to ordinary non-sensitive privacy labels remain conflicts. This normalization does not grant a downgrade or modify canonical bytes.

### Projection boundary

A sink now declares `MemoryProjectionPrivacyBoundary`. The default is `export`: an unannotated or injected permissive sink receives only records that pass the independent export policy and its own `accepts` predicate. Reviewed on-device materialization sinks may explicitly declare `.local`; they still apply `accepts` but may receive private/internal rows. This is an initializer/protocol trust boundary, not a user-selectable export exception.

Projection retry must independently resolve current canonical policy, call `MemoryPrivacyPolicy.isExportable`, and recheck sink acceptance at delivery time. A queued snapshot is not continuing export consent. This ADR does not implement the retry worker or direct sink transport enforcement, and does not claim a transactional revocation barrier across an in-flight network request.

### Recency contract

`recencyWindowDays` accepts nil or an integer in `0...36_500` inclusive. Nil disables the recency filter. Zero is valid and uses the existing inclusive cutoff semantics. Negative and excessive values, including `Int.max`, throw the finite `MemoryRecallValidationError.invalidRecencyWindow` before operational reads. Conversion to `TimeInterval` occurs only after validation; multiplication uses the validated floating-point interval, never an unchecked caller-controlled integer product. This bound is an input-validation contract, not a clamp and not a retention policy.

## Compatibility, rollout and rollback

1. Integrate consumers' exhaustive privacy switches with explicit internal handling. Ingress adapters must apply optional-field private defaults and trusted principal ownership; the enum addition alone does not authenticate requests.
2. Older closed enum decoders must reject `internal` as unsupported or fail closed to local-only private handling. They must never map it to project/public or treat decoding failure as permission to export. Readers with an unsafe unknown-label fallback are incompatible and must not share this authority. A fixture representing a closed older decoder is authored, but no installed older-reader compatibility is claimed.
3. No SQL table migration is required solely for this additive case because the existing storage field is a raw string. Unknown historical raw values continue to reconstruct private. Separate store-scope migrations remain independent.
4. New Swift files are discovered by the existing target layout; no manifest or lockfile changes are required for this implementation. The application package's recognizer currently sits in a separate target dependency graph. Direct import/reuse would require an explicitly reviewed shared leaf target and corresponding manifest changes; those are not made here. Matching vocabulary is covered by parity fixtures rather than adding a heavy storage-package dependency.
5. Deploy updated readers, routers and sinks together before enabling writes that encode internal. Mark actual local sinks explicitly; the conservative export default otherwise blocks their private/internal materialization rather than risking a leak.
6. Rolling back to an older reader is permitted only if its unknown-case behavior has been established as fail-closed. Do not rewrite internal records into weaker labels to make a rollback decoder happy. Leave unsupported records unavailable and retain canonical bytes for a compatible reader.
7. This change does not remediate previously exported data, activate replication, access installed stores, or establish installed acceptance. Such actions require separate authorization and evidence.

## Verification plan

`MemoryV1PolicyTests` authors scratch-journal/injected-store cases for additive encoding, representative legacy decoder rejection, default/unknown private, prefixed credential parity, cloak tags, metadata forcing, finite scan budgets, classifier injection, pre-append canonical forcing, internal recall ownership, non-destructive historical reclassification/replay and invalid/valid recency boundaries. Export spies have no transport or configuration lookup.

Keep the existing `MemoryV1ReplayTests` and `MemoryRuntimeTests` focused regression selectors: normalized intent conflict checks, canonical append winner, repeated failure behavior, at-least-once replay, cancellation and identity retention remain required. These tests have not been run for this change. A passing fixture is not installed capability, durable remote delivery, or restart acceptance proof.
