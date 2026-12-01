# ADR: Ambiguous JSONL append containment and recovery

Date: 2026-11-30

Status: Proposed implementation; focused compiler and behavioral verification remain required.

## Context

An append can change canonical bytes before an I/O call reports failure. JSON, the line terminator, synchronization and handle closure are separate operations. Keeping the prior in-memory sequence/key index after such a failure and allowing another append can create duplicate sequences or concatenate a new record onto a torn tail. Returning cached replay rows during that interval can also make a recovery caller mistake a stale cache for disk reconciliation.

The journal must preserve canonical history, not silently select, discard, truncate, repair or rewrite it. It must not expose paths, payloads, keys, decoded values, parser coding paths or arbitrary operating-system error descriptions as diagnostic evidence.

## Decision

`JSONLineEventJournal` uses a synchronous, typed, injectable `JournalFileIO` boundary. A transaction does not suspend between writing and publishing the canonical byte snapshot, ordered records and key index. The default adapter writes JSON, writes LF, calls `FileHandle.synchronize()`, then closes its owned handle before returning success. A successful append receipt means those host API operations succeeded, not a hardware power-loss guarantee.

Opening/seeking failures before any write are finite unavailable outcomes and leave the owner ready. A failure after starting JSON write, newline write, synchronization or close is `JournalFailure.ambiguousAppend(stage)`. The journal retains the pending record and exact encoded bytes, leaves the acknowledged indices unchanged and enters `JournalState.ambiguousAppend(stage)`. `health()` exposes that finite state without content or identifiers.

While ambiguous, **all** append acknowledgements and replay calls fail with `blockedByAmbiguousAppend(stage)`, including a duplicate of an already acknowledged key or a replay filter that would return no rows. No implicit retry, replay refresh, reset or repair occurs. The stage identifies the last attempted step; it does not estimate how many bytes reached stable storage.

Cancellation before append I/O is propagated as `CancellationError` without a mutation. There is no cancellation check after a successful synchronization/close that could turn an accepted commit into a negative acknowledgement. File operations are synchronous and byte-bounded; this does not promise a hard deadline for a blocked operating-system filesystem call.

### Bounded explicit recovery

An exclusive owner may invoke `recoverAmbiguousAppend()` once per explicit attempt. It performs at most one bounded read and one synchronization call and has no automatic retry loop. It writes no canonical bytes.

| Observation | Typed outcome | State after attempt |
| --- | --- | --- |
| Owner already ready | `notRequired` without I/O | Ready |
| Exact old byte prefix and no additional bytes; fresh barrier succeeds | `confirmedNoAppend` | Ready, old canonical indices retained |
| Exact old byte prefix and the exact complete pending JSON plus LF; full validation and fresh barrier succeed | `recoveredAppend` | Ready, pending canonical record/index adopted |
| Old prefix shortened/changed | `blocked(canonicalPrefixChanged)` | Ambiguous |
| Partial, missing-LF, extra or otherwise unexpected suffix | `blocked(partialOrUnexpectedTail)` | Ambiguous |
| Read, validation or recovery-barrier failure | Finite `JournalFailure` | Ambiguous |
| Cancellation before the recovery barrier | `CancellationError` | Ambiguous |

A recovery outcome is not an append receipt. After recovery the caller must replay/validate canonical intent or repeat the same key, inspect the canonical non-inserting receipt and use the original identity. It must not process a newly generated candidate merely because its request key matched.

For a blocked tail, stop using the owner. Preserve the original file and private evidence, suspend writers and obtain separately authorized offline investigation with a byte-for-byte backup before proposing any remediation. There is deliberately no API to truncate the tail, remove a record, force readiness, clear history or choose a different destination as a repair. Repeating recovery without changing the underlying cause does not unblock it. No destructive migration is authorized by this ADR.

### Ownership and restart boundary

This is an owner-local safety contract, not a file lock, multi-instance admission mechanism or cross-process exactly-once protocol. An application must ensure a single active writer owns the file and exclude external replacement/mutation during append, validation and recovery. Recovery detects changed bytes in its read snapshot; it does not close an unsupported concurrent-writer race after that read.

Construction validates the complete bounded file and establishes a fresh synchronization barrier before publishing its loaded indices. A complete line left by a prior ambiguous attempt can therefore become canonical after reopening and successful synchronization. A partial or unterminated tail refuses construction. Neither path rewrites, repairs or discards bytes. Reopening is not installed-service restart proof, autonomous complete fanout recovery or a projection-success ledger.

## Persisted schema, compatibility and migration

**Persisted record schema and schema version remain unchanged.** `PersistedEvent`, `EventEnvelope`, `JournalAppendReceipt`, supported schema-version values, JSON encoding options and the JSON+LF writer format are unchanged. There is no sidecar marker, new on-disk configuration, database migration, journal rotation or destructive cleanup. Successful append order remains contiguous and keys remain unique. Loaded original identities, scopes, timestamps and source metadata are retained verbatim.

The explicit compatibility migration is a **validation/admission contract change, not a byte rewrite**:

1. Existing supported JSONL history within the bounds loads without rewriting and is synchronized before use. LF and CRLF framing and blank lines remain supported.
2. A nonempty file must end in LF. A formerly tolerated complete JSON object without LF, CR-only/Unicode-separator framing, malformed record, sequence gap, duplicate key, unsupported schema or invalid UTF-8 now fails closed with a finite category. Do not append a newline or drop a tail automatically to make it load. Retain the original for separately authorized offline migration planning.
3. Admission/read limits are fixed at 64 MiB per canonical file, 1 MiB per encoded record and 100,000 records. Pre-encoding traversal also charges variable UTF-8 strings and collection entries against a 1 MiB budget, reserving 4 KiB fixed overhead and 16 units per string. JSON escaping can expand admitted input before the exact encoded-size check; intermediate work remains bounded. These conservative limits can reject a candidate slightly below the encoded-size cap. Existing larger files/records are not shrunk or rotated: they are refused unchanged. Raising bounds or introducing segmentation requires a separately reviewed compatibility decision, not silent retention.
4. The concrete journal now exposes `JournalFailure` categories instead of raw Foundation/decoder errors or string-bearing domain errors. Consumers must not parse old diagnostic prose. `EventJournal` signatures remain source-compatible; the concrete initializer adds a defaulted I/O injection parameter.
5. For an already indexed key, the concrete journal returns the **canonical winner** with `inserted == false`, including when a newly generated candidate has a different event ID. It no longer throws the old payload-bearing key/ID conflict diagnostic. The candidate is never inserted or acknowledged as canonical. The runtime already handles non-inserting receipts by reloading and validating the full normalized intent before materialization; this preserves that supported race-recovery path. Direct journal consumers must follow the same receipt/intent contract. The in-memory implementation is not modified by this decision.

Rollback to an older reader does not add ambiguity containment or the fresh barrier. Do not downgrade while an owner is ambiguous, and do not treat an older reader's acceptance of an unterminated tail as remediation. Since bytes/schema do not change, no reverse data migration is performed or implied.

## Diagnostics and integration

Errors and state carry only finite operation/stage/corruption/resource enums. `JournalFailure.description` and `errorDescription` are fixed client-safe strings. There is no arbitrary `localizedDescription` bridge, parser-error forwarding or payload-bearing logging in the concrete journal/adapter. Successful receipts and canonical replay rows necessarily retain their existing identity/content contract; they are not telemetry and must not be logged wholesale.

The default constructor remains usable by existing composition roots without new package dependencies. `JournalFileIO.swift` is part of the existing journal target. No privacy-policy dependency is required: canonical privacy enforcement belongs before append and at authorized egress, not in an I/O recovery mechanism.

A composition root may surface `health()` and expose explicit recovery through an authorized owner control. It must not recover automatically inside a generic remember retry or map `blockedByAmbiguousAppend` to healthy empty history. Runtime, database, retry worker and server wiring are intentionally outside this change.

## Verification plan and limits

`MemoryV1JournalFailureTests` authors isolated typed scratch fixtures for partial JSON write, newline omission, synchronization failure, close failure, failure before writing any bytes, failed recovery barrier, unexpected prefix/tail, blocked cached replay, canonical identity/key-index retention, definite pre-write failure, cancellation boundaries, bounded reads/records, finite synthetic-marker diagnostics and fresh synchronization on reopen. Existing `EventJournalTests` and seeded replay/runtime regressions remain relevant focused selectors.

These tests are authored but **not executed by this implementation task**. Compiler/sendability correctness and actual fixture outcomes require focused serialized verification. No live journal, installed store, remote transport, power-loss experiment, installed acceptance, cross-process exactly-once or complete crash-recovery claim follows from these fixtures.
