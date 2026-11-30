# Andromeda Review Canon

Updated: 2026-11-30

Apply this **project-specific hard review law** alongside [upstream review canon](../../swift-canon/references/review-canon.md). Use the [canonical 15-question skill](../../swift-review-gate/SKILL.md) and [existing PR template](../../../../.github/PULL_REQUEST_TEMPLATE.md), not a duplicate questionnaire here. The date records a documentation revision, not executed hooks, CI, API or live-product proof.

Answer all Q1–Q15 with `PASS — evidence/rationale` or `N/A — specific reason`; blank boxes are not answers and N/A cannot excuse an applicable failure. Blockers remain **Q1/Q2/Q6/Q8/Q9/Q14**. All nine judgment questions require explicit review; unresolved substantive findings block regardless of tier. Preserve upstream historical scar dates/exhibit numbering.

## 1. Compile-first scope discipline

- Compile/package/gate fixes stay narrow.
- Do not smuggle design rollout, product reshaping, HTTP/runtime changes or unrelated cleanup under “green the build.”
- When authorized to restack an overgrown branch, preserve unrelated work and the correct base; never reset shared work to hide conflicts.
- Do not bump manifests, dependencies, language/isolation settings or OS floors merely to match a new reference. Docs-only edits need docs-contract proof, not ceremonial builds.

## 2. Swift 6 reality checks

Treat strict-concurrency failures as defects. Check non-Sendable payloads/captures, static tables, actor isolation/reentrancy, exhaustive switches and supported test APIs. Make plain crossing data Sendable instead of broad isolation that changes semantics.

Track compiler, language mode, SDK/deployment floor and isolation opt-ins separately. Swift 6 language mode already includes complete checking. Observation is not isolation; SwiftData access follows its owning context rather than a blanket MainActor claim. See [concurrency](concurrency.md).

Use typed Codable DTOs on production/valid fixture boundaries; required null differs from omission. Sorted keys are not canonical cross-language bytes. Malformed fixtures/independent byte oracles remain legitimate. Read [upstream anti-patterns](../../swift-canon/references/anti-patterns.md); do not renumber them or hand-edit generated output.

## 3. Truth in UI and product surfaces

Never let demo gloss become product lies. Do not claim shipped for spec, placeholders, unwired probes, aspirational backends, unavailable brokers or unverified capabilities. Label `planned`, `partial`, `unwired`, `unverified`, `placeholder` or `demo` to match evidence. A healthy static sample or successful build is not live capability execution.

Clients/satellite agents see stable capability IDs only. Keep provider/model/tracker brands, raw storage selection, secrets/configuration and operational details behind typed boundaries. `infer.write` remains a deprecated episodic-store alias, not LLM generation. Keep all six control-plane pillars in view without pretending every pillar is complete. Context7 prose is non-prescriptive, not a core implementation/dependency claim.

Call the capability first; if unavailable, report the gap before a deliberate scoped fallback. Missing visibility is private and credential/cloak content internal. Never leak real home/host/channel/workspace IDs, fleet/operator locations, topology or personal signatures into this public product projection. Follow [public-repo rules](../../../../docs/PUBLIC-REPO-RULES.md).

## 4. Snapshot and visual proof law

Changed behavior needs rendered sequence/flow proof; pure docs/nonbehavior changes may state truthful N/A. Changed UI/snapshots need a **gallery in the PR body**, not only a comment. Use sanitized committed repo-backed assets/revision-pinned URLs; verify actual rendering before claiming the gallery works. No private artifact links.

Label evidence explicitly:

- **Recorded snapshot baselines** — regression artifacts from the verifying environment
- **Actual review renders / package-surface proofs** — affected-surface renders from the stated revision, not automatically authoritative baselines

Inspect non-void content, compile/test execution and artifact provenance where recording is required. Unchanged bytes alone prove neither failed recording nor fresh rendering. Derive settled content synchronously from app-owned fixtures/policy, not hoping `.task` fired or writing get-only system Reduce Motion/SPI. Motion needs temporal proof and reduced-motion review; stills cannot prove timing or operability.

No default snapshot burden for nonvisual/docs changes. See [testing](testing.md), [previews](previews.md) and [motion/haptics](motion-haptics.md).

## 5. Merge hygiene

Merge only with **required CI green + no unresolved substantive review comments in bodies or threads + required milestone proofs present**. COMMENTED findings count. Zero unresolved threads alone is insufficient; inspect bodies and reviewer follow-ups even inside resolved threads.

Reply point-by-point. Resolve only after the code or a scope disposition with reviewer agreement addresses the concern. Required CI is necessary, not sufficient; never declare all CI green from a focused local docs check or an unrun suite.

## 6. Andromeda repo law

- Swift-first implementation: operational automation belongs in typed Swift modules/CLIs/installers; no project-maintained shell/Python automation added under this overlay. Documentation command snippets are not maintained automation.
- No invisible launch jobs, watchdogs or hidden daemons. Background work needs visible status, owner, telemetry, controls and bounded lifecycle.
- Meaningful decisions use privacy-safe typed event metadata and consistent glyphs through one event surface/OSLog bridge where required. Glyphs supplement machine-readable state; keep bounded journal/export budgets. See [upstream logging](../../swift-canon/references/logging.md).
- Respect package modularity and the [design contract](../../../../DESIGN.md); no raw colors or import cycles to obtain tokens.
- Generated code remains generated; effects authorize before privileged mutation, retries are bounded, cancellation/idempotency are explicit, and schema changes need migrations/decisions.

## 7. CI review law

Prefer CI that reflects the diff: reuse eligible SwiftPM artifacts, avoid redundant resolution and always-on unrelated E2E, and keep gating legible. Optimization must not hide skipped/failed steps or unmet required checks.

Q14 is exhaustive **affected-contract** proof, not every suite: enumerate contracts, run the smallest relevant check once, expand only for observed failure/flake/uncovered cases, and record exact commands/results/gaps. Critical changed E2E paths need actual execution receipts. Pure docs use focused metadata/link/scope checks.

Distinguish policy from enforcement. The refreshed canonical gate documents the shipped pre-commit scope (staged artifacts, optional Swift formatting, lockfile warnings), not all 15 questions or `REVIEWED=1`. Hook installation and complete CI enforcement require separate evidence; proposed rules stay aspirational until verified. Do not install hooks/tools or change workflows merely to validate this documentation.
