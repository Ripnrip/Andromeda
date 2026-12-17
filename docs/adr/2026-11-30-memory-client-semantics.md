# ADR: Memory client write semantics and recall evidence

Date: 2026-11-30  
Status: Source composition integrated; focused compilation, tests and independent review pending.

## Context

A normalized alias resolver is not evidence that a real client dispatcher preserves write semantics. Home previously collapsed session dumps into journals and supplied session-dump provenance for both. Recall callers also discarded optional-stage evidence, particularly for empty results. A failed source is not a successful search with no matches.

## Decision

Home and HUD use `MemoryClientCommand`, the existing `MemoryVerbSurface` and `CurtainWriteKindResolver` at their real model dispatch boundaries. Both submit a `MemoryClientWrite` through an injected `MemoryClientSession`. The production adapter calls the existing app-owned capture/retrieval services; constructing this adapter never opens another store. Optional backend selection remains behind that capability boundary.

### Supported surface matrix

This table describes authored source behavior, not installed availability or execution proof.

| Input family | Home model | HUD model | Meaning |
| --- | --- | --- | --- |
| `memory_recall`, `memory.recall`, `recall` | Recall | Recall | One bounded recall request |
| `memory_retain`, `retain` | Episodic | Episodic | Canonical retain |
| `memory.store`, `memory_store`, `store` | Episodic | Episodic | Store compatibility |
| `memory.journal`, `journal` | Journal | Journal | Distinct journal kind |
| `memory.session_dump`, `session_dump`, `session dump`, historical `sessiondump` | Session dump | Session dump | Distinct session-dump kind |
| `infer.write`, `infer` | Unsupported | Deprecated episodic alias | Memory only; never generation or a new menu item |
| Forget aliases | Explicitly unavailable | Existing not-ready tombstone path | No deletion implemented by this change |
| Health aliases | Explicitly unavailable | Existing injected health capability | No installed-health claim from a memory fixture |
| Bare text | Unsupported | Existing recall convenience | Not a write alias |
| HTTP/MCP aliases | Outside this client implementation | Outside this client implementation | Separate authenticated dispatcher integration and tests required |

Matching is case-insensitive and requires an exact ID or whitespace boundary. Prefix lookalikes are never interpreted as write capabilities. Multiword aliases use longest-match resolution. Payload spelling is preserved, apart from surrounding whitespace. Input is bounded to 65,536 UTF-8 bytes. Model recall requests and presented rows are bounded to 12; the service owns its own process/output bounds.

### Existing-field encoding, version 1

No SwiftData model property, schema version, configuration key, or runtime journal field is added. `MemoryClientWrite.semantics.kind` is an in-process typed value, **not a new persisted field**. The capture adapter encodes its meaning into fields the episodic model already persists:

| Typed kind | Persisted `provenance` | Persisted `tags` |
| --- | --- | --- |
| Episodic, canonical retain | `memory_retain` | `["memory_retain"]` |
| Episodic, store aliases | `memory.store` | `[]` |
| Journal | `memory.journal` | `["journal"]` |
| Session dump | `memory.session_dump` | `["journal", "session-dump"]` |
| Deprecated inference alias | `infer.write` | `["infer-write"]` |

Canonical provenance is independent of short spelling or capitalization. Journal membership includes session dumps for legacy tag searches, while provenance distinguishes their typed kinds through the existing resolver. Free-form narrative text is never searched to infer kind. The resolver's permissive episodic fallback is not admission validation: clients validate the capability first.

A plain empty journal produces a journal narrative; an empty dump produces a dump narrative. Time is injected for deterministic model tests. Existing uniqueness by narrative hash is unchanged: writing identical narrative through two kinds can still be rejected as duplicate content. This implementation does not weaken uniqueness, fabricate a second successful receipt, or rewrite an existing row's provenance.

### Compatibility and migration

This is an explicit semantic correction using the existing storage format. No on-disk migration is necessary or performed. Old readers can continue reading provenance and tags; new writes use their already-supported fields. No historical row, journal, replica or remote metadata is rewritten.

Historical Home journal rows may already carry both dump tags and dump provenance. Those bytes cannot establish whether the original caller intended a journal or a dump. Preserve them as recorded; do not silently relabel or claim their original intent has been recovered. Any future dedicated stored-kind field or historical repair needs a separate versioned migration, backup, authorization and rollback design.

Home adds a distinct `AndromedaMemoryCommand.sessionDump` case. Serial integration supplies its exhaustive guidance branches and corrects the historical parser assertion that collapsed dumps into journals. Existing outcome case signatures stay source-compatible for preview and view consumers. This source repair is not compiler or visual evidence.

### Recall outcome contract

Both models retain a complete typed recall outcome in `lastRecall`: hits plus `MemoryClientRecallStatus` with independent `vault` and `semantic` values. Each source is `completed`, `skipped(reason)`, or `degraded`; legacy `unreported` evidence conservatively maps to `degraded`, never to completed. Skip reasons remain typed. Arbitrary service error prose is ignored.

The legacy `lastOutcome` tray is only a presentation projection of that result, not the full status contract. Empty recall always uses the typed status to distinguish healthy no-match, deliberately unsearched sources and incomplete search. Home nonempty results carry a safe summary and a degradation flag derived from **both** sources. HUD retains the full typed outcome and supplies the same safe summary through its existing activation-feedback model property without changing a View. This change does not redesign views or record snapshots.

New submits, dismissal and shutdown clear stale recall evidence. Generation checks reject suspended results from a superseded session. Cancellation is not reported as storage failure. A durably acknowledged capture is not negated by a postcommit cancellation check; abandoning presentation does not roll back a write. The HUD owns its work/timeout handles, cancels them on supersession/dismissal/shutdown, and clamps its timeout to a finite 1 ms–30 s interval. Capability adapters must cooperate with cancellation; this model is not a hard termination mechanism for an arbitrary injected noncooperative implementation.

Memory errors and new telemetry use finite categories/counts, never underlying diagnostics, payloads, durable IDs, paths or provider names. This is a memory-client boundary guarantee, not certification of unrelated project/health diagnostics.

### App-owned authority and installed capability integration

The visible app lifecycle owns the one selected authority. `attachMemoryServices(container:capture:retrieval:)` attaches already-constructed services that must all refer to that same container. The default `start()` retains the existing store selection; an initializer-injected `MemoryClientSession` causes start to skip disk setup entirely. No alternate default store is introduced.

After successful app startup, composition can obtain the exact already-open actor through `appOwnedMemoryAuthority`. A nil actor must yield not-ready, not a replacement store. The installed capability implementation can bind its authority to that actor using independently trusted running-build/store identity and an authenticated session. Fixture state is not installed identity evidence. App-owned request tasks must be cancelled/joined and the installed capability stopped before the model's `shutdown()` releases its references. The client model itself does not launch a listener, install a service, restart an app, or synthesize build identity.

Client visibility continues to use the shared local classifier and capture boundary. The runtime privacy policy and its stricter internal case are a separate runtime integration contract; these clients do not import the runtime module or equate its privacy enum with MemoryKit visibility. Sensitive-content forcing at capture remains a required independent defense.

## Verification and rollout

Authored model-injection tests exercise actual Home `execute` and HUD `submitQuery`, including in-memory production capture adapters and persisted provenance/tags. They cover zero-hit stage evidence, useful hits with a degraded optional source, safe error copy, injected lifecycle and cancellation. They deliberately do not open an installed store or issue a live optional probe.

The root package now registers dedicated HomeCore/HUDCore test targets for the authored sources, without dependency-version or lockfile changes. Tests and compilation have not been executed for this implementation. Existing focused persistence/privacy/retrieval/replay regressions remain intact. Installed capability identity and authorized acceptance remain separate gates; the [composition ADR](2026-11-30-memory-hardening-composition.md) records source wiring, not a shipped or acceptance receipt.
