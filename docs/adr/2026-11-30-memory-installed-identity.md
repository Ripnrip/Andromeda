# ADR: app-owned installed memory identity and finite acceptance

Date: 2026-11-30  
Status: capability implementation proposed; activation blocked on trusted identity and lifecycle transport

## Context

The existing Home memory session owns the implemented on-disk hot store. The command-line memory-chain proof constructs an ephemeral curtain, and its status command can succeed without a recorded census. Neither establishes the identity or persistence of the running application. The product version and a revision read from the current checkout are not running-build provenance. The separate journal/operational runtime is not a substitute for the app-owned hot store.

The installed acceptance prerequisite is therefore an actual app-owned authority, not another storage fixture or an invisible helper service. No store, app, server, service, installer or restart is launched by this change.

## Decision

`MemoryV1InstalledCapability` accepts an injected `MemoryV1InstalledAuthority`, an authenticated non-Codable `MemoryV1InstalledSession`, and an independently trusted `MemoryV1InstalledPin`. `MemoryV1SwiftDataAuthority` is a native implementation bound to an **already-owned on-disk** container. It rejects an in-memory container and has no store-opening/default-path API. A syntactically valid identity object does not authenticate its contents.

A running identity consists of a binary SHA-256, immutable build revision, opaque stable store UUID and per-app-launch UUID. Digests/revisions are bounded lower-case hexadecimal; paths, provider names and operational attribution are not identity. The trusted principal and permitted operation are injected by composition, never decoded from a memory request or inferred from an agent label. One shared authenticated authority is not per-agent isolation.

Exercise admits one deterministic synthetic private `memory.store` capture, one original-ID read and, only when explicitly requested, one same-key replay. Replay validates the complete existing synthetic row and returns its original ID; it does not overwrite the row or issue another capture after a successful lookup. A competing same-content admission is resolved by reading the winner, not by native upsert. There is no automatic retry following an ambiguous write.

Existing verification admits only identity observations and one original-ID lookup. It cannot call retain, search another store, replay, rebuild, repair or restart. The row's **original launch UUID** is persisted with its receipt and must equal the previous launch supplied by the original receipt. The current actual launch must differ. Altering a local report's launch UUID cannot satisfy the native authority's durable-row comparison. A miss fails; it cannot become a write.

## Versioned contracts and migration

This decision introduces three explicit logical formats, not a silent SwiftData model change:

1. **Capability wire version 1.** `MemoryV1InstalledRequest` selects `exercise` or `verifyExisting`, carries an expected build/store pin and key, and permits replay only for exercise. Verification additionally requires the complete original receipt and matching original launch. `MemoryV1CommandResponse` contains a finite status/failure or a checked observation. Input is bounded to 16 KiB base64 / 12 KiB decoded; unknown versions and incompatible field combinations are refused.
2. **Synthetic episodic-row encoding version 1.** The existing model fields are reused only for new, explicitly authorized synthetic check records. `project` and `agent` are `memory-capability-check`; provenance is `memory.store/installed-check-v1`; visibility is `private`; materialized path is nil. Narrative is `Synthetic private memory capability check <UUID>.` Existing content hashing is unchanged. The ordered tags are `memory-capability-check-v1`, `key:<UUID>`, `store:<UUID>`, `binary:<sha256>`, `revision:<revision>`, and `launch:<original-app-launch-UUID>`. The unique original row UUID plus these fields is the durable idempotency receipt. No existing user row is tagged, rewritten, inferred or deleted.
3. **Harness report version 2.** Unlike version 1 inventory evidence, this format may contain a checked installed observation: opaque original memory/key/store/launch IDs and bounded build identity. It still contains no narrative, raw diagnostics, token, filesystem path or provider metadata. Reports are private continuity artifacts, not public telemetry. A version 1 report, inventory report, pure-check pass or future unsupported version is never upgraded into an installed baseline.

**Migration procedure:** no eager database or configuration migration runs. Existing stores remain unchanged until an independently authorized synthetic exercise. Existing records and the legacy memory-chain census remain untouched. Old inventory reports are retained as inventory; they are rejected as installed baselines and must not be rewritten or assigned invented identity. New acceptance starts only after the real trust prerequisites below are available and a separate write is approved. Unsupported row encodings fail closed rather than being repaired or re-tagged. New readers reject unknown versions; older software must not be presented a new receipt as an old proof. The original pin/ID/key/launch remain immutable across same-key calls. A build or store change is not an automatic migration of the original acceptance receipt.

**Rollback:** disable the command/transport and retain original private receipts and synthetic rows. There is no automated deletion, store reset, schema downgrade, remote cleanup or historical-record rewrite. The ordinary memory schema and its previously proven operation-local context behavior are unchanged.

## Genuine missing trust prerequisites

The following are **not implemented or attested by this change**, and are required before enabling a real connector:

- An immutable revision is embedded by the actual build pipeline in the installed artifact or signed manifest. Runtime code must not obtain it from Git, the working tree, a version label or caller input.
- A trusted launch/build authority verifies the running app against that immutable manifest and reports the actual binary digest. Hashing the CLI or an arbitrary on-disk application file is not sufficient to bind loaded code. Signed code/launch provenance and local replacement-race handling need an explicit platform implementation and independent verification.
- The app's store owner persists and reads one opaque store UUID with the actual store's lifecycle. It cannot generate a fresh UUID on observation, derive it from a path or use the check record's key as the store ID. Provisioning an identity for an existing store requires its own explicit app-owned metadata compatibility/migration decision; this ADR does not authorize silently creating such metadata or inventing a historical identity.
- A finite authenticated app-session transport implements `MemoryV1InstalledClient` and forwards only to the already-owned session. The transport binds the trusted principal and capability grant, bounds input/deadlines/concurrency, propagates cancellation, and classifies an unacknowledged write as ambiguous. It cannot initialize a default store, launch the app, or redirect to another runtime.

The current CLI explicitly injects **no connector**. It returns typed `notReady`, never a fixture observation. The root command is registered; registration is not activation. An expected identity pin supplied to the harness is an independent expectation to compare, not an authentication credential or a source of server authority.

## Existing visible app lifecycle integration

After `AndromedaMemorySession.start()` has created its existing authority, trusted composition obtains the verified running identity and authorized session and injects that exact container into `MemoryV1SwiftDataAuthority`. The app retains the resulting capability as part of that session, exposing `status()` and finite `lastEvent` on its existing status/control surface. The payload-free telemetry closure must be connected to the app's telemetry adapter; the default is intentionally inert for isolated tests.

There is at most one active operation per capability; concurrent admission receives `busy` instead of queuing unbounded work. On explicit stop or app termination, stop transport admission, call `shutdown()`, cancel and **join** lifecycle-owned request tasks, and release the transport before the store session. `shutdown()` does not falsely undo a successful commit or claim to synchronously terminate a noncooperative dependency. No detached task, listener, launch job, hidden watchdog or restart loop is installed here. No transport may be enabled without visible status, controls and this shutdown wiring.

The CLI root adds `MemoryV1Command.self`; `MemoryV1Command.run()` replaces its explicit nil client only with the authenticated finite transport. The CLI must not construct the authority or a store. Server composition may forward an injected app capability but may not relabel its separate operational runtime as the app-owned authority.

Serial source integration now supplies Home's `MemoryV1AppLifecycle`, optional non-Codable `MemoryV1AppActivation`, visible finite status/stop control, and an awaited app-termination handshake. It binds only `appOwnedMemoryAuthority` after successful startup and stops/joins its single owned request before session release. Default activation remains nil; no build/store identity or authenticated transport is fabricated. See the [composition ADR](2026-11-30-memory-hardening-composition.md). This wiring and its scratch tests remain uncompiled/unrun, not installed lifecycle proof.

## Resource and evidence limits

The standalone harness spawns at most one native capability client, or two sequential legacy inventory reads. It inherits no ambient environment, closes stdin through the null device, discards stderr, retains at most 16 KiB stdout, drains in bounded nonblocking chunks, and owns a five-second monotonic deadline, TERM/KILL observation, and bounded post-exit EOF cleanup. Native non-daemonizing children only are supported; this is not an arbitrary process-tree sandbox. It never signals an app/service. Killing a client is not proof that a remote write was rolled back; transport cancellation and ambiguous outcomes remain part of the activation gate.

The public capability boundary preserves cancellation and exports finite failure categories. Telemetry has only operation/outcome categories; opaque evidence IDs are not telemetry labels. Acceptance claims require separately authorized actual app-bound execution and independently retained receipts. Scratch reopen and protocol-spy tests establish only their narrow authored assertions. No installed write, read, restart or replication has been performed by this implementation task.
