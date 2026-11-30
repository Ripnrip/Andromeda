# PR #114 — deploy-safe lessons and honest styling

The repair preserves all nine current-main lessons, the detailed case-study body, the native UI design resource, and all ten pack downloads. ZIP skills are complete installations; Markdown actions are labelled as readable resources. App/runtime status remains conservative, and the activity island is explicitly a disconnected demo.

Public memory and pillar copy names roles and stable capabilities, not backing providers, trackers, raw environment key names or operator locations. Only the local hot-store role is described as implemented hot storage; other index/coordination roles are explicitly proposed. The final production build and status screenshots include this copy correction, without promoting any pillar's readiness.

## Behavior and distribution

The public route uses an own-key allowlist before any filesystem access. Its four filenames, MIME values and attachment names are fixed. It reads only traced build-local files; no request-time archive subprocess or repository-parent read remains. Unknown inputs return 404, a missing build artifact returns a generic 404, and other read failures return a generic 500. Decision telemetry contains no request values, paths or error objects.

`swift scripts/BuildLessonBundles.swift` generates deterministic ZIPs with fixed timestamps, modes and ordering. All canonical Markdown reference members remain. The documented public export replaces local checkout/proof examples with generic placeholders without editing canonical sources. API/static ZIP copies and readable skill copies use the same projection. The PR-template copies match the current `.github/PULL_REQUEST_TEMPLATE.md` byte-for-byte.

## Validation receipts

- `npm ci --ignore-scripts --no-audit --no-fund`: existing locked website dependencies installed in the owned checkout; manifests and lockfiles unchanged.
- `node --test web/tests/lesson-download.test.mjs`: **23 passed, 0 failed, 0 skipped**. Exercises all four actual-handler artifacts, MIME/disposition/length/bytes, no-read rejection paths including prototype/traversal names, missing/I/O failures, complete ZIP member projection, API/static parity, template parity and tracing configuration.
- `npm run build --workspace web`: **passed**, Next.js 15.5.20. Built all nine lesson routes. Its existing configuration skips type/lint validation, so this is not a strict-typecheck receipt.
- Explicit `tsc --noEmit --incremental false -p web/tsconfig.json`: **not green**. The unchanged `theme-provider.tsx` reports a `next-themes` `ThemeProviderProps.children` declaration error in this workspace dependency layout. The provider source is byte-unchanged from current main; no permissive type flag or dependency change was added to hide it.
- Standard ZIP integrity checks and complete decoded-member tests pass. Two rebuilds before the export adjustment had identical hashes; the export-adjusted archives retain fixed deterministic metadata and full membership.
- Production build trace `web/.next/server/app/api/lessons/download/route.js.nft.json` contains all four bundle files.
- Real production browser requests returned 200 for all nine lesson routes and all ten pack resources. Unknown/failure branches are also covered by the actual-handler fixture suite.
- Separate real production HTTP proof: **11/11 passed** — four exact-byte/header downloads, six rejected unknown/prototype/traversal requests, and one unknown lesson slug. Missing-file and other I/O failures remain explicitly fixture-proven, not claimed as deployment failures exercised live.
- Firefox production-page checks: no horizontal overflow at 320, 375, 390, 1024, 1280 and 1440 CSS px; real theme-toggle interactions; compact lesson disclosure opens/closes; keyboard Tab→Enter activates the skip link and focuses `lesson-content`; detail-page filename matches the API contract.
- Source review found a P2 in the first archive export (local checkout/proof examples). Independent follow-up confirms it is **fixed**, with all 30 canon members and the review-gate member retained and CRC/member/projection parity verified. No remaining P1/P2 was found in that scoped follow-up. No merge authorization is implied.
- A decoded public-text/member scan covered **86 payloads with zero canonical-pattern findings**. This is a bounded pattern-based check, not a guarantee against unknown secret encodings.

## Rendered proof

These are **local production-page review screenshots**, not CI-recorded snapshot baselines. The Mermaid renders depict the committed source in light and dark themes. CI visual diffs and required hosted checks still need review after publication.

| Desktop dark | Desktop light |
| --- | --- |
| ![Desktop dark](lessons-overview-desktop-dark.png) | ![Desktop light](lessons-overview-desktop-light.png) |

| Phone dark | Phone light |
| --- | --- |
| ![Phone dark](lessons-overview-mobile-dark.png) | ![Phone light](lessons-overview-mobile-light.png) |

Full-page catalog/detail screenshots and the open phone disclosure are retained beside these compact review frames. Editable flow: [lesson-download-flow.mmd](lesson-download-flow.mmd). Rendered flow: [light](lesson-download-flow-light.png), [dark](lesson-download-flow-dark.png).

## Blast radius and rollback

Website lesson navigation, styling, public download assets and their API route only; no Swift backend, store schema, broker authorization, secret environment or fleet installer behavior changes. Existing hosting is unchanged. Revert the repair commit to roll back; the stale PR version’s deployment-root failure would return. No migration or feature-flag change is required.
