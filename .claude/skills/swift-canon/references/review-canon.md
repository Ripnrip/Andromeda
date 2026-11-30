# Review Canon

Updated: 2026-11-30

Apply this general Swift PR discipline to any project. The update date records this document refresh, not validation of every referenced API, hook, or suite.

## 1. Keep scope honest

- Compile fixes should stay compile fixes.
- Snapshot churn should only appear when visuals changed or a real baseline update is intended.
- Server contract changes should not be hidden inside unrelated runtime fixes.

## 2. Let the compiler teach you

- Swift 6 sendability/isolation errors are not optional.
- Non-exhaustive switches matter.
- Deprecation cleanups should follow the platform's intended migration path, not ad-hoc suppression.

## 3. Visual proof should be real

- **Every behavioral PR carries a sequence/flow diagram** — Mermaid
  `sequenceDiagram`, `flowchart`, or `stateDiagram` of what the PR does,
  rendered to an image with the repository's available tooling.
  Pure docs/config PRs may mark "n/a — no behavior change" only when that is true.
  (Review law, 2026-08-12; extended across projects 2026-08-26.)
- Snapshot/UI PRs should carry body-level proof when the repo expects it.
- Use real images, stable links, or committed artifacts — not hand-wavy descriptions.
- Do not install diagram tools or run snapshot suites merely to validate pure docs.

## 4. Review thread hygiene

- Answer the actual comment.
- Resolve only after fixing or explicitly deferring with reviewer agreement.
- Do not merge with substantive unresolved comments just because the UI looks green.
- Merge only with **required CI green, no unresolved substantive comments in review bodies or threads, and required milestone proofs present**. COMMENTED findings count; zero unresolved threads alone is not clearance.

## 5. Generated code law

- Regenerate; do not hand-edit.
- Keep generated output separate from handwritten logic.

## 6. Testing law

- Pure logic → unit tests
- reducer/stateful logic → TestStore or equivalent
- UI rendering → snapshots when rendering changed
- critical full-path behavior → E2E sparingly
- pure docs → focused contract, link, or metadata checks; no default build or snapshot run

Enumerate the contracts affected by the diff, then choose the smallest truthful
proof. Run the focused relevant check once. Expand only for an observed failure,
flake, or uncovered contract and explain why. Exhaustive means relevant cases of
the affected contract, not every repository suite. Record exact commands, results,
skipped checks, and limits; never imply that unrelated suites or all CI passed.

## 7. Review-feedback audit law (bodies ≠ threads)

Automated reviewer findings can live in TWO places: inline threads AND the
review body itself. A body-only finding (no inline anchor) never appears in
thread counts — claiming "0 outstanding" from thread enumeration alone is
structurally wrong. (Scar: Andromeda PR #53, Aug 2026 — an unguarded-timer
P2 rode in three consecutive review *bodies*, invisible to a thread-only
sweep, until the user pushed back.)

Audit protocol before claiming all feedback addressed:

1. Enumerate every review thread — resolved and unresolved.
2. Dump every review body; strip the boilerplate block; read what remains.
   A file link + priority badge is a finding even with no thread.
3. Check for threads where the reviewer has the last comment — follow-ups
   hiding inside resolved threads.
4. Only then claim clean — and make the claim falsifiable by listing what
   was checked.

A finding repeated across review rounds means the previous fix didn't take:
read the delta between rounds ("reads the flag but never consults it" =
declaration without a guard).

## 8. The 15-question gate (review contract, 2026-09-10)

Answer every question with `PASS — <evidence/rationale>` or `N/A — <specific
reason>` before merge. An unchecked box or empty answer is not an answer;
N/A cannot excuse an applicable failure. Q1, Q2, Q6, Q8, Q9, Q14 are **merge
blockers**. Q3, Q4, Q5, Q7, Q10, Q11, Q12, Q13, Q15 require explicit judgment;
any unresolved substantive finding still blocks.

**Q1. Enums over magic strings.** Model closed sets as enums with exhaustive switches; use `CaseIterable` where tests should enumerate cases. Keep genuinely open input explicit at a typed boundary.

**Q2. Codable on the wire.** Encode production frames and valid fixtures from typed DTOs; preserve required explicit null members and test presence separately from absence. Use sorted output or a specified canonical writer only when ordering or exact bytes are contractual. Deliberately malformed raw fixtures and independent byte-oracle fixtures remain valid.

**Q3. Smallest clear expression.** Make functions versus properties honest about cost; choose `switch`, `guard let`, `if let`, and `for case let` for their actual intent. Surface I/O failures as typed errors or `Result`, not silent zero values.

**Q4. Protocol vs enum — the right tool.** Use protocols where implementations genuinely vary or tests need an effect boundary; model finite variation with enums rather than a protocol hierarchy.

**Q5. Functional Swift where it fits.** Use `map`/`compactMap`/`flatMap`/`reduce` for pure collection transforms; keep streaming or side-effecting loops when collecting would allocate, delay results, or hide effects.

**Q6. Actors / Sendable.** Isolate shared mutable state with actors or a justified synchronization invariant; require compiler-checked `Sendable` across isolation boundaries where needed. Justify every `@unchecked Sendable` in writing.

**Q7. Smallest honest lifetime model.** Choose value, one-shot `async` function, or `AsyncSequence` to match the real lifetime; support cancellation and termination for streams. Use Combine only at real publisher boundaries.

**Q8. Emoji telemetry at every decision point.** Emit privacy-safe typed events with consistent glyphs through one event surface for meaningful decisions; bridge to `os.Logger` and external observability where required. Glyphs supplement structured metadata, not replace it.

**Q9. Secrets & data posture.** Use typed environment allowlists rather than ambient inheritance; authorize before privileged side effects; keep PII and secrets out of logs and mirrors. Use the approved secret boundary, and report an unavailable broker rather than claiming it shipped.

**Q10. Xcode Previews.** Cover new or changed UI states: loading, empty, error, long content, Dynamic Type, and dark mode where applicable; use preview-parity checks where the repository has them.

**Q11. Snapshot tests.** Prove relevant rendering regressions with deterministic snapshots and inspect non-void evidence. Record committed baselines in the required CI environment; do not run snapshots for pure docs or nonvisual changes.

**Q12. Interaction feedback.** Provide intentional, platform-appropriate haptics for meaningful interactions, accessibility labels, and honest live states; respect Reduce Motion and available input methods.

**Q13. Performance.** Keep hot paths allocation-conscious, use deltas/cursors rather than unnecessary full copies, avoid synchronous I/O on UI/main or timeline execution, and check for accidental quadratic work.

**Q14. Contract-scoped exhaustive proof.** Enumerate affected contracts and prove relevant cases with the smallest focused check once; use `CaseIterable` and typed fixture builders where applicable. Behavioral changes need a rendered sequence/flow diagram; UI changes need a gallery; changed critical E2E paths need actual execution receipts. Record commands, results, and gaps without claiming unrelated suites passed.

**Q15. Better shape?** Ask whether a simpler API with fewer types or less indirection still satisfies Q1–Q14; explain the chosen shape and trade-offs in the PR.

Use `encodeNil(forKey:)` or a tested explicit-null wrapper for required null
members. Structural presence/null assertions are distinct from byte equality.
Normal `JSONEncoder` output is valid; `.sortedKeys` pins key ordering when
required, but is not a complete canonicalization scheme. Only an actual
exact-byte/signing contract requires its specified canonical writer and independent
byte oracle. Preserve intentionally malformed raw input (Exhibits 1, 5, 13).

**Enforcement is bounded:** the shipped `.githooks/pre-commit` checks staged
artifacts, optional Swift formatting, and lockfile churn; it does not implement
this entire gate or require `REVIEWED=1`. Compiler/lint/CI rules can cover narrow
mechanical checks, but proposed automation remains aspirational until its actual
implementation and scope are verified. Hook installation is a separate check.

Full skill: `../../swift-review-gate/SKILL.md`. Keep its Q1–Q15 text and the PR
template aligned; do not renumber historical anti-pattern exhibits.
