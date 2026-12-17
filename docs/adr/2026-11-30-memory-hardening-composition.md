# ADR: memory hardening composition and inactive installed authority

Date: 2026-11-30  
Status: source candidate; compilation, focused execution and independent review pending

## Decision

Integrate the memory-principal, runtime-privacy, journal, retry, scope, capture/sync, process, client and installed-identity contracts together. Their separate ADRs remain normative. This composition is not a rollout, installation, migration execution, service restart, or acceptance receipt.

The runtime's `PrivacyLevel.internal` and `MemoryPrivacyPolicy` are used by initial routing, retry authorization and direct export sinks. Missing/unknown ingress remains private. The configured principal, not request attribution, determines ownership. The runtime CLI deliberately supplies no principal until a trusted source exists; unrelated authenticated tools remain usable. Direct memory HTTP routes, the old dashboard registration, and legacy ingress remain unavailable. A shared bearer is one authority, not isolated per-agent identity.

`AndromedaRuntimeServer` accepts an optional `currentProjectionRecord` resolver and passes it unchanged to `ProjectionRuntime`. Nil is deliberate: pending work is retained with current-policy-unavailable evidence. Neither queued snapshots nor derived operational rows are installed as enduring export consent. A future resolver must own current canonical policy, match canonical identity/checksum, honor cancellation and complete within the retry budget. This change does not invent a revocation store or equate that runtime with the app's SwiftData hot authority.

### Per-pass evidence

`ProjectionRetryPass` is a new **in-memory**, Sendable value pairing outcomes and their immutable summary. `retryPendingPass()` returns this value. Existing `retryPending()` remains a compatible outcomes-only wrapper; `lastDrain` is advisory status, not a per-caller receipt. Manual and periodic adapters use the returned pass so a concurrent drain cannot replace their summary through a later status read. Only `.committed` dispositions count as recovered, and `summary.attempted` counts actual sink admissions, not blocked items. `retained` counts considered-but-uncommitted items, not the entire current backlog. Batch/deadline limits remain observable; a blocked or incomplete pass is not reported as successful empty delivery. This is not a durable success ledger or transactional in-flight revocation.

### Visible app authority and lifecycle

`MemoryV1AppActivation` is a trusted, non-Codable composition value containing an independently verified running build/store/launch identity, an authenticated session and payload-free telemetry. Its syntax is not attestation. Default composition supplies nil. No identity is generated from a checkout, path, request pin, agent label or ambient environment.

Home retains `MemoryV1AppLifecycle`. After the existing memory session starts, activation receives **that exact already-open container** through `appOwnedMemoryAuthority`. No factory, second default store, runtime journal or operational SQLite is used by installed activation. The adapter rejects ephemeral containers. The lifecycle owns at most one request task, exposes finite status and last-event evidence, and offers a visible stop control. Stop/termination closes admission, stops capability admission, cancels and joins owned work, then releases the session's store references. The app delegate uses an awaited termination handshake. No hidden listener, daemon, watchdog or restart loop is added.

The CLI root registers `MemoryV1Command`; its connector stays nil. The status is `notReady`, not a fixture success. Actual immutable running-build attestation, app-owned stable store UUID provisioning and finite authenticated CLI-to-visible-app transport remain missing prerequisites. Store-identity provisioning requires a separate metadata compatibility/migration ADR before implementation or use. A future transport must bind to this lifecycle, stop admission before shutdown, own its own finite I/O/deadline resources, and classify lost write acknowledgement as ambiguous. No installed request is enabled by the lifecycle seam alone.

### Native process admission and legacy writer withdrawal

Home/HUD no longer override retrieval with an empty-admission runner; the existing retrieval initializer supplies the single shared runner admitting only its configured reviewed native search executable. This is a native-leaf trust contract, not a sandbox for arbitrary descendants.

The Git-backed legacy writer now refuses `write` at entry with finite `executionCapabilityUnavailable`, before telemetry, path lookup, directory creation, file publication or process execution. Cancellation remains cancellation. An injected generic runner does not establish Git-hook or interpreter containment. Git and Node are not added to the leaf allowlist. Retained private rendering helpers and historical write fixtures do not activate this capability. Re-enabling it needs a separately reviewed execution-capability contract, not a Boolean bypass or a second runner.

## Graph, compatibility and migration

The root package registers the authored HomeCore/HUDCore test targets and declares direct server-test imports. Dependency versions, lockfiles, tools version, OS minimum and language modes are unchanged. Session-dump exhaustiveness is repaired without collapsing it back to journal; the historical parser assertion is updated to the corrected semantic case. Existing fields retain the documented write-kind encoding.

This composition adds no persisted field, wire format, configuration-file schema, store metadata or on-disk migration beyond the explicitly documented lane contracts. `ProjectionRetryPass`, app activation and lifecycle state are in-memory APIs only. Existing ordinary records are untouched. The retry-v2 log, additive scope migration, internal-privacy reader policy, minimized sync metadata and synthetic installed-row/report versions each retain their own explicit migration and rollback rules. No migration is executed by this source task.

Legacy direct-route/dashboard/ingress consumers must migrate to reviewed capability composition or remain unavailable. Historical Git-backed write tests now expect `executionCapabilityUnavailable` before telemetry or mutation. Frontmatter and agent-id checks call the retained pure helpers directly. Neither is acceptance of an enabled writer or an interpreter runner. The new focused refusal tests use scratch state and fail-if-called runners; no Git initialization or remote probe is needed.

## Rollback and evidence

Disable activation/transport and retain canonical data, original receipts, migrated files and backups. Do not restore old permissive exporters, destructive reset, stale queued consent, or caller-selected private authority. No downgrade-in-place, cleanup, truncation, remote remediation, replication or live-store exercise is authorized by this ADR.

All candidate source, new lifecycle/refusal regressions and affected focused suites remain uncompiled/unrun here. Scratch tests, hashes, whitespace checks and protocol diagrams are not installed proof. Independent review, focused compiler/test receipts, compatibility adjudication, rendered-flow inspection and separately authorized actual identity/write/manual-restart/existing-read evidence are still release gates.
