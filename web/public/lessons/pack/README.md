# Swift engineering resources

Updated: 2026-11-30

The dated kit brings the reusable Swift canon, the Andromeda project overlay, all 15 review questions, best practices, the PR template and native UI/App Control notes together. Git remains the source of truth. This resource-refresh date is not a runtime health check or a claim that repository toolchains were upgraded.

## Complete kit

Download `swift-engineering-kit-2026-11-30.zip`. It contains the complete `.claude/skills/swift-canon/`, `.claude/skills/swift-skill/` and `.claude/skills/swift-review-gate/` trees, `.github/PULL_REQUEST_TEMPLATE.md`, readable handouts, an editable diagram and a release note. Existing references and historical exhibit dates are retained.

Extract into a temporary directory first. Inspect the contents before copying a chosen skill tree or PR template into an existing repository; do not overwrite unrelated local changes.

## Individual resources

- `swift-canon.zip` contains `SKILL.md` and every canonical Markdown reference, including `best-practices.md`.
- `swift-skill.zip` contains the project-specific overlay and its complete references. Use it alongside `swift-canon`, not as a competing general canon.
- `swift-review-gate.zip` contains the complete 15-question review skill. Q1, Q2, Q6, Q8, Q9 and Q14 remain merge blockers; other questions need a specific answer or N/A.
- `PULL_REQUEST_TEMPLATE.md` is byte-identical to the repository template. It includes all 15 questions and retains the flow, visual evidence, validation, secrets, rollback and self-evaluation sections.
- `best-practices.md` is a starting checklist with links to the full references.
- `swift-ui-design-resource.md`, `app-control.md`, `anti-patterns.md` and `sequence-diagram.mmd` remain readable/editable companions.

Skill ZIPs contain `.claude/skills/<skill>/…` paths for repository installation. For a personal registry, copy the extracted skill directory into that registry's supported location. Standalone `swift-canon.md` and `swift-review-gate.md` are readable copies, not complete installations: their linked references live in the ZIPs. Install the template at `.github/PULL_REQUEST_TEMPLATE.md`.

## Public export contract

Every canonical Markdown skill/reference member is retained. The exporter replaces developer-checkout examples with `<local-checkout>/<project>` and local proof-output examples with `<local-proof-output>/`. Generic installation paths remain. API/static copies use the same projection; canonical documents are not altered by packaging.

The API still serves only its four fixed existing artifacts. The additional project-overlay ZIP, best-practices handout and complete kit are static deployment-local downloads. No new API input, provider, credential or backend schema is introduced.

## Scope and proof

These are documentation artifacts. Availability does not imply that the Skills registry, broker, cross-store adapters or other runtime pillars are complete. App Control remains partial, with unwired surfaces marked as gaps. Version-sensitive Swift guidance cites official sources and preserves deployment-floor checks; illustrative framework snippets are not claimed to have been freshly compiled.

Use focused validation over changed contracts. Enumerate affected artifact/member and question sets, record the result, and expand only for a concrete failure or uncovered contract. Documentation-only edits do not require blanket snapshot runs. CI-recorded baselines and genuine review-page screenshots remain distinct.

## Maintainer rebuild

Run `swift scripts/BuildLessonBundles.swift` from the repository root. It creates fixed-order ZIPs with deterministic timestamps/modes, complete membership, exact template copies and the same public projection for static/API artifacts. Use `node --test web/tests/lesson-download.test.mjs` for focused download/export checks. Existing website build and hosting remain unchanged.
