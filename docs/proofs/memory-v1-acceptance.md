# Memory v1 installed capability acceptance

**Status (2026-11-30): capability/protocol and visible lifecycle source integrated; compilation and new tests unrun. Installed acceptance remains `notReady`.** Trusted running-build/store identity and authenticated app-session transport are still missing. Lifecycle shutdown wiring is authored but unverified. No installed store, app, service, credential or provider was accessed by this implementation task.

The [Swift harness](../../scripts/MemoryV1Acceptance.swift) calls a versioned capability client, never a database. The [native capability](../../Packages/MemoryKit/Sources/MemoryKit/Curtain/MemoryV1InstalledCapability.swift) accepts the existing app-owned on-disk authority and an injected trusted session; it cannot create/open a store. The [CLI endpoint](../../Sources/AndromedaCLI/MemoryV1Commands.swift) deliberately has no connector until trusted composition exists. Root registration is wired. Neither registration nor a successful process exit is installed acceptance.

The [identity ADR](../adr/2026-11-30-memory-installed-identity.md) is normative for trust, lifecycle, versioned wire/report/row encoding, compatibility and non-destructive migration. The [composition ADR](../adr/2026-11-30-memory-hardening-composition.md) records lifecycle and test-target integration. No SwiftData model, lockfile or configuration format was changed; the root manifest only registers focused test targets and direct test dependencies.

## Modes and effects

| Mode | Behavior |
| --- | --- |
| Default / `dry-run` | Plan only, `notReady`, exit 0; no filesystem/process/network/telemetry effects. |
| `--help` | Usage only. |
| `self-test` | Pure parser/report checks only; `pass` means `pureChecks`, never installed acceptance. |
| `inspect-cli --authorize` | Fingerprints the selected native CLI, runs only `--version` and `memory-chain status`, discards their output, rechecks bytes. Always `notReady` for installed acceptance. |
| `exercise --authorize` plus trusted identity | Makes one finite `memory-v1` capability request. The actual app capability performs one synthetic private capture and original-ID read. `--allow-replay` authorizes at most one same-key replay; without it there is no replay. Missing connector/identity remains `notReady`; a row is never fabricated by the harness. |
| `verify-existing --authorize` plus original receipt and trusted identity | Sends only the read-only verification operation, preserving the original key/ID/pin/launch. Requires a distinct actual app launch. A miss, mismatch or attempted receipt substitution fails; there is no store/replay/rebuild/repair/restart branch. |

All effectful modes require opt-in before filesystem or process access. Memory modes additionally require independently trusted running-app binary digest, immutable build revision and opaque stable store UUID. Malformed/duplicate/unknown flags, relative paths and missing identity fail closed without echoing caller input. `--authorize` is a one-operation opt-in, **not** an authentication credential. A decoded expected pin must never become server-side authority.

## Actual authority, not an alternative proof

`AndromedaMemorySession` owns the real application hot store. `MemoryV1SwiftDataAuthority(appOwnedContainer:runningIdentity:session:)` binds to that already-created on-disk container. It rejects an ephemeral container. It calls the existing capture boundary with a deterministic synthetic private narrative and no fanout. New logical receipt fields are stored in the same existing episodic row as its immutable original memory ID; no external receipt sidecar can turn a failed save into success.

Same-key replay first looks up and validates the original synthetic row, including its private visibility, original build/store/launch and complete reserved metadata. It returns that row's original ID rather than overwriting it. An ambiguous write is not automatically retried. This is not a general multi-process exactly-once or power-loss durability claim.

Existing verification calls only identity and an ID-specific original-row read. It does not search by content on a miss, materialize, replay projections, rebuild or repair. The original launch UUID is persisted in the row; changing a local report's launch token cannot bypass the native row comparison. The caller separately authorizes/performs any manual restart. This tool never restarts or signals an app/service.

The CLI's `memory-chain prove` remains an ephemeral, independent proof and is never invoked here. Its saved census is not a live recall receipt. Product version, parser alias support, a checkout revision, another runtime's journal/SQLite reopen or a synthetic protocol test cannot substitute for this app-bound identity. Installed alias/provenance and privacy/egress acceptance remain separate gates.

## Missing prerequisites: exact fail-closed state

1. **Build trust:** the installed artifact must contain immutable build-time revision provenance, verified against the actual running application by a trusted launch/build authority. No such primitive was found in the inspected lifecycle. Hashing a selected file or reading Git at observation time is not the implementation.
2. **Store trust:** the app's store owner must persist/read one opaque stable UUID bound to the real store lifecycle. No such metadata primitive was found. Do not mint a UUID at each startup, derive it from a path, or backfill an invented historical identity. Provisioning existing-store metadata requires an explicit app-owned compatibility/migration decision.
3. **Authenticated finite transport:** an injected `MemoryV1InstalledClient` must forward to that exact visible app session, with trusted principal/grant, deadlines, cancellation, finite concurrency and no default-store fallback. The current CLI client is explicitly nil, hence `notReady`. No hidden host/listener was added.
4. **Visible lifecycle proof:** Home now retains the lifecycle seam, exposes finite status and a stop control, and has stop/join-before-store-release termination wiring. It is uncompiled/unrun and default activation is nil. Any future transport must stop its own admission/resources before store release. No automatic start/restart is permitted.
5. **Authenticated client integration:** `MemoryV1Command.self` is registered. Inject the genuine finite app client at its explicit nil hook only after build/store trust and authentication exist. The runtime journal/SQLite server is not that app authority.

A structurally valid `MemoryV1InstalledIdentity` is not attestation. The injection points are intentionally usable by synthetic tests; that does not authorize calling those tests an installed pass. Until these prerequisites have independent evidence, leave the connector unavailable.

## Private receipt compatibility

Harness report **version 2** contains finite status/scope, CLI-byte continuity, process classification and, only for a checked real observation, opaque original key/memory/store/launch IDs plus bounded build identity. It contains no memory narrative, store path, raw CLI text, token or provider metadata. These stable IDs are continuity artifacts: keep reports access-controlled and do not publish them as telemetry.

Version 1 inventory reports remain historical inventory and are rejected as installed baselines. There is no automatic rewrite, guessed revision/store identity or upgrade from a fixture pass. `verify-existing` requires a version 2 successful **exercise** report, matching trusted pin, original key and original memory ID. It rejects inventory/pure-check/future-version baselines. Even this report is a continuity input, not an authentication mechanism; the actual authority independently checks the durable original row. See the ADR for the version 1 native receipt/tag encoding and safe rollback.

## Integrator-only focused verification

No commands below were run for this change. The parent owns the serialized compiler/test slot and locked offline dependencies. Do not run a broad historical retrieval suite or live probes as a shortcut.

```console
swift test --package-path Packages/MemoryKit --filter MemoryV1InstalledCapabilityTests
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library scripts/MemoryV1Acceptance.swift -o <private-scratch>/memory-v1-acceptance
<private-scratch>/memory-v1-acceptance --help
<private-scratch>/memory-v1-acceptance dry-run
<private-scratch>/memory-v1-acceptance self-test
```

The authored suite covers bounded exercise/replay, read-only existing-hit/miss, launch continuity, grants, identity pinning, immutable original ID, reentrant admission/shutdown, cancellation, finite error bridging, wire validation, scratch original-ID reopen and ephemeral-store refusal. The scratch reopen uses only a test-owned temporary directory; it is not an installed app restart or trusted store provisioning test. Harness pure checks never fingerprint a fixture, spawn, connect or open storage. Native child containment, strict-concurrency compilation, the new CLI decoder/transport path and a rendered flow inspection remain unverified.

**Historical source-only proof remains separate:** the previous frozen harness source compiled with strict Swift 6 and passed help/dry-run/self-test on this date. Its dry-run was `plan/notReady`; its self-test was `pureChecks/pass`. No installed executable was selected, and no inspect/exercise/existing-read ran. Those receipts do **not** apply to the changed harness. Prior focused persistence/retrieval/replay regressions and the corrected per-operation context implementation were not edited or invalidated by a claim of a new pass; this lane executes zero tests.

## Separately authorized eventual installed sequence

Only after all trust/lifecycle gates and independent focused verification are satisfied:

1. Obtain expected build/store identity from the trusted app/build authority, not a checkout, request body, arbitrary file or old report.
2. Separately authorize one synthetic private exercise. Preserve the original key/ID/build/store/launch receipt privately. If safe replay is explicitly approved, request it once with `--allow-replay`; do not retry an ambiguous outcome automatically.
3. End that invocation. A human separately authorizes and performs the app restart outside the harness.
4. Run a separate existing-read-only invocation against exactly the original receipt and expected pin. Require the same original durable row and a distinct actual launch. A miss remains failure; no repair is allowed.

Reserved invocation shapes, **not execution receipts**:

```console
<private-scratch>/memory-v1-acceptance exercise --authorize --executable <absolute-installed-cli> --tag <uuid> --trusted-binary-sha256 <app-digest> --trusted-revision <build-revision> --trusted-store-id <opaque-store-uuid>
<private-scratch>/memory-v1-acceptance verify-existing --authorize --executable <absolute-installed-cli> --tag <original-key> --memory-id <original-memory-id> --trusted-binary-sha256 <same-app-digest> --trusted-revision <same-build-revision> --trusted-store-id <same-store-uuid> --baseline <private-original-exercise-report> --manual-restart-confirmed
```

Do not execute these modes merely to explore readiness; exercise can write once genuine composition exists. This implementation task authorized neither installed access nor restart/installation/service launch.

## Process, cancellation and telemetry boundary

One capability invocation launches at most one explicitly selected trusted native CLI. Inventory uses at most two sequential children. There is no shell or PATH discovery. Environment is the fixed PATH allowlist; stdin/stderr are null; inventory stdout is null. Capability stdout alone is drained nonblockingly in bounded chunks while the child runs, retaining at most 16 KiB. There is a five-second monotonic run deadline, a 250 ms TERM grace, a 500 ms KILL/exit-observation grace and bounded post-exit EOF cleanup. Teardown/EOF uncertainty cannot pass. Signals target only the owned child, never a running app/service. Arbitrary hostile wrappers and descendant trees are unsupported.

The native boundary exports finite failures and preserves cancellation. Postcommit cancellation is never relabeled as proof that a successful durable write did not happen. A timed-out/killed client is not evidence that an app-side write was rolled back: actual transport cancellation/ambiguous outcomes must be implemented before activation. Payload-free telemetry carries only operation/outcome categories; no stable IDs/digests are metric labels. Help/default/pure checks do not log.

Exit codes: **0** help/plan/pure-check or actual checked capability pass; **2** `notReady`; **3** `blocked`; **1** `fail`. Always inspect scope, status, original identity and prerequisites, not only exit code.

## Behavioral flow

The [Mermaid source](memory-v1-acceptance.mmd) describes the authored control flow, not an executed or rendered proof. The connector/trust gate is deliberately closed. Replication, export, alias parity, general recovery and installed durability are not certified by this diagram or by synthetic tests.
