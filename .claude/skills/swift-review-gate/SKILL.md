---
name: swift-review-gate
description: Apply the 15-question Swift and UI review gate while implementing and reviewing Swift PRs before commit or merge. Six questions are merge blockers; all fifteen require an explicit answer or justified N/A. Distinguishes review policy from shipped hook enforcement and requires contract-scoped proof.
---

# Swift Review Gate — the 15 questions

Updated: 2026-11-30

Apply this contract **as you work** and **during PR review**. Preserve its origin in the 2026-09-09/10 questionnaire sprint; the update date records this document refresh, not a claim that every API, hook, or suite was validated.

## How to apply

- Answer every question with `PASS — <evidence/rationale>` or `N/A — <specific reason>` in the PR. An unchecked box or empty answer is not an answer; N/A cannot excuse an applicable failure.
- **Merge blockers:** Q1, Q2, Q6, Q8, Q9, Q14. A PR failing an applicable blocker does not merge.
- **Judgment tier:** Q3, Q4, Q5, Q7, Q10, Q11, Q12, Q13, Q15. Review each explicitly; a substantive finding still blocks until addressed or explicitly deferred with reviewer agreement.
- Enumerate the contracts affected by the diff before choosing proof. Run the smallest relevant check once; expand only for an observed failure, flake, or uncovered contract, and record the reason. Do not run all suites or snapshots for pure documentation changes.
- Merge only with **required CI green, no unresolved substantive comments in review bodies or threads, and required milestone proofs present**. COMMENTED findings count; a green UI or zero unresolved thread count alone is insufficient.

## The 15 questions

### Type & expression

**Q1. Enums over magic strings.** Model closed sets as enums with exhaustive switches; use `CaseIterable` where tests should enumerate cases. Keep genuinely open input explicit at a typed boundary.

**Q2. Codable on the wire.** Encode production frames and valid fixtures from typed DTOs; preserve required explicit null members and test presence separately from absence. Use sorted output or a specified canonical writer only when ordering or exact bytes are contractual. Deliberately malformed raw fixtures and independent byte-oracle fixtures remain valid.

**Q3. Smallest clear expression.** Make functions versus properties honest about cost; choose `switch`, `guard let`, `if let`, and `for case let` for their actual intent. Surface I/O failures as typed errors or `Result`, not silent zero values.

**Q4. Protocol vs enum — the right tool.** Use protocols where implementations genuinely vary or tests need an effect boundary; model finite variation with enums rather than a protocol hierarchy.

**Q5. Functional Swift where it fits.** Use `map`/`compactMap`/`flatMap`/`reduce` for pure collection transforms; keep streaming or side-effecting loops when collecting would allocate, delay results, or hide effects.

### Concurrency & streams

**Q6. Actors / Sendable.** Isolate shared mutable state with actors or a justified synchronization invariant; require compiler-checked `Sendable` across isolation boundaries where needed. Justify every `@unchecked Sendable` in writing.

**Q7. Smallest honest lifetime model.** Choose value, one-shot `async` function, or `AsyncSequence` to match the real lifetime; support cancellation and termination for streams. Use Combine only at real publisher boundaries.

### Observability & security

**Q8. Emoji telemetry at every decision point.** Emit privacy-safe typed events with consistent glyphs through one event surface for meaningful decisions; bridge to `os.Logger` and external observability where required. Glyphs supplement structured metadata, not replace it.

**Q9. Secrets & data posture.** Use typed environment allowlists rather than ambient inheritance; authorize before privileged side effects; keep PII and secrets out of logs and mirrors. Use the approved secret boundary, and report an unavailable broker rather than claiming it shipped.

### UI (when UI changes)

**Q10. Xcode Previews.** Cover new or changed UI states: loading, empty, error, long content, Dynamic Type, and dark mode where applicable; use preview-parity checks where the repository has them.

**Q11. Snapshot tests.** Prove relevant rendering regressions with deterministic snapshots and inspect non-void evidence. Record committed baselines in the required CI environment; do not run snapshots for pure docs or nonvisual changes.

**Q12. Interaction feedback.** Provide intentional, platform-appropriate haptics for meaningful interactions, accessibility labels, and honest live states; respect Reduce Motion and available input methods.

### Quality

**Q13. Performance.** Keep hot paths allocation-conscious, use deltas/cursors rather than unnecessary full copies, avoid synchronous I/O on UI/main or timeline execution, and check for accidental quadratic work.

**Q14. Contract-scoped exhaustive proof.** Enumerate affected contracts and prove relevant cases with the smallest focused check once; use `CaseIterable` and typed fixture builders where applicable. Behavioral changes need a rendered sequence/flow diagram; UI changes need a gallery; changed critical E2E paths need actual execution receipts. Record commands, results, and gaps without claiming unrelated suites passed.

**Q15. Better shape?** Ask whether a simpler API with fewer types or less indirection still satisfies Q1–Q14; explain the chosen shape and trade-offs in the PR.

## Wire-contract notes

- A required `"id":null` member is not an omitted optional. Use `encodeNil(forKey:)` or a tested explicit-null wrapper; ordinary synthesized optional encoding can omit nil. Assert key presence and null structurally even if decoding maps both to nil.
- `JSONEncoder` owns normal JSON escaping and encoding. `.sortedKeys` controls lexicographic member order, not every detail of canonical JSON. Specify escaping, numeric representation, whitespace, and the canonical scheme only when the consumer requires exact bytes (anti-patterns Exhibits 1, 5, 13).
- Keep duplicate-key, truncated, invalid-type, and other intentionally malformed frames raw so the fixture retains the defect. Keep an independent legacy byte oracle when exact compatibility is the tested contract; do not generate both expected and actual bytes with the same encoder.
- PR #75 (2026-09-10) exposed unspecified default key ordering during a Codable rewrite. Treat that historical finding as a reason to pin a real byte contract, not as a universal ban on Codable or a demand to rerun every suite repeatedly.

## Enforcement ladder — policy is not implementation

1. **Current review policy:** authors answer Q1–Q15 in the PR template; reviewers inspect applicable blockers and substantive findings.
2. **Shipped hook scope:** `.githooks/pre-commit` blocks staged artifacts, optionally lints staged Swift when `swift-format` is available, and warns on lockfile churn. This file does not prove the hook is installed. It does not print or enforce all questions and does not require `REVIEWED=1`.
3. **Aspirational automation:** enum/literal, serialization, allowlist, and proof checks can become narrow compiler, lint, or CI rules. Q6 has compiler support; Q8 and Q14 need judgment as well as partial checks. Do not label a planned rule enforced without identifying and verifying its actual hook/workflow and scope.

Related canon: `../swift-canon/references/review-canon.md` §8 and `../swift-canon/references/anti-patterns.md`. Preserve exhibit numbers when citing historical findings.
