# ADR: Bounded recall process ownership and curtain limits

Date: 2026-11-30  
Status: Proposed; implementation and fixtures authored, compiler/behavioral verification pending

## Context

A result-count limit does not bound subprocess output or lifetime. The prior shared runner inherited the entire parent environment and stdin, retained stdout/stderr without a byte bound, and could return a timeout while a child or output drain remained alive. A signal number was also indistinguishable from an ordinary exit code. Separately, the curtain could pass a negative limit to a collection prefix before the lower-level fusion guard ran.

## Decision

Keep `ProcessRunning` as the injection boundary. `LocalProcessRunner` is the only production native lifecycle implementation in this change. On macOS, each operation has one serial queue and one timer, which own launch, nonblocking reads, cancellation messages, deadlines, termination and closure. No shell, semaphore, detached task, blocking pipe-drain worker or unbounded output stream is involved. Other platforms return the finite unsupported category without spawning.

The runner uses an exact executable-admission set, empty by default. Admission is an explicit assertion that the configured executable and its arguments are reviewed, trusted, native **leaf** behavior: no daemonization, descendant creation, process-group/session escape, descriptor transfer or external reaper. A four-byte Mach-O check additionally rejects nonnative files, but is not an attestation of behavior or a sandbox. Executable installation and symlink resolution must already be trusted; path admission does not eliminate local replacement races. Do not admit an interpreter or hook-capable command merely because its executable is native. The retrieval service admits only its configured native search executable. Other shared-runner callers fail closed until their distinct execution contract is reviewed; they must not silently broaden this admission.

A fresh process group is established atomically at spawn. TERM is followed by KILL after a finite grace on timeout, output overflow or caller cancellation. Exit is observed with `waitid` without reaping, preserving the leader's PID/process-group identity through final group cleanup. `waitpid` then confirms and reaps the direct child before ordinary completion, timeout or cancellation returns. Nonzero normal exit and signal termination remain distinct in `ProcessTermination`. The compatibility `exitCode` accessor is not a health predicate.

Process groups are defense in depth, not an arbitrary descendant sandbox. A descendant retaining an output descriptor beyond the finite EOF grace causes a containment failure; the group is killed and owned descriptors are closed without leaving drain workers. The runner reaps only its direct child. Descendants that escape the group or transfer descriptors are outside the admitted leaf contract, and there is no general descendant-reaping or hostile-code guarantee. An external waiter taking ownership is reported as `ownershipLost`, not healthy completion or ordinary cancellation. Cancellation must not hide that category.

All child environment values are fixed literals: `PATH=/usr/bin:/bin`, `LANG=C`, and `LC_ALL=C`. Nothing is copied from the parent environment, including HOME, credentials, dynamic-loader variables, proxy settings or search-tool configuration. Stdin is opened on the null device. Only explicit stdout/stderr descriptors are inherited; unrelated descriptors are closed by native spawn policy. An omitted working directory means the filesystem root, not ambient current-directory inheritance.

### Resource policy

| Resource | Default | Accepted range / ceiling |
| --- | --- | --- |
| Execution deadline | 2 seconds | finite 0.01–60 seconds |
| TERM grace | 0.1 seconds | finite 0.01–2 seconds |
| EOF grace after observed exit | 0.25 seconds | finite 0.01–2 seconds |
| Combined retained stdout + stderr | 1 MiB | 1 byte–8 MiB |
| Read chunk | 16 KiB | at most 16 chunks per stream per tick |
| Timer interval | 10 milliseconds | fixed, with 1-millisecond leeway |
| Argument count | caller supplied | at most 512 |
| Executable + arguments + working-directory UTF-8 | caller supplied | at most 65,536 bytes including terminators |
| Admitted paths per runner | empty | at most 64 |

Mutable settings are revalidated on every run. Output overflow aborts and returns a typed failure only after teardown; truncated JSON never masquerades as a successful search. Readers continue consuming/discarding bounded chunks during termination rather than accumulating output. Deadline observation is conservative: an operation not observed exited by its deadline is not declared late success. Budgets bound requested work and owned user-space buffers, not operating-system scheduling latency. After KILL the owner remains attached until direct-child exit is observed and reaped; no implementation can promise a hard upper bound on kernel failure or uninterruptible system calls while also promising confirmed reaping. This is not a real-time guarantee.

Lifecycle telemetry and injected observation contain only finite categories and bounded byte counts. Captured bytes, executable paths, arguments, environment and arbitrary dependency diagnostics are never logged. Retrieval storage errors cross one finite mapper, including dependencies that already wrap arbitrary strings in an error enum. Optional search failure classification distinguishes timeout, output budget, generic process failure, signal termination and malformed response.

The string-valued runner envelope requires strict UTF-8 on both streams; malformed bytes fail after cleanup instead of being replaced lossily. Legal base64 byte-valued search fields remain valid UTF-8 JSON and are unaffected. The direct unreaped PID is also signaled during teardown as defense against a leader changing groups; this is not a promise to find escaped descendants.

### Curtain entry policy

`MemoryComplexityCurtain.recall` validates before classifying the query, reading authority state, taking any prefix or invoking an adapter:

- Negative or greater-than-200 limits return `.invalidLimit`, no plan and no hits.
- Zero returns `.skipped(.zeroLimit)`, no plan and no hits.
- Empty input and observed cancellation return their respective typed skipped category.
- Valid limits 1–200 are passed to every route and bound accepted per-route output as well as fused results.

Authority tombstone suppression remains unchanged. The lower-level fusion guard is preserved but is not used as the facade's input-validation mechanism. Existing scoped fallback refusal, legal text-or-bytes search events, byte-only deliberate skipping and complete malformed-tail rejection remain intact.

## Compatibility and migration

This is an explicit source-level configuration/API change, **not** a persisted schema, outbox record, journal, database, external configuration-file or wire-format migration. No stored data is rewritten, removed or repaired. Existing `ProcessRunning` implementations and `ProcessRunResult(exitCode:stdout:stderr:)` fixtures remain source compatible. `RecallResponse` adds an in-memory outcome with a defaulted initializer parameter; legacy callers still compile, but should consume the typed outcome rather than infer success from empty hits. No planner edit is required.

Previously unrestricted `LocalProcessRunner()` calls are intentionally no longer authorized. Callers must either inject an appropriate existing `ProcessRunning` capability or explicitly establish a supported reviewed native-leaf contract. Commands with interpreter, hook or descendant behavior remain not-ready under this runner. Do not recover old permissive behavior by inheriting ambient environment or copying another runner into a backend. The retained large-output and timeout checks admit only `/usr/bin/yes` and `/bin/sleep`. Interpreter or unadmitted-path fixtures are not verification for this contract.

## Verification plan and limits

The focused `MemoryV1ProcessOwnershipTests` and `MemoryV1CurtainBoundsTests` cover native success, post-allocation spawn failure, fixed environment, null stdin, finite budgets, combined output overflow, fair dual-stream progress, TERM-resistant timeout/cancellation, signal identity, inherited-descriptor contract violation and marker-free diagnostics. Curtain tests exercise the actual facade for all intents, zero/negative/excessive limits, fail-if-called adapters, valid maximum and tombstone suppression.

The process test source has a compile-time standalone Swift-helper branch. CI compiles that branch into job scratch with `swiftc -D MEMORYKIT_PROCESS_HELPER` and supplies the absolute executable path via the test-only `MEMORYKIT_PROCESS_HELPER_EXECUTABLE` variable. Tests never invoke a compiler, shell, installed store, vault or provider. Missing helper injection is a failed prerequisite, not a skipped containment proof. The historical large-output and timeout checks admit only `/usr/bin/yes` and `/bin/sleep`; they do not restore interpreter admission.

Preserve the existing focused text-or-bytes and malformed-tail regressions. Do not run the broad historical retrieval suite, which includes a default live semantic probe. Compiler and behavior receipts remain required. None of these fixtures establishes installed capability acceptance, real-store identity, service restart durability or activated replication.
