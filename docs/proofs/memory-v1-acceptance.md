# Memory v1 installed capability acceptance

**Sign-off (2026-12-27): Memory v1 is signed off as "works on one Mac".** The repeat pass at `main` `720399b` on macOS 26.6.2 with Xcode 27.2 installed the CLI and app without a workaround, saved one private test memory, and read the same memory back after an app restart. The sign-off does not cover live iCloud sync, copying memories between devices, or a live run of the deprecated `infer.write` name. Those stay open in [remaining gates](memory-v1-remaining-gates.md).

**Status (2026-12-17 / 2026-12-27): Local single-host installed acceptance PASSED on macOS 26 (`main` `f148ae4`).** All four activation prerequisites — sealed `AndromedaBuildRevision` + signed `AndromedaHome.app`, `NSStoreUUID`-pinned store identity sidecar, authenticated same-user Unix transport (`0600` socket + per-launch 256-bit `session.token`), and visible clean stop/quit teardown — were exercised end-to-end against an existing on-disk hot store (`exercise` → manual quit & cleanup verification → reopen → `verify-existing --manual-restart-confirmed`, passing with `capabilityVerified` across distinct launch IDs). Private continuity receipts remain access-controlled off-repo. **Privacy/egress policy, fanout-disabled composition, and installed `infer.write` encoding are source-closed** — see [remaining gates](memory-v1-remaining-gates.md). Live CloudKit account push and cross-device replica activation remain separately gated. See the [activation ADR](../adr/2026-12-10-memory-installed-activation.md) and [runbook](memory-v1-testing-pass.md).

The [Swift harness](../../scripts/MemoryV1Acceptance.swift) calls a versioned capability client, never a database. The [native capability](../../Packages/MemoryKit/Sources/MemoryKit/Curtain/MemoryV1InstalledCapability.swift) accepts the existing app-owned on-disk authority and an injected trusted session; it cannot create/open a store. The [CLI endpoint](../../Sources/AndromedaCLI/MemoryV1Commands.swift) forwards to the running attested Home app over the same-user Unix socket; when no attested app is listening it returns `notReady` (exit 2) without opening a store or launching an app. Root registration is wired. Neither registration nor a successful process exit is installed acceptance.

For the step-by-step operator walkthrough, Mermaid diagrams, and troubleshooting exit map, see the [Memory v1 testing pass runbook](memory-v1-testing-pass.md).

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

The CLI's `memory-chain prove` remains an ephemeral, independent proof and is never invoked here. Its saved census is not a live recall receipt. Product version, parser alias support, a checkout revision, another runtime's journal/SQLite reopen or a synthetic protocol test cannot substitute for this app-bound identity. Installed `infer.write` encoding and privacy/egress *policy* are covered by [remaining gates](memory-v1-remaining-gates.md); live CloudKit account push is not.

## Prerequisites: implemented and live-verified (single-host macOS)

1. **Build trust** — verified live (`2026-12-17`, `main` `f148ae4`). `AppBundleInstaller` seals a validated lowercase-hex revision into the signed `Info.plist` (`AndromedaBuildRevision`); `MemoryV1BuildAttestation` attests the *running* process with `SecCodeCopySelf` plus strict static validation, checks the signing and bundle identifiers, streams the main-executable SHA-256 with `(st_dev, st_ino, st_size)` continuity before and after, and re-validates validity and the sealed bundle afterwards so a local replacement fails closed. No Git read and no unchecked ambient file hash is trusted.
2. **Store trust** — verified live (`2026-12-17`). `MemoryV1StoreIdentityStore` records one opaque `storeID` pinned to the physical store's CoreData `NSStoreUUID`, published atomically (`0600` temp + `fsync` + `link()` + directory `fsync`), never silently created during observation, never derived from a path, and failing closed with `identityMismatch` when the backing store was swapped or recreated.
3. **Authenticated finite transport** — verified live (`2026-12-17`). `MemoryV1UnixServer` binds a `0600` socket inside a `0700` same-user directory, mints a fresh 256-bit token per launch into a `0600` file, verifies `getpeereid` equals the current UID, enforces a 16 KiB frame cap and protocol version, constant-time compares the token, admits a single in-flight request (`busy`), cancels on client disconnect before commit, and unlinks only its own files by `(dev, ino)`.
4. **Visible lifecycle** — verified live (`2026-12-17`). Home activates only when trusted composition is supplied (`activate` returns early on a nil container or nil activation), exposes finite status and a stop control, and on stop or termination closes transport admission, removes the socket and token, and joins the accept/active tasks before releasing the capability and store session.
5. **Client integration** — verified live (`2026-12-17`). `MemoryV1Command.self` is registered and constructs `MemoryV1UnixClient.forCurrentUser()`, resolving the endpoint from `getpwuid(getuid())` rather than ambient `HOME`. An unacknowledged `.exercise` write is classified `ambiguousWrite`; a failed read-only `.verifyExisting` is `storageUnavailable`. The runtime journal/SQLite server is still not that app authority.

A structurally valid `MemoryV1InstalledIdentity` is not attestation. The injection points remain usable by synthetic tests; that does not authorize calling those tests an installed pass. Nothing above is live acceptance until the separately authorized installed sequence below has actually run.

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

The native boundary exports finite failures and preserves cancellation. Postcommit cancellation is never relabeled as proof that a successful durable write did not happen. A timed-out/killed client is not evidence that an app-side write was rolled back; the transport now classifies a lost `.exercise` response as `ambiguousWrite` and a failed read-only verification as `storageUnavailable`, and those classifications are exercised only by synthetic tests so far. Payload-free telemetry carries only operation/outcome categories; no stable IDs/digests are metric labels. Help/default/pure checks do not log.

Exit codes: **0** help/plan/pure-check or actual checked capability pass; **2** `notReady`; **3** `blocked`; **1** `fail`. Always inspect scope, status, original identity and prerequisites, not only exit code.

## Behavioral flow

The [Mermaid source](memory-v1-acceptance.mmd) describes the authored control flow. As of `2026-12-17` (`main` `f148ae4`), the local single-host installed acceptance sequence (signed bundle, provisioned store, authorized exercise, manual restart, and read-only original-ID verification) has passed on macOS 26 with private receipts retained off-repo. As of `2026-12-27`, egress policy, fanout-disabled composition, and installed `infer.write` encoding have source receipts in [remaining gates](memory-v1-remaining-gates.md). Live CloudKit account push, cross-device replica survival, general recovery, and multi-host durability remain separately gated.
