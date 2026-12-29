# Changelog

All notable changes to Andromeda will be documented here.

## 2026-12-29 — Privacy markers next to punctuation

### Fixed
- Both privacy filters recognise cloak, secret and credential markers followed or preceded by punctuation, such as `cloak:x`, `#secret:x` and `cloak.txt`. Until now a memory marked to share could leave the device despite such a marker.
- `MemoryPrivacyPolicy` also recognises `password:x`, as MemoryKit's filter has since 2026-12-28.

## 2026-12-29 — Sealed syncs send only what was checked

### Fixed
- A sync with a seal verifier stops if a memory changes after its seal was checked. The 2026-12-28 change could have sent the edited text without checking it. No app calls the upload yet.
- `MemorySyncProbe cleanup` needs the run ID confirmed three times, and copies the records to disk before deleting them.

## 2026-12-28 — iCloud upload survives trouble

No app calls the upload yet. This changes the engine and adds a test-only app that runs it against real iCloud.

### Changed
- A sync sends only memories that differ from their iCloud copy, in groups of up to 100, and `SyncResult.completed` reports how many were already there.
- Stores of any size upload. Until now, more than 1,000 memories uploaded nothing. A sync with a seal verifier keeps that limit.
- When iCloud asks for a wait, the engine waits at least that long. A wait over 60 seconds ends the sync, and later calls leave iCloud alone until it's over.
- A failed sync says why: iCloud can't be reached, not signed in, storage full, or asked to wait. Only problems that waiting can fix are retried.
- `SystemDeviceStateMonitor` reports the real network state instead of always reporting Wi-Fi.
- The privacy filter's patterns are compiled once per sync, and its slowest pattern no longer rescans long words. The 1,001-memory test runs about six times faster.

### Fixed
- The privacy filter now recognises a named secret with no space after the colon, such as `password:hunter2`. Until now it was neither kept local nor redacted.

### Added
- `DeadlineCloudKitDatabase` makes iCloud requests give up instead of waiting for days while offline.
- `Tools/MemorySyncProbe`, a separate app with its own ID, container and store that uploads made-up memories only.

## 2026-12-28 — Memory stays local before any iCloud work

### Fixed
- The memory store now opts out of SwiftData's automatic iCloud sync, so giving the app an iCloud entitlement can't upload private memories around the visibility filter.
- Anima's placeholder sync client reports that sync is not available instead of reporting success.

### Added
- Canon lint rule `swiftdata-implicit-cloudkit` rejects any SwiftData store that doesn't opt out.

## 2026-12-27 — Memory v1 signed off on one Mac

### Fixed
- `install-cli` and `install-app` accept release builds that also declare the Xcode toolchain's Swift runtime path (#132).

### Verified
- Installed from `main` `720399b`, saved a test memory, restarted the app and read the same memory back. See the [runbook log](docs/proofs/memory-v1-testing-pass.md#execution-log).

### Not covered
- Live iCloud sync, copying memories between devices, and a live run of the deprecated `infer.write` name.

## 2026-12-24 — Documentation reset

### Changed
- Rewrote the README, control plane and memory architecture pages as short introductions.
- Trimmed the data contracts to the numbered sections source code cites, and the project-tracking page to its routing guide.

### Removed
- Dated proofs, plans, incident notes, host runbooks, superseded architecture drafts and per-PR screenshots. They remain in git history; older entries below still name them.

## 2026-12-14 — Memory v1 trust chain & installed acceptance runbook (twinkie)

**Tone hat:** Archivist with a compass
**Commit message of the day:** `docs(memory): add Memory v1 visual testing runbook and twinkie changelog entry`
**Steps taken (UTC):** Reconciled the full Memory v1 arc from the 2026-11-30 fail-closed seam through the 2026-12-10 activation prerequisites (`f5305cf`), degraded-recall HUD fix (`3e5eb4f`, macOS CI run `48636539122` green), and secondary-Mac fail-closed provisioning check; documented the end-to-end operator testing pass with Mermaid trust-chain, sequence, and exit-code diagrams.

### Added
- `docs/proofs/memory-v1-testing-pass.md` — plain-language origin recap, three Mermaid diagrams (trust chain, Launch #1 -> manual restart -> Launch #2 sequence, and troubleshooting exit map), copy-paste macOS 14+ GUI `Aqua` runbook (`install-cli`, `install-app --revision`, `memory-v1-store provision`/`inspect-pin`, `exercise`, manual quit/relaunch, `verify-existing`), and dated execution log.
- Cross-link from `docs/proofs/memory-v1-acceptance.md` to the new visual testing runbook while preserving the formal fail-closed contract verbatim.

### Verified
- macOS CI (`CI / Build & Test (macOS)`, run `48636539122`) green on `3e5eb4f` covering the four trust prerequisites (`AppBundleInstaller --revision`, `MemoryV1BuildAttestation`, `MemoryV1StoreIdentityStore`, `MemoryV1UnixServer`/`Client`) and the HUD degraded-recall fix.
- Fail-closed provisioning verified on a secondary macOS host without a pre-existing hot store: `install-app --revision` + `codesign --verify --deep --strict` passed, and `memory-v1-store provision` refused to fabricate a store (`storageUnavailable`, exit `1`).

### Not done yet
- Live installed acceptance pass (`provision` -> `inspect-pin` -> `exercise` -> manual quit/relaunch -> `verify-existing`) on a macOS 14+ GUI desktop host owning the live `anima-hot.store`, plus egress/replication proof and PR #120 merge gate.

### Reflection
- We spent two weeks refusing to fake a green checkmark — sealing the revision into `Info.plist`, checking `SecCode` around an open FD hash, pinning a `0600` sidecar to `NSStoreUUID`, and keeping the socket off until all four agree. Writing the map back down makes it obvious why every bolt is there before we turn the key.

### Easter egg
- Fake "installed" SQLite handles opened by the CLI: 0. Sidecars pinned to the real `NSStoreUUID` waiting for Launch #1: ready when the Mac is.

## Unreleased — Memory hardening candidate

- Implemented source changes for trusted-principal memory ingress, default-private/internal policy, ambiguous journal append containment, bounded durable projection retries, complete operational scope persistence, and atomic Markdown publication.
- Added capture cancellation/privacy and minimized sync metadata boundaries, bounded native recall process ownership, distinct client write kinds, and truthful degraded-recall evidence.
- Added an app-owned installed-capability lifecycle seam and registered its bounded CLI protocol. Activation remains not ready without trusted running-build/store identity and authenticated visible-app transport; no alternate store is substituted.
- Focused fixture suites and the effect-free acceptance harness passed on an isolated checkout. The harness still reports installed revision and store identity as not ready. Independent substantive review, installed restart/existing-read proof, live-store exercise, remote remediation and replication activation are not claimed.
- Implemented the build-attestation, `NSStoreUUID`-pinned store-identity and same-user authenticated-transport prerequisites, and wired the CLI to the running attested app. They are source-complete with focused unit tests; none has been exercised against an installed signed bundle, so installed acceptance is still not ready.
- Closed the outstanding independent-review finding that a partially degraded recall could read as an ordinary complete result on the app-control surface. The installed-acceptance contract, which still described those prerequisites as unimplemented, now matches the source.

## 2026-11-30 — Dated Swift engineering resources

- Refreshed the general Swift canon, Andromeda project overlay, best-practices checklist and review gate with dated source guidance while preserving historical evidence dates.
- Synchronized all 15 review questions across the skill, canon, PR template and website; six blockers and nine judgment questions now carry explicit answer fields in the template.
- Added the complete 60-member engineering kit, full project-overlay archive and best-practices download without expanding the four-artifact download API.
- The release date identifies documentation, not a toolchain upgrade or new runtime-pillar readiness. Existing deployment floors and design tokens are unchanged.

## 2026-11-30 — Deploy-safe lesson downloads and honest presentation

- Lesson skills now download as complete, deterministic ZIPs shipped inside the web deployment; Markdown resources and the current PR template retain accurate filenames.
- Preserved all nine lesson pages and the native UI design resource, with responsive catalog/navigation, keyboard skip access, and light/dark review evidence.
- Public skill exports replace local checkout/proof examples with explicit placeholders without dropping reference members.
- Status copy remains conservative and activity examples are visibly disconnected demos. This update does not claim new runtime pillars are shipped.

## 2026-10-14 — Every Swift colour on the design tokens (BIN-271 wave 2)

### Added
- `alert` token (`#FB817A` dark, `#BE2E31` light) across `globals.css`, DESIGN.md, `AndromedaPalette` / `AndromedaTheme` and both package `DesignToken` copies — the one destructive hue, for failed / blocked / contradicted. `BrandStatus.failed` (word FAILED) uses it.
- Orchestrator `DesignToken` mirror (dark + light) with a parity test; `OrchestratorPalette` is built from it.

### Changed
- HUD colours are aliases of `AndromedaTheme` (AndromedaHUDCore depends on AndromedaBrand). A yellow fleet / chain status now renders `partial` amber instead of alert-red or system orange; a server that isn't listening renders `spec` (offline) instead of alert.
- `raw-color-literal` canon lint is an **error**: a colour literal outside the token files fails CI. The Dreaming / memory-graph illustration colours are annotated exceptions in one block.

### Deprecated
- `AndromedaDomain.AndromedaColor` — use `AndromedaPalette` / `AndromedaTheme`. Its cases now carry their token values and are parity-tested.

## 2026-08-26 — Plans vault: memory bridge + herd-gather roadmaps (HAB-365 / HAB-362)

**Tone hat:** Archivist with a lantern 🏮
**Commit message of the day:** `docs: open the Plans vault — bridge + sweep roadmaps, event-law codified`
**Steps taken (UTC):** Verified MemoryKit's actual substrate against the year-old bridge draft (Realm→SwiftData correction; JSONOutboxAuthority already ships the push machinery); upgraded the plan DRAFT→PHASE-1 PLANNED with executable phases; opened `Plans/` as the home for executable roadmaps; wrote the terminal-sweep roadmap beside it.

### Added
- `Plans/` — the executable-roadmaps home (first residents below).
- `Plans/2026-08-26-memory-bridge-plan.md` — Andromeda ↔ claude knowledge-stack bridge: locked schema mapping, Phase 0 gateway surface (`POST /v1/memory/retain`, export, tombstone), pull-before-push ordering. Canonical copy; the `andromeda-sync` skill's BRIDGE-PLAN.md defers to it.
- `Plans/2026-08-26-herd-gather-roadmap.md` — terminal sweep → fresh Herd workspace (never fuses) → recap/filing pipeline; v1 shipped same day (HAB-362).

### Codified
- **Design law — the agent IS the log:** memory is event-sourced; worldview is assembled from agent-attributed events, projections are rebuildable derivatives. The bridge pushes retain/forget events (never state blobs), keeps `agent`/`provenance` first-class, surfaces `deadLetter` honestly, and never lets a recap masquerade as the record.

### Reflection
- The draft waited a year for an ingest endpoint that was half-built the whole time. Reading the source *is* the roadmap. 🏮

### Easter egg
- Realm ghosts exorcised: 1. Sweeps filed with evidence: 8 tabs. 🧹

## 2026-08-08 — Universal agent memory over MCP

**Tone hat:** Hacker 🕶️
**Commit message of the day:** `feat: open shared memory MCP capabilities to every agent`
**Steps taken (UTC):** Inspected the control-plane contract; composed `memory.store` and `memory.recall` into the bearer-authenticated MCP door; added agent-neutral provenance and round-trip tests; fixed Codex P1s for shared recallable scope, agent-namespaced idempotency, and safe recall limit parsing.

### Added
- Provider-neutral MCP tool serving and composition boundaries.
- `memory.store` and `memory.recall` for Letta, Hermes, Multica squads, and other bearer-authenticated MCP clients.
- SQLite-backed universal-agent write/read tests with explicit provenance and idempotency.

### Fixed
- MCP shared memory now uses a stable shared project scope so default `project` privacy remains recallable.
- Caller idempotency keys are namespaced by agent identity; conflicting replays are rejected instead of silently discarded.
- `memory.recall` validates `limit` before `Int` conversion so oversized finite JSON numbers return a tool error instead of trapping.

### Security
- Removed no authentication boundary: all agents use the same universal bearer interface, while upstream secrets and storage brands remain behind Andromeda's capability curtain.

### Reflection
- I felt proud we opened the library doors without tossing the keys under the cosmic doormat. 🔐

### Easter egg
- Memory moth count: 2 tools glowing, 0 Claude-shaped locks fluttering nearby. 🦋

## 2026-08-08 — AndromedaBrand terminal design system (BIN-229 / BIN-231)

**Tone hat:** Brand mechanic
**Commit message of the day:** `feat: salvage AndromedaBrand terminal chrome off main`
**Steps taken:** Lifted unique #35 terminal-brand delta onto current main (post design-system spine #34), and addressed Codex TerminalStyle review (FORCE_COLOR without TERM; Unicode gated by UTF-8 locale).

### Added
- `AndromedaBrand` target — `AndromedaPalette` (sRGB parity with `web/app/globals.css`), `TerminalStyle` (truecolor → 256 → plain, `NO_COLOR` / `FORCE_COLOR` honoured), `AndromedaASCII`, `AndromedaChrome`, SwiftUI `AndromedaTheme`.
- `andromeda brand` — prints the terminal design system: mark, palette, status vocabulary, degradation caveat.
- Branded start-up banners and status/doctor/setup chrome on `andromeda` and `andromeda-runtime`.
- `docs/ANDROMEDA-DESIGN-SYSTEM.md` and a Terminal (TUI) block on `/design`.
- `AndromedaBrandTests` — hex parity, colour degradation, ASCII-only art, FORCE_COLOR without TERM, UTF-8 locale Unicode gating.

### Not done yet
- 🚧 BIN-230 / BIN-232: `AndromedaHomeCore` / `AndromedaHUDCore` still use system / Domain tokens. Migrating them to `AndromedaTheme` requires re-recording SwiftUI snapshots on macOS.

## 2026-08-03 — Point-Free component screenshot constellation (BIN-229 / BIN-230 / BIN-232)

**Tone hat:** Hacker 🕶️
**Commit message of the day:** `test: snapshot every HUD component state`
**Timestamp / steps taken:** 2026-08-03 UTC — audited every SwiftUI surface, filled the missing success and primitive previews, then added a deterministic Point-Free image matrix for every HUD outcome in light and dark appearances.

### Added
- Xcode previews for stored, journaled, project-created, and project-updated outcomes.
- Xcode component galleries for every fleet-pulse status and selected/unselected memory rows.
- Point-Free `SnapshotTesting` coverage for all ten `HUDOutcome` branches in light and dark, plus the complete fleet-pulse state strip.

### Reflection
- I felt oddly proud giving every tiny status dot its own close-up; no component should have to audition off-camera. 🎬

### Easter egg
- Suspicious quasar count: 1 — it insists its visual diff is “artistically intentional.” 🌌


## 2026-08-02 — M5 setup + doctor on runtime v2 (BIN-212 / BIN-213)

**Tone hat:** Host mechanic
**Commit message of the day:** `feat: andromeda-runtime setup + doctor (BIN-212/213)`
**Steps taken:** Ported checklist UX from the Autocache MCP prototype onto Letta’s M4 Keychain curated broker.

### Added
- `AndromedaHostOps` — checklist models, guest `/mcp` config (no upstream secrets), Keychain presence/seed helpers, runtime probes.
- `andromeda-runtime setup` / `andromeda-runtime doctor` with `--dry-run`, `--yes`, `--fix`.
- `docs/SETUP-DOCTOR.md`, demo transcript notes, HostOps unit tests.
- `vercel.json` with GitHub deployments disabled so Vercel is not a CI gate.
- Agent merge gate documented (BIN-218): no merge with unresolved substantive review comments.

### Fixed (Codex on merged PR #30)
- P1: End-to-end Qdrant projection uses a per-run project/collection ID so concurrent CI cannot delete a shared Studio collection.
- P2: CI skips Tailscale/live Qdrant when `TS_AUTHKEY` is absent (fork PRs); build + unit tests still run.

### Fixed (Codex on PR #31)
- P1: Normalize GitHub broker paths before allowlist (reject `/repos/../..` traversal).
- P1: Remove `scripts/e2e-tools-broker-gate.sh` (no project-maintained Bash automation; live proof via Swift `setup`/`doctor` on Studio).
- P1: Control-plane status for `slack_proxy`/`github_proxy` restored to 🚧 (curtain IDs ≠ guest MCP names yet).
- P2: Doctor health/Qdrant probes require HTTP 2xx; `/health` also requires `status=healthy` JSON.

### Changed
- Runtime CLI subcommands: `serve` (default), `setup`, `doctor`.

### Security
- Guest mcp.json only references `ANDROMEDA_MCP_BEARER_TOKEN`; Keychain seed never prints token values; presence checks use `security` without `-w`.
- Broker GitHub path allowlist runs on normalized paths only.

## 2026-07-19 — Six Control-Plane Pillars Locked

**Tone hat:** Cartographer 🗺️
**Commit message of the day:** `docs: lock six Andromeda control-plane pillars`
**Steps taken:** Encoded Memory + MCP host + Skills + LLM proxy + Secrets broker + Fleet runtime as permanent product identity; honesty table so agents do not greenwash.

### Added
- `docs/ANDROMEDA-CONTROL-PLANE.md` — six pillars, capability curtain examples (`slack_proxy`, `github_proxy`, `write.too`), Fleet runtime observe-vs-mutate.
- `PROOFS/45-andromeda-control-plane-pillars-2026-07-19.md`

### Changed
- README big-picture section; ROADMAP pillar horizons; AGENTS + Charter product identity; WORKSPACE-READINESS product-scope note (flip still NO-GO); SURFACE-AREA + MEMORY-ONEPAGER pointers.

### Security
- Documented secrets-broker rule: never raw API key values in client/agent process env; UI agents stay HOME+PATH scrubbed.

### Reflection
- The constellation finally has six named stars instead of “HUD and maybe gateway.” 🛰️

## 2026-07-15 — Hummingbird Autocache Gateway

**Tone hat:** Thrifty engineer 🪙
**Commit message of the day:** `feat: port Autocache into the Hummingbird model gateway`
**Steps taken:** Turned montevive/autocache into Swift modules and wired them as the first live Hummingbird Anthropic proxy surface with ROI headers.

### Added
- Bootstrapped the Andromeda Swift package with `AndromedaCore`, `AndromedaAutoCache`, `AndromedaGateway`, and `andromeda` CLI.
- Ported Autocache cache injection, heuristic tokenization, pricing/ROI analytics, and savings history into `AndromedaAutoCache`.
- Added Hummingbird routes for `/v1/messages`, `/v1/models`, `/health`, `/metrics`, and `/savings` with Autocache-compatible response headers.
- Added architecture note `Documentation/Architecture/AUTOCACHE-SWIFT.md`.
- Added unit and router tests covering injection strategies, pricing, health, metrics, and missing API key errors.

### Changed
- Updated README quick start from aspirational to runnable `swift build` / `swift test` / `andromeda serve`.
- Advanced Gate B/D notes so the Autocache Anthropic surface is an explicit gateway milestone.

### Security
- API keys remain request-header or environment supplied; they are never logged in plaintext by the Autocache controller.

### Reflection
- Prompt caching finally has a Swift passport stamp instead of living only in a Go sidecar rumor. 🧾

### Easter egg
- One spare gold coin still rolls down the Autocache pipe whenever a system prompt clears 1024 tokens. 🪙

## 2026-07-14 — Gateway Constellation Plan

**Tone hat:** Astronomer 🔭
**Commit message of the day:** `docs: chart the gateway constellation before lighting the engines`
**Steps taken:** Turned the networking, MCP, model-proxy, privacy, and evidence discussion into a shareable Swift architecture plan with implementation stubs and canonical diagrams.

### Added
- Added a detailed Gateway architecture for Hummingbird, SwiftNIO, broad OpenAI-compatible routing, bidirectional MCP, encrypted evidence, privacy filters, and Phoenix telemetry.
- Added Swift interface stubs for capabilities, filters, providers, evidence, and human telemetry presentation.
- Added the version-controlled Main Brain with locked decisions, pinned memory direction, knowledge links, and staleness rules.
- Added the Gateway request/evidence sequence and interactive-motion specification.
- Added a README cover illustration for the Andromeda orbital command center.

### Changed
- Synchronized the README, charter, roadmap, module map, persistence direction, and MCP gate with the Gateway plan.
- Clarified that the portable core uses Hummingbird, SwiftNIO, and AsyncSequence while Apple frameworks remain adapters.

### Security
- Documented encrypted local raw evidence, pre-export sanitization, deny-by-default MCP invocation, and visible external-service ownership.

### Reflection
- The architecture feels calmer now that every packet has a passport, every tool has a permission slip, and every failure leaves a telescope trail. 🌌

### Easter egg
- Somewhere beyond the fallback provider, one tiny maintenance robot is labeling stars with typed identifiers. 🤖

## 2026-07-14 — Founding Documentation

**Tone hat:** Pirate 🏴‍☠️
**Commit message of the day:** `docs: hoist the visibility flag for Andromeda`
**Steps taken:** Established the first visible documentation surfaces and strengthened the plan around observability-first operation.

### Added
- Added the founding charter, README, outcome roadmap, and agent guidance.
- Added explicit rules against project-maintained Bash automation files and invisible launch/watchdog jobs.
- Added Mermaid architecture and mission-loop diagrams for sequence-friendly documentation.

### Changed
- Reframed migration around measured baselines, surfaced automation, durable events, and rollback gates.

### Security
- Clarified that retrieved text and model output are untrusted until provenance and policy authorize use.

### Reflection
- I felt proud we made the invisible gremlins put on name tags before touching the machinery. 🐛

### Easter egg
- Gator count stable: 3 seen, 1 suspicious ripple. 🐊
