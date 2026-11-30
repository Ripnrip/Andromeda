# Andromeda lessons pack

Reusable Swift craft for agents and humans. **Git is the source of truth.** Downloadable skills are a public-safe projection of the current canonical sources; the PR template is an exact copy of the repository template.

## Downloads

| Artifact | Format | Contents |
| --- | --- | --- |
| Swift canon | `swift-canon.zip` | `SKILL.md` and the complete Markdown reference set |
| Swift review gate | `swift-review-gate.zip` | The 15-question review gate skill |
| PR template | `PULL_REQUEST_TEMPLATE.md` | The current repository template, including every review and self-evaluation section |
| App Control notes | `app-control.md` | Scope, shipped primitives, and explicit gaps |

The ZIPs contain `.claude/skills/<skill>/…` paths so they can be extracted into a repository. For a personal skill registry, extract to a temporary directory and copy the selected skill directory into `~/.agents/skills/`.

```console
unzip swift-canon.zip -d lessons-pack
unzip swift-review-gate.zip -d lessons-pack
mkdir -p ~/.agents/skills
cp -R lessons-pack/.claude/skills/swift-canon ~/.agents/skills/
cp -R lessons-pack/.claude/skills/swift-review-gate ~/.agents/skills/
```

The standalone `swift-canon.md`, `swift-review-gate.md`, and `anti-patterns.md` remain useful for reading. **Use the ZIP for a complete installation:** the standalone canon links to references that are not all present beside that Markdown file.

Install the PR template into a repository's `.github/PULL_REQUEST_TEMPLATE.md`. The Swift & Apple UI design resource is also available as `swift-ui-design-resource.md`.

## Public export contract

Every canonical Markdown skill/reference member is retained. The export replaces developer-checkout examples with `<local-checkout>/<project>` and local proof-output examples with `<local-proof-output>/`. Generic skill-installation paths are preserved. These explicit placeholders describe reusable instructions without distributing operator-local workspace/evidence locations. The canonical source documents themselves are not modified by the builder.

Both ZIP locations and readable skill copies use the same projection. Regression tests compare every decoded member against the independently specified projection, verify complete membership, and reject local checkout/proof markers. This is not a claim that pattern matching can identify every possible sensitive value; public-boundary review remains required.

## Scope and honesty

The canon, review gate, PR template, and UI design resource are documentation artifacts. Their availability does not imply that every Andromeda runtime capability is implemented.

App Control remains **partial**: its documented HUD scope is not universal control for every product surface. Invoke and other unwired surfaces must remain explicitly marked as gaps. See the lesson detail pages and linked canonical docs for current boundaries.

## Maintainer rebuild

Run from the repository root:

```console
swift scripts/BuildLessonBundles.swift
cd web
node --test tests/lesson-download.test.mjs
```

The Swift builder produces deterministic ZIPs with fixed timestamps and file modes, synchronizes public Markdown/template copies, and writes identical archives into the public pack and the deployment-local API bundles. The API reads only these fixed files; it does not archive files outside the web deployment at request time.
