<!-- Thank you! Keep every section — write "n/a — <reason>" if it truly does not apply.
     Visual evidence + a sequence/flow diagram are required when the change affects them. -->

Updated: 2026-11-30

## What changed

<!-- One or two sentences. What behaves differently after this PR? -->

## Why

<!-- The user-facing or architectural reason. Link a public tracking issue or decision record if one exists; do not expose private tracker identifiers. -->

## Sequence / flow diagram (REQUIRED for behavioral changes)

<!-- Show what the PR DOES as a diagram — a Mermaid sequenceDiagram, flowchart,
     or stateDiagram of the behavior before/after. If nothing flows (pure
     docs/config with no behavior change), write "n/a — no behavior change".
     Render with available repository tooling and attach the image
     (or commit under docs/pr-<N>/). Do not install tools for pure docs proof. -->

```mermaid
sequenceDiagram
    participant A as Before
    participant B as After
    A->>B: (replace with the actual flow)
```

## Visual evidence

<!-- UI-affecting changes require rendered proof:
     PRs touching web/**: review the Web Visual Diff comment if the workflow ran;
     confirm the screenshot diff table appeared and every changed shot is intentional.
     Do not claim an automatic comment exists before inspecting it.
     PRs touching SwiftUI/AppKit surfaces: attach snapshot evidence
     (parity suite or CI-recorded baselines) or rendered preview images.
     Pure docs/nonvisual changes: mark n/a; do not run snapshots by default. -->

- [ ] Visual diff comment reviewed — every changed shot is intentional (or "n/a — <reason>")
- [ ] Sequence/flow diagram included above (or "n/a — no behavior change")

## Test plan

<!-- Enumerate affected contracts, then run the smallest relevant proof once.
     Record exact commands, test names/manual steps, observed results, and gaps.
     Expand only for an observed failure, flake, or uncovered contract; explain why.
     Pure docs need focused contract/link/metadata checks, not all suites or snapshots.
     Do not imply an unrun build, unrelated suites, or all CI passed. -->

Affected contracts:

Proof commands and observed results:

Not run / limitations:

- [ ] Relevant tests / build or documentation-contract checks passed — paste commands and results; mark nonapplicable checks n/a

## Review gate — merge blockers (swift-review-gate skill / review-canon §8)

<!-- Answer ALL fifteen with PASS — <evidence/rationale> or N/A — <specific reason>.
     Replace every "Answer:" placeholder. An unchecked box or empty answer is not an answer.
     Q1/Q2/Q6/Q8/Q9/Q14 are blockers; N/A cannot excuse an applicable failure.
     Judgment-tier findings still block when substantive and unresolved.
     Merge only with required CI green, no unresolved substantive comments in review
     bodies OR threads (including COMMENTED findings), and required milestone proofs.
     This is review policy: the shipped pre-commit hook does not enforce the entire
     gate or require REVIEWED=1. -->

### Six blocking questions

- [ ] **Q1. Enums over magic strings.** Model closed sets as enums with exhaustive switches; use `CaseIterable` where tests should enumerate cases. Keep genuinely open input explicit at a typed boundary.
  - Answer:
- [ ] **Q2. Codable on the wire.** Encode production frames and valid fixtures from typed DTOs; preserve required explicit null members and test presence separately from absence. Use sorted output or a specified canonical writer only when ordering or exact bytes are contractual. Deliberately malformed raw fixtures and independent byte-oracle fixtures remain valid.
  - Answer:
- [ ] **Q6. Actors / Sendable.** Isolate shared mutable state with actors or a justified synchronization invariant; require compiler-checked `Sendable` across isolation boundaries where needed. Justify every `@unchecked Sendable` in writing.
  - Answer:
- [ ] **Q8. Emoji telemetry at every decision point.** Emit privacy-safe typed events with consistent glyphs through one event surface for meaningful decisions; bridge to `os.Logger` and external observability where required. Glyphs supplement structured metadata, not replace it.
  - Answer:
- [ ] **Q9. Secrets & data posture.** Use typed environment allowlists rather than ambient inheritance; authorize before privileged side effects; keep PII and secrets out of logs and mirrors. Use the approved secret boundary, and report an unavailable broker rather than claiming it shipped.
  - Answer:
- [ ] **Q14. Contract-scoped exhaustive proof.** Enumerate affected contracts and prove relevant cases with the smallest focused check once; use `CaseIterable` and typed fixture builders where applicable. Behavioral changes need a rendered sequence/flow diagram; UI changes need a gallery; changed critical E2E paths need actual execution receipts. Record commands, results, and gaps without claiming unrelated suites passed.
  - Answer:

### Nine judgment questions — explicit answer or justified N/A

- [ ] **Q3. Smallest clear expression.** Make functions versus properties honest about cost; choose `switch`, `guard let`, `if let`, and `for case let` for their actual intent. Surface I/O failures as typed errors or `Result`, not silent zero values.
  - Answer:
- [ ] **Q4. Protocol vs enum — the right tool.** Use protocols where implementations genuinely vary or tests need an effect boundary; model finite variation with enums rather than a protocol hierarchy.
  - Answer:
- [ ] **Q5. Functional Swift where it fits.** Use `map`/`compactMap`/`flatMap`/`reduce` for pure collection transforms; keep streaming or side-effecting loops when collecting would allocate, delay results, or hide effects.
  - Answer:
- [ ] **Q7. Smallest honest lifetime model.** Choose value, one-shot `async` function, or `AsyncSequence` to match the real lifetime; support cancellation and termination for streams. Use Combine only at real publisher boundaries.
  - Answer:
- [ ] **Q10. Xcode Previews.** Cover new or changed UI states: loading, empty, error, long content, Dynamic Type, and dark mode where applicable; use preview-parity checks where the repository has them.
  - Answer:
- [ ] **Q11. Snapshot tests.** Prove relevant rendering regressions with deterministic snapshots and inspect non-void evidence. Record committed baselines in the required CI environment; do not run snapshots for pure docs or nonvisual changes.
  - Answer:
- [ ] **Q12. Interaction feedback.** Provide intentional, platform-appropriate haptics for meaningful interactions, accessibility labels, and honest live states; respect Reduce Motion and available input methods.
  - Answer:
- [ ] **Q13. Performance.** Keep hot paths allocation-conscious, use deltas/cursors rather than unnecessary full copies, avoid synchronous I/O on UI/main or timeline execution, and check for accidental quadratic work.
  - Answer:
- [ ] **Q15. Better shape?** Ask whether a simpler API with fewer types or less indirection still satisfies Q1–Q14; explain the chosen shape and trade-offs in the PR.
  - Answer:

## Secrets / data posture

<!-- Any secrets, credentials, tokens, PII, or user data touched, added, or
     exposed? Answer "none" explicitly if none were touched. -->

## Blast radius & rollback

<!-- What could this break outside its own module? How do we roll it back (revert commit / feature flag / migration down)? -->

## Self-evaluation

<!-- Complete every item. Write "n/a — <reason>" beside anything that does not apply. -->

- [ ] The title and What changed describe the user-visible or operational behavior accurately.
- [ ] Why explains the problem, decision, and intended outcome.
- [ ] The tracking issue or decision record is linked, or marked n/a.
- [ ] The change is scoped to the smallest practical surface.
- [ ] The sequence/flow diagram has committed Mermaid source, or is marked n/a.
- [ ] Diagram evidence is readable in both GitHub light and dark mode.
- [ ] UI-affecting changes include screenshots, previews, or visual-diff evidence.
- [ ] Happy paths and relevant failure/authorization paths were tested.
- [ ] Exact local validation commands and results are recorded above.
- [ ] CI results have been reviewed; failures, flakes, and pre-existing failures are distinguished.
- [ ] Tests cover regressions introduced or fixed by this change.
- [ ] Documentation, examples, and API/CLI help are updated where behavior changed.
- [ ] Compatibility, migrations, configuration defaults, and feature flags are addressed.
- [ ] Secrets, privacy, permissions, and externally exposed surfaces were reviewed.
- [ ] Logs, metrics, traces, and operator-facing evidence are present—or the observability gap is explicitly called out.
