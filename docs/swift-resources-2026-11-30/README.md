# Swift resource release — 2026-11-30

Updated: 2026-11-30

This release refreshes the general canon, project overlay, best-practices checklist and complete fifteen-question review contract. It does not upgrade the repository toolchain, deployment floors or runtime-pillar readiness. Historical scar dates and exhibit numbering remain historical.

## Affected contracts

The three skill trees remain complete; the complete kit contains 60 members; every source body has release metadata; the skill/canon/template questions match exactly; the public website is their intentional plain-text projection. The canon index contains all thirty reference files and the exhibit index retains all fourteen historical numbers in source order. The fixed download API still serves only its original four artifacts. The overlay, complete kit and best practices are static downloads.

## Observed focused validation

- `swift scripts/BuildLessonBundles.swift`: succeeded; canon 194,762 bytes, gate 7,729 bytes, overlay 79,741 bytes, complete kit 327,665 bytes / 60 members.
- Supplied skill-creator packager: validated and packaged all three existing skills; no managed skill installation or replacement.
- `node --test web/tests/lesson-download.test.mjs`: initial release extension passed 25/25 cases. The final website projection/index assertions first produced 24 passes and one failure: the test incorrectly appended a period to Q15's existing question mark. Only that fixture formatter was corrected; canonical question text did not change.
- `node --test --test-name-pattern "dated engineering kit" web/tests/lesson-download.test.mjs`: corrected final case passed, 1 test / 1 pass / 0 failures / 0 skips. It verifies all fifteen question bodies across review owners and the website, all thirty references, all fourteen historical exhibits in order, and the complete 60-member kit. The other 24 passing cases were not repeated.
- Decoded pattern audit: final scan examined 171 text/member payloads, zero findings. This covers configured pattern classes, not unknown secret encodings.
- `git diff --check`: final source check passed.
- `npm run build --workspace web`: final production build passed, all 18 pages generated. Existing configuration skips type/lint validation; this is not a full TypeScript or lint claim.

## Visual and behavior evidence

The catalog and Q14 images below are actual final production-preview screenshots, with loaded fonts and Reduce Motion. The flow images are deterministic Mermaid renders of [flow.mmd](flow.mmd), using the unchanged semantic palette from `DESIGN.md`. None is a newly recorded Swift snapshot baseline or an automatic visual-diff comment.

![Dated resource catalog, dark](catalog-dark.png)
![Dated resource catalog, light](catalog-light.png)
![Dated resource catalog, phone](catalog-phone.png)
![Scoped proof question, dark](gate-quality-dark.png)
![Resource publication flow, dark](flow-dark.png)
![Resource publication flow, light](flow-light.png)

Actual theme-button clicks switched dark → light → dark. The 390 × 1000 phone viewport had no horizontal overflow and retained the complete-kit CTA. The real review page contained exactly fifteen question cards and exactly the blockers Q1/Q2/Q6/Q8/Q9/Q14. Each diagram rendered ten complete nodes in both themes.

## Actual HTTP proof

Seven final production-preview responses returned HTTP 200. Each body was SHA-256 hashed and matched its prepared file; the four fixed API responses retained their expected attachment filenames and types.

| Download | Bytes | SHA-256 |
|---|---:|---|
| API: Swift canon | 194,762 | `baeb8dee4fb405ddac29155b685c1db10c20a892721b79cccb0c0dc5d6c1193b` |
| API: Review gate | 7,729 | `71e8f53851bc67165ec1c404f69933cd3ba9858852fcc51339bf60764c01b044` |
| API: PR template | 8,783 | `dd4ed4bf6057663ced1dd363ba395824961fde12e10fcb418bf502801308e252` |
| API: App Control | 7,259 | `a06313d20f5d2ef36c6514718a0af88d209fabaa344e5d96ba0dcf5d1a50cf9c` |
| Static: Project overlay | 79,741 | `05dc1d0dcd83ff6dee378bba716ef46ac0f6819eda9fbafb45b90b1557a97d49` |
| Static: Complete kit | 327,665 | `953d15f8e8e75dceb4a52d7a10c09497a2ee4e733ebcc6c3e0b643ddf3982b67` |
| Static: Best practices | 5,546 | `d1511c223906beceb45d1b1f9114a9581c8afae2476362fc96b5d8b69cbc4ac2` |

Hosted visual-diff comments, CI and production deployment are inspected separately after publication. These preview receipts are not a claim that those later stages have passed.

## Limits and rollback

No broad Swift/snapshot suite or repeated full TypeScript check was run. Existing Next configuration skips type/lint during build; the unchanged theme-provider declaration has a previously documented TypeScript baseline error. No backend, schema, credential, dependency, token or OS-minimum changes. No merge is authorized. Revert the resource commit for source rollback; use the previous READY production deployment for a deployment rollback. Existing Vercel settings, domains and protection are not changed by this release.
