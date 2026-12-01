# ADR: versioned, bounded projection recovery

Date: 2026-11-30

Status: implementation authored; compiler, focused execution and deployment validation pending.

## Context

A retry queue is derived recovery state, not canonical memory authority. A suspended delivery must not permit a subsequent snapshot rewrite to discard concurrent admissions. A returned retryable receipt is still a failure. An old queued sharing label is not continuing export consent. Returning from buffered file I/O is not an explicit persistence acknowledgement.

## Decision

### Version 2 operation log

The queue remains JSONL at the caller-supplied location. The old unversioned three-field entry (`memoryRecord`, `receipt`, `enqueuedAt`) is version 1. Version 2 appends typed frames with `version: 2` and an `operation` of `migrateLegacy`, `upsert`, or `acknowledge`. Frames use optional `entry`, `identity`, `revision`, and `admissionID` fields appropriate to their operation; malformed combinations fail closed. Dates retain ISO-8601 encoding. JSONEncoder owns encoding; sorted keys are not a cross-language signing/canonicalization claim.

A pending logical identity is `(memoryID, sinkID, checksum)`. Each new admission gets a distinct `admissionID`; subsequent attempt/receipt revisions retain it. Revision plus admission identity prevents stale acknowledgements, including a same-key remove/re-enqueue ABA race, from removing newer work. Pending replay admissions deduplicate against this logical identity. Acknowledgement is not a delivered-success ledger: after removal, a subsequent same-key canonical replay can create a new attempt. Delivery remains at least once.

Attempt reservation, receipt updates and acknowledgement each append a frame. No queue file is rewritten, truncated, deleted, reset, or compacted. Acknowledgements remove an exact live admission/revision from reconstructed pending state, not from historical bytes. Snapshot replacement is retained only as a deprecated API that throws `snapshotReplacementUnsupported`.

### Explicit non-destructive migration

Opening v1 is read-only. Its entries default to zero attempts, immediate eligibility, revision zero and a deterministic historical admission identity derived from the canonical event ID. Duplicate v1 pending identities coalesce in memory, retaining their original bytes and earliest admission. The first mutation, including a deduplicated enqueue acknowledgement, appends and synchronizes a `migrateLegacy` marker before any v2 updates. The entire legacy prefix remains intact. After v2 begins, new unversioned entry lines are rejected rather than misinterpreted as compatible concurrent old writers.

Unknown versions, invalid receipt bindings, malformed frames, empty interior lines, or an unterminated tail block loading. No malformed line is skipped and no torn tail is repaired automatically. Version 2 upserts require monotonic revisions within an admission. Acknowledgements must match the live admission and revision. A separately opened queue validates the entire bounded log before use.

Old implementations cannot safely write v2. Their v1 decoder fails on v2 frames; they must not be allowed to append old-format entries. Deployment therefore requires exclusive ownership and a coordinated reader/writer upgrade. Do not point old and new actors/processes at the same queue. There is no interprocess lock or multi-instance path coordination contract.

### Persistence acknowledgement and ambiguity

`DurableRetryQueue.enqueue` returns `synchronized` or `alreadyPending`. Both require a successful file/directory synchronization barrier. Duplicate admission performs a barrier without adding another entry. The producer protocol remains source-compatible: normal return acknowledges synchronized pending recovery; `ProjectionRuntime.enqueueAcknowledged` exposes the concrete acknowledgement explicitly.

The local adapter appends through a native regular-file descriptor, uses `FileHandle.synchronize()`, then synchronizes the containing directory and checks close outcomes. It rejects final-component symlinks and non-regular queue files. The explicitly selected parent directory must already exist; the adapter does not create an unsynchronized ancestor chain. Parent-directory provisioning belongs to the existing owner, not this retry service. The environment must provide a trustworthy local regular filesystem and exclusive queue ownership. An OS synchronization receipt is not a physical power-loss, filesystem-health or installed-recovery attestation.

A known pre-write failure returns `unavailable`. Any potentially partial write or lost synchronization/close acknowledgement returns `persistenceAmbiguous` and poisons that queue instance. It refuses subsequent pending-state acknowledgements or writes. There is no automatic reset. A separately authorized reopen can validate an unchanged, complete log and establish a new barrier; malformed/torn bytes remain blocked pending a separately designed, non-destructive recovery procedure. Never truncate a tail or retry an ambiguous append in the same poisoned actor.

The injectable `RetryQueueFileIO` contract requires `unavailable` only when no bytes changed; any uncertainty must be classified as ambiguous. Fixtures model this contract, not installed disk behavior.

### Exclusive bounded delivery

An exclusive queue-level lease prevents overlapping drains, including different runtimes sharing one queue actor. A second drain gets a finite `drainInProgress` result and a count/category busy event. Enqueue remains available while an asynchronous sink is suspended. Reconciliation operates only on the processed admission/revision, so concurrent unrelated enqueues cannot be replaced away.

Defaults are five attempts, at most 64 considered entries per pass, a 30-second cooperative deadline, five-second exponential initial backoff and a one-hour backoff ceiling. Boundary validation rejects non-finite or excessive settings; caps are 100 attempts, 256 considered entries, 300 seconds and one day of backoff. Attempt reservation is durable before invoking a sink. Backoff and attempt exhaustion retain the item and produce typed blocked outcomes. Blocked-prefix starvation is mitigated by a rotating in-memory batch cursor; no persistent ordering or fairness across process restarts is claimed.

Backoff must be at least one second. Persisted next-attempt timestamps round up to a whole second, so the existing second-resolution ISO-8601 encoding cannot shorten the promised delay after reopening.

Queue capacity is finite: defaults are 16 MiB total log bytes, 4,096 pending entries and 256 KiB per frame. Injectable limits are clamped to finite maxima. Record string payloads are checked before encoding. At capacity the queue fails without discarding state; no automatic compaction or retention cleanup is introduced. A reservation can fit while a later acknowledgement cannot: the accepted sink effect then remains unacknowledged pending recovery, and may be replayed. This is deliberate at-least-once ambiguity, not exactly-once delivery.

Returned `retryableFailure` and `skipped` receipts remain pending with the actual receipt. Only a correctly bound committed receipt permits acknowledgement. Wrong memory/sink/checksum/schema receipts retain the reserved item with a typed mismatch result. Missing sinks and ambiguous duplicate sink registrations are observable blocked outcomes, not silent drops. Caller or sink cancellation propagates immediately out of the delivery loop; unprocessed and unacknowledged entries remain pending. No post-enqueue-commit cancellation check falsely negates a successful queue acknowledgement.

Deadlines use structured task groups: cancelled operations are joined, not detached. Injected sinks and canonical resolvers must honor cancellation. Swift cannot forcibly terminate arbitrary noncooperative Swift code; the worker does not claim a hard wall-clock bound for such implementations or leak background work to manufacture one. At most one delivery and its deadline child are active. Local filesystem syscalls also rely on the supported responsive-local-filesystem contract.

### Current authority and privacy

The composition root must inject `ProjectionRuntime.CurrentMemoryResolver`, resolving an authoritative current record by stable memory ID. No default operational-store lookup or queued-payload fallback is invented here. Missing resolver, failed resolver, missing record, or changed canonical event/checksum blocks delivery and retains work. The resolver must reflect current revocations/privacy policy; a stale derived cache alone is insufficient.

For a matching current canonical record, retry calls both `MemoryPrivacyPolicy.isExportable(record)` and `sink.accepts(record)` before delivery, then exports the resolved record, not the queued snapshot. This depends on the shared memory-policy implementation. These checks authorize one immutable operation snapshot; they are not an atomic revocation transaction spanning a concurrent remote request. A stronger revocation barrier requires a separately designed canonical-authority/transport protocol.

Direct vector and Markdown writes independently invoke the shared privacy floor. Private/internal and credential/cloak content is skipped before embedding, transport, staging or publication, regardless of caller routing. Vector request DTOs preserve the existing v1 wire keys, bound dimensions/payload/response consumption and sanitize transport errors. No remote collection cleanup or revocation of already exported copies is performed.

### Markdown publication

The v1 note schema remains unchanged. A uniquely named staging file is created exclusively and synchronized. For an absent destination, a native hard link creates the complete note atomically without replacing a racing destination. Existing regular-file destinations use native atomic rename replacement. Cross-volume publication fails instead of copying partial bytes. Only the staging file actually created by this operation is cleaned up; unrelated temporary files and non-file destinations are not removed. Cleanup failure has a finite error and an observable count. This is projection publication, not a canonical-store power-loss guarantee.

### Observability

Retry results distinguish committed, retained retryable failure, sink-skipped, blocked reasons and deadline exhaustion. Runtime status and default OSLog events contain only finite state and counts. An injected telemetry adapter receives the same payload-free summary. Identity-bearing receipts are operator API results, not telemetry fields. Composition must use disposition/summary counts, rather than interpreting every returned outcome as a sink attempt or every completed pass as an empty queue.

## Compatibility and rollback

No canonical memory model, journal, database schema, package manifest, lockfile or installed store is modified by this decision. Queue v2 is the explicit derived-format change. The current canonical policy resolver is a constructor integration requirement; absent wiring intentionally blocks retries. The shared privacy API and additive local-only privacy enum are separate dependencies.

The producer retry protocol still returns `Void`; concrete queue admission now returns a discardable typed acknowledgement. Consumers that explicitly required the concrete call to have a `Void` result must discard its acknowledgement. Vector error cases no longer carry arbitrary diagnostic strings or remote contexts; external source consumers pattern-matching the previous associated values must adopt the finite cases. These are deliberate source-API compatibility changes, not changes to the vector v1 wire payload or Markdown v1 schema.

Rollback must retain the complete v2 log and a v2-capable reader. Do not restore a legacy prefix over the current file, drop acknowledgement frames, wipe the queue, or let an old writer resume. An authorized future migration/compaction must preserve the complete source log in a legacy area, prove identity/attempt/acknowledgement equivalence and have its own ADR before touching durable data. No compactor or destructive recovery is authorized or shipped here.

## Verification status

Deterministic tests are authored for suspended enqueue, concurrent drain exclusion, returned failures/skips, cancellation, finite attempt/batch/deadline/backoff/capacity budgets, explicit acknowledgement and ambiguous I/O, stale revisions/admissions, v1 migration, unknown/torn logs, current policy reauthorization and direct vector privacy refusal without network fixtures. Scratch Markdown tests cover first creation, replacement, owned staging cleanup, privacy and cancellation.

No compiler, build, test, installed capability, service restart, real store, remote endpoint or power-loss experiment was executed for this implementation. Focused selectors are `MemoryV1RetrySafetyTests` and `MarkdownVaultProjectionTests`. Historical live projection suites must not be selected as a substitute for isolated proof.

```mermaid
sequenceDiagram
    participant Owner as Canonical owner
    participant Queue as Append-only queue
    participant Worker as Exclusive drain
    participant Policy as Current authority
    participant Sink as Projection sink
    Owner->>Queue: enqueue logical identity
    Queue->>Queue: append and synchronize
    Queue-->>Owner: explicit acknowledgement
    Worker->>Queue: acquire drain lease and bounded snapshot
    Worker->>Policy: resolve current canonical record
    Policy-->>Worker: current record or unavailable
    alt current policy and sink acceptance allow
        Worker->>Queue: synchronize attempt reservation
        Worker->>Sink: cooperative bounded delivery
        Owner->>Queue: concurrent new enqueue
        Sink-->>Worker: receipt or cancellation/failure
        alt correctly bound committed receipt
            Worker->>Queue: acknowledge exact admission/revision
        else failure or skipped
            Worker->>Queue: retain actual receipt
        end
    else blocked or unavailable
        Worker->>Worker: return typed retained outcome
    end
    Worker->>Queue: release lease
```

The sequence source is provided for review; no rendered-diagram or execution receipt is claimed.
