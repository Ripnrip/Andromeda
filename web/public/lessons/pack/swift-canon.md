---
name: swift-canon
description: General Swift implementation and review canon. Use for Swift 6 concurrency, actors, Sendable, enums, dependency injection, logging, CLI processes, SF Pro typography, SwiftUI, previews, animations, haptics, snapshot tests, TCA, SPM, Hummingbird, and Swift OpenAPI generated-code discipline.
---

# Swift Canon

Updated: 2026-11-30

**Project-agnostic Swift implementation + review canon** for iOS 17+, macOS 14+, watchOS 10+, and modern server-side Swift. Scope newer APIs to their actual compiler, SDK and deployment availability.

Use this when the ask is not just “write Swift,” but “write and review Swift cleanly under Swift 6, platform-native UI rules, and strong testing discipline.”

This canon explicitly covers:

- Swift 6 strict concurrency / `Sendable` / actor isolation / static-state pitfalls
- enums, exhaustive switches, associated-value design, unknown/default handling
- dependency injection, CLI/process ownership, structured logging and privacy
- SF Pro and platform-native typography defaults
- SwiftUI, Xcode previews, animation, haptics, and accessibility
- snapshot-testing, deterministic rendering, and preview/test matrices
- TCA, async streams, client design, package boundaries, Hummingbird, and Swift OpenAPI generation
- PR and review discipline that generalizes across Swift repos

## Defaults

| Area | Standard |
|------|----------|
| Language | Swift 6 language mode for migrated modules; compiler, SDK and isolation opt-ins tracked separately |
| UI | SwiftUI first; AppKit/UIKit bridges when needed |
| Architecture | Supported TCA 1.x for complex state; `@Observable` for UI-owned stores, Sendable value clients |
| Async | `async`/`await` + `AsyncStream`; Combine at legacy boundaries |
| Testing | Swift Testing + SnapshotTesting + TestStore where applicable |
| Server | Existing supported Hummingbird 2.x |
| Observability | Existing telemetry SDK; OSLog on Apple, swift-log at portable server boundaries |

Read [best-practices.md](references/best-practices.md) before implementation or review for a concise checklist and dated stable-release context. These defaults do not authorize dependency, toolchain or OS-minimum changes. Read [modern-swift.md](references/modern-swift.md) before adopting newer syntax or isolation settings.

## General non-negotiables

1. **Compiler truth first.** Swift 6 sendability, actor-isolation, and exhaustiveness errors are design feedback, not cosmetic lint.
2. **Native over ornamental.** Prefer platform conventions, SF Pro, system controls, and standard accessibility behavior before custom chrome.
3. **Generated code stays generated.** Never hand-edit generated OpenAPI output; extend at adapters/wrappers.
4. **Tests should match the change.** Snapshot/UI burden when visuals changed; behavioral tests when logic changed; no fake confidence from the wrong layer.
5. **No merge with unresolved substantive review comments.** Reply, fix, resolve, then merge.

## Workflow

### New feature

0. `references/anti-patterns.md` — DO NOT WRITE LIKE THIS; read before writing
1. `references/functional-swift.md` — pure core, effect shell
2. `references/concurrency.md` — Sendable, actors, streams
3. `references/enum-design.md` — enum modeling, exhaustive switch discipline
4. `references/logging.md` — OSLog/portable logging, privacy, structured events
5. `references/typography.md` — SF Pro, text hierarchy, platform-native typography
6. `references/tca.md` OR `references/swiftui-state.md` — pick architecture
7. `references/swiftui-views.md` — compose views
8. `references/previews.md` — state matrix before full builds
9. `references/testing.md` — unit + snapshot + TestStore
10. `references/review-canon.md` — generic PR, scope, and merge law
11. `references/dependency-injection.md` — protocol boundaries, composition root, erasers

### SwiftUI surface

1. `references/swiftui-state.md` — property wrappers, `@Observable`
2. `references/swiftui-views.md` — extraction, performance, lists, sheets
3. `references/animations.md` — motion, transitions, keyframes, springs, shape morphing (VibeKit/Morphling-proven)
3b. `references/animated-components.md` — ready-made animated components (typewriter, glitch, swoosh, dots, counter, staged progress) — check BEFORE hand-rolling; use the project's declared component library
4. `references/motion-haptics.md` — haptics + Reduce Motion
5. `references/typography.md` — SF Pro, hierarchy, metrics
6. `references/accessibility.md` — VoiceOver, Dynamic Type
7. `references/liquid-glass.md` — iOS 26+ (when requested)

### Platform extension

1. `references/platform-extensions.md` — App Intents, TipKit, WidgetKit, watch
2. `references/macos-patterns.md` — MenuBarExtra, floating windows, NSStatusItem

### Server / telemetry

1. `references/hummingbird.md`
2. `references/opentelemetry.md`
3. `references/combine.md` — only for legacy publisher bridges
4. `references/openapi-server.md` — Swift OpenAPI generator, generated boundaries, Hummingbird/server integration
5. `references/spm.md` — package boundaries and version-sensitive build behavior

## Quick rules

### State

- `@State` private; `@Binding` only when child **mutates** parent
- iOS 17+: `@Observable` + `@State` for owned; `@Bindable` for injected bindings
- Never pass changing external values into `@State` / `@StateObject` initializers as a synchronization mechanism

### Concurrency

- `@MainActor` for UI mutation; observation alone does not provide isolation
- `Sendable` across isolation boundaries; inspect reference payloads
- `withTaskGroup` for bounded parallel independent I/O
- Bridge Combine → `AsyncStream` at client boundary — never in reducers
- Treat Swift 6 compiler warnings/errors about sendability as design feedback, not noise
- Static tables must hold Sendable values or be isolated appropriately
- Use **Mutex/Atomic** only where OS/toolchain availability permits; **typed throws** for closed error contracts
- Swift 6.2+ awaited `@concurrent` **async** helpers switch executors in the same task; `Task.detached` instead creates independent unstructured work requiring an owner
- Track MainActor default isolation and `NonisolatedNonsendingByDefault` as separate opt-ins; Swift 6 language mode already includes complete checking
- Swift 5.9+ `AsyncStream.makeStream()` needs explicit buffering and termination cleanup — see `references/modern-swift.md`

### CLI tools / subprocess discipline (see `references/cli-and-process.md`)

- Every runner owns a **deadline**, cancellation and bounded termination/reaping; drain stdout and stderr concurrently while running, then bound EOF cleanup after exit
- Ship fresh SwiftPM artifacts through a typed installer; inspect actual dylib/rpath layout and use signing appropriate to distribution
- Preserve the macOS 26 beta re-signing lesson as historical, not a universal signing requirement
- Verify UUID v5 namespace/name bytes against fixtures for cross-language identity; `NSString.CompareOptions` regex cannot dot-match newlines → `NSRegularExpression`

### Enums

- Prefer enums over stringly-typed status values
- Use associated values when payload belongs to the case
- Design for exhaustive switches; avoid defaulting away meaning unless forward compatibility truly requires it
- For SDK / generated / external enums, be explicit about unknown-case handling
- Derived labels/IDs via exhaustive `switch` — never `"prefix" + rawValue` (anti-patterns Exhibit 6; enforced by `canon/ast-grep/`)
- Call sites use `.rawValue`, never re-type a literal an enum owns

### Anti-patterns (`references/anti-patterns.md`)

- Never `@unchecked Sendable` on value types — fix the payload instead
- Never hand-roll JSON serialization — typed `JSONEncoder`/`JSONDecoder`; `.sortedKeys` stabilizes key order but is not canonical cross-language JSON
- Drain both child pipes concurrently with exit observation; never iterate `.bytes` per-byte for bulk reads
- If a `try?` probe order is load-bearing, document it and test it
- Settled snapshot state (reveals, text content alike) derives from the environment — never from a `.task` having fired (Exhibit 7, two scars)
- Snapshot environments are image + Xcode + fonts — a change to any leg is a record-all, compile-gated, provenance byte-diffed

### Logging

- Use `os.Logger` on Apple platforms; swift-log and existing telemetry adapters for portable servers
- Log structure and intent, not prose sludge
- Emoji prefixes can add fast-scanning meaning, but remain consistent and never replace real metadata
- No secrets, tokens, sensitive payload dumps or unclassified public error descriptions

### Typography

- Prefer SF Pro and system typography unless brand requirements explicitly override it
- Use semantic hierarchy first (`largeTitle`, `title`, `headline`, `body`, `caption`)
- Avoid arbitrary font stacks and decorative type unless the product truly calls for it

### PR scope discipline

- Compile/package fixes stay narrow
- Refactor, product-surface cleanup, server-contract changes, and design changes stay separate when they blur review truth
- Never smuggle a rollout into a green-the-build PR

### Snapshot / proof discipline

- Snapshot/UI PRs include a **gallery in the PR body**, not just a comment
- Use repo-backed image paths or committed gallery assets — never private artifact URLs
- Distinguish **recorded snapshot baselines** from **review renders / proofs**
- If a PR has no visual/UI changes, do not run snapshot suites by default just because snapshots exist

### Generated code / OpenAPI

- Never hand-edit generated files
- Keep generated client/server surfaces in dedicated modules or folders
- Regenerate deterministically from spec + plugin config + pinned versions
- Wrap generated shapes in handwritten adapters, not forks

### Review hygiene

- Answer every substantive review thread point-by-point
- Resolve threads only after the code or scope disposition addresses them
- Never merge while substantive unresolved comments remain, even if GitHub only shows “commented”

### SwiftUI performance

- Extract subviews; keep `body` pure
- `.animation(_:value:)` with value parameter
- Stable `ForEach` identity — never `.indices` for dynamic data
- Prefer transforms over layout animation

### TCA

- `@Reducer` + `@ObservableState` on the supported package version
- Clients: `Sendable` struct + `liveValue` / `testValue`
- Effects: `.run` with capture lists; `.cancellable(id:)` for owned streams

## Review checklist

- [ ] Strict concurrency — isolation, sendability and reentrancy reviewed
- [ ] Compiler, language mode, default isolation and feature flags stated separately
- [ ] Enum modeling and switch coverage are honest
- [ ] Logging is structured, privacy-safe, and not noisy theater
- [ ] Business logic out of `body` and views
- [ ] Typography platform-native unless deliberately overridden
- [ ] `#Preview` per major visual state
- [ ] Accessibility: `Button` not `onTapGesture`; labels on custom controls
- [ ] Reduce Motion fallbacks
- [ ] No deprecated APIs (`references/latest-apis.md`), subject to the supported SDK
- [ ] No canon anti-patterns (`references/anti-patterns.md`)
- [ ] Tests: pure functions + TestStore + snapshots where UI matters
- [ ] PR scope matches the stated gate / issue boundary
- [ ] Snapshot/UI PR body contains real gallery proof when visuals changed
- [ ] Generated boundaries respected; no hand edits in generated output
- [ ] No merge with substantive unresolved comments

## References

| Doc | Topic |
|-----|-------|
| `best-practices.md` | Dated release context and engineering checklist; read before implementation/review |
| `functional-swift.md` | Pure transforms, composition, Result, serialization contracts |
| `concurrency.md` | Swift 6, actors, AsyncStream, Sendable |
| `enum-design.md` | Enum modeling, exhaustive switches, associated values |
| `anti-patterns.md` | DO NOT WRITE LIKE THIS — real exhibits with canon fixes |
| `modern-swift.md` | Version-scoped 5.9→6.4 guidance and compiler/language/isolation distinctions |
| `cli-and-process.md` | Process deadlines, concurrent drains, signing/rpaths, UUID v5, regex |
| `eventkit-productivity.md` | EventKit Reminders/Calendar: watcher pattern, one-shot helpers, fan-out law |
| `logging.md` | OSLog/portable logging, privacy, structured and emoji events |
| `typography.md` | SF Pro, hierarchy, typography review rules |
| `combine.md` | Publisher bridges, operators |
| `tca.md` | Reducers, clients, TestStore |
| `swiftui-state.md` | Property wrappers, data flow |
| `swiftui-views.md` | Composition, lists, sheets, performance |
| `animations.md` | Implicit/explicit, phase, keyframe, springs, shape morphing, HUD theater |
| `animated-components.md` | VibeKit component inventory: typewriter, glitch, swoosh, dots, counter, staged progress |
| `motion-haptics.md` | UIImpactFeedback, NSHapticFeedback, motion a11y |
| `accessibility.md` | VoiceOver, Dynamic Type, announcements |
| `previews.md` | `#Preview`, `@Previewable`, fixtures |
| `testing.md` | Swift Testing, snapshots, TestStore |
| `platform-extensions.md` | App Intents, TipKit, WidgetKit, ActivityKit |
| `macos-patterns.md` | MenuBarExtra, NSWindow, NSStatusItem |
| `hummingbird.md` | Router, middleware, testing |
| `openapi-server.md` | Swift OpenAPI generation, contracts, Hummingbird integration |
| `opentelemetry.md` | Bootstrap, spans, metrics, exporters |
| `liquid-glass.md` | iOS 26 glassEffect |
| `latest-apis.md` | Deprecation migration table |
| `spm.md` | Package layout, dependencies, build-system migration |
| `review-canon.md` | Generic PR, scope, gallery, and merge rules |
| `dependency-injection.md` | Protocol boundaries, initializer injection, composition roots and erasers |

## Scope boundary

```text
Project/domain specifics  → project docs / project skill
Swift craft + review law  → swift-canon (this)
```

Layer repository rules on top of this reusable canon. The update date records a documentation revision, not a claim that every reference or example was compiled with the newest toolchain.
