---
name: swift-skill
description: Andromeda Swift project overlay — apply truthful product surfaces, capability hiding, Swift-first implementation, focused proof, snapshot/gallery discipline, and repo-specific merge hygiene alongside swift-canon. Use for serious Swift/iOS/macOS review and implementation in Andromeda.
---

# Andromeda Swift Project Overlay

Updated: 2026-11-30

Apply this **Andromeda-specific implementation and review overlay** alongside the reusable [Swift canon](../swift-canon/SKILL.md). Preserve the existing iOS 17+, macOS 14+, watchOS 10+ baseline where applicable; newer compiler/SDK APIs require their own availability checks. This date records a documentation revision, not freshly compiled examples or live capability validation.

Use this when the ask is not just “write Swift,” but “write and review Swift without lying, scope-creeping, or breaking repository rules.”

## Pairing rule

```text
Domain/product truth (what Andromeda means) → current implementation + repo/domain docs
Swift craft + general review law (how to build it) → ../swift-canon/
Andromeda-specific truth, capability and merge law → this skill
```

Read [upstream best practices](../swift-canon/references/best-practices.md) before implementation/review and [modern Swift](../swift-canon/references/modern-swift.md) for dated release context. Do not copy a second general canon here. Apply stricter repository policy where applicable, but never interpret an older overlay shortcut as overriding compiler facts or platform availability.

This overlay covers:

- Swift 6 isolation/sendability at Andromeda package and capability boundaries
- compile-first PR slicing and package integrity
- truth-in-UI and truthful product status
- snapshot-testing, preview and PR gallery proof discipline
- Swift-first implementation, visible background ownership and privacy
- merge hygiene: required CI, substantive feedback, milestone proofs, no greenwash

## Defaults

| Area | Standard |
|------|----------|
| Language | Swift 6 language mode for migrated modules; compiler, SDK and isolation opt-ins tracked separately |
| UI | SwiftUI first; AppKit/UIKit bridges where needed; repository design tokens |
| Architecture | Project-pinned supported TCA 1.x for complex state; `@Observable` UI-owned stores, Sendable value clients |
| Async | `async`/`await` and documented `AsyncSequence` lifetimes; Combine at real publisher boundaries |
| Testing | Swift Testing, SnapshotTesting and TestStore where relevant to the diff |
| Server | Existing supported Hummingbird 2.x; generated contracts remain generated |
| Observability | Typed privacy-safe events; OSLog on Apple and existing portable logging/telemetry adapters |

These defaults do not authorize dependency, toolchain or deployment-minimum changes.

## Andromeda-specific non-negotiables

1. **Truth beats demo gloss.** Never represent spec, stub, placeholder, partial or unverified state as shipped reality.
2. **Capability names beat provider names.** Clients and satellite agents see stable capability IDs, not providers, raw model names, tracker brands, credentials or backend selection details. Keep resolution and secret injection behind approved typed boundaries.
3. **Compile-first before product expansion.** Repair the affected compile/package contract before broadening into unrelated design or product work. Docs-only changes need docs proof, not ceremonial builds.
4. **No maintained shell implementation.** Operational behavior belongs in Swift modules, typed CLIs/installers or explicitly approved external boundaries; shell snippets are documentation only. Do not add invisible jobs or watchdogs.
5. **Public product surface only.** Follow [public-repository rules](../../../docs/PUBLIC-REPO-RULES.md): no real home/host/channel/workspace identifiers, fleet/operator locations, private topology or personal signatures in public source/proof.
6. **No merge with unresolved substantive feedback.** Required CI green + no unresolved substantive findings in review bodies or threads + required milestone proofs. COMMENTED reviews count; zero threads alone is not clearance.

## Workflow

### New feature

1. Read [upstream anti-patterns](../swift-canon/references/anti-patterns.md) before protocol/JSON/process code; preserve historical exhibit numbers.
2. Read [functional Swift](references/functional-swift.md) and [concurrency](references/concurrency.md) for pure core, typed boundaries and ownership.
3. Read [upstream dependency injection](../swift-canon/references/dependency-injection.md) for initializer seams and visible composition roots.
4. Pick [TCA](references/tca.md) or [SwiftUI state](references/swiftui-state.md) according to actual complexity and supported packages.
5. Compose [views](references/swiftui-views.md), then define [preview fixtures](references/previews.md) and [focused tests](references/testing.md).
6. Apply [Andromeda review law](references/andromeda-review-canon.md) and answer the [canonical 15 questions](../swift-review-gate/SKILL.md) in the existing PR template; do not maintain a divergent questionnaire here.

### SwiftUI surface

Read [state](references/swiftui-state.md), [views](references/swiftui-views.md), [animations](references/animations.md), [motion/haptics](references/motion-haptics.md), [accessibility](references/accessibility.md) and [upstream typography](../swift-canon/references/typography.md). Read [DESIGN.md](../../../DESIGN.md) before UI work; use semantic tokens, never raw color literals. Check [upstream components](../swift-canon/references/animated-components.md) before hand-rolling, without assuming a private library is installed. Use [custom Liquid Glass](references/liquid-glass.md) only for scoped requested design work.

### Platform extension

Read [platform extensions](references/platform-extensions.md) and [macOS patterns](references/macos-patterns.md). The product owns the shipped surface list; an example does not prove an intent/widget/panel exists.

### Server / telemetry

Read [Hummingbird](references/hummingbird.md), [telemetry](references/opentelemetry.md), [upstream generated-code law](../swift-canon/references/openapi-server.md) and [SPM](references/spm.md). Use [Combine](references/combine.md) only at real publisher adapters.

## Quick rules

### State and concurrency

- Keep `@State` private. One-time initializer seeds are valid for owned state, not synchronization with changing parent values. Use plain references for observable reads and `@Bindable` only when writable bindings are needed.
- Isolate UI mutation to `@MainActor`; Observation is not synchronization. Transfer Sendable snapshots, not live persistence objects, across isolation boundaries.
- Swift 6 language mode already includes complete checking. Record compiler/language mode/default isolation/upcoming features separately; do not redundantly enable `StrictConcurrency` as an upcoming feature in Swift 6.
- Bound task-group fan-out; own unstructured task handles, cancellation and outcomes. Awaited Swift 6.2+ `@concurrent` async helpers are not detached-task aliases.
- Define buffering, overflow, completion and termination for streams. Bridge publishers at clients, never directly in reducer state.
- Static tables need Sendable payloads or appropriate isolation. Read [upstream subprocess law](../swift-canon/references/cli-and-process.md) for concurrent pipe drains, deadlines and bounded teardown.

### Product truth / capability curtain

- Do not invent stores, brokers, doctor success states or “live” skills. Show `planned`, `partial`, `unwired`, `unverified` or `demo` when that is the evidence.
- Keep the six pillars in view: Memory, MCP host, Skills, LLM proxy, Secrets broker and Fleet runtime. Verify implementation/proofs, not merely an aspirational charter or old status table.
- `infer.write` is a deprecated episodic-store alias, not LLM inference; do not advertise it as generation or put it on new client menus.
- Call the stable capability before plumbing multiple backends. If the boundary is unavailable, report the gap rather than silently routing around it or claiming a broker shipped.
- Missing visibility defaults private; credential/cloak content is internal. Sanitize before mirrors/export; never expose raw environment keys or secret values.
- Context7 documentation is non-prescriptive; no core implementation/dependency is implied. Any future adapter requires its own scoped design and proof.

### PR scope and proof

- Compile/package/gate fixes stay narrow; no smuggled design-system rollout or public contract rewrite.
- Enumerate affected contracts, run the smallest relevant check once, expand only for an observed failure/flake/uncovered contract, and record results and limits.
- Behavioral changes need rendered sequence/flow proof; changed UI needs a **gallery in the PR body**. Label recorded regression baselines separately from actual review renders.
- Use sanitized repo-backed committed assets and revision-pinned links; no private artifact URLs. Verify the gallery renders before claiming it does.
- No default snapshot run for nonvisual/docs changes. When recording is relevant, use the verifying environment, inspect non-void images and fresh execution provenance; unchanged bytes alone prove neither success nor failure.
- Derive settled content synchronously from an app-owned fixture/presentation input, not from hoping `.task` starts. Read public system Reduce Motion; do not write its get-only environment value or promote historical SPI.

### Observability and review

- Use privacy-safe typed decision events with consistent glyphs through one event surface, bridged to OSLog and required external observability. Glyphs supplement metadata, not replace it. See [upstream logging](../swift-canon/references/logging.md).
- Background work needs visible state, owner, controls and bounded lifecycle; logs alone are not visibility. Do not leak provider/configuration internals through the journal.
- Answer substantive feedback point-by-point; resolve only when code or an agreed scope disposition addresses it. Inspect review bodies and follow-ups as well as unresolved threads.
- The 15 questions are review policy, not proof of installed hooks or complete CI enforcement. Preserve the canonical blocker membership Q1/Q2/Q6/Q8/Q9/Q14.

### SwiftUI / TCA

- Extract subviews, keep `body` pure and IDs stable; ordinary value construction is normal, expensive services in rendering are not.
- Scope `.animation(_:value:)`; prefer transforms when suitable. Gate every effect on actual availability, motion preference and lifecycle.
- Use supported `@Reducer`/`@ObservableState` APIs and Sendable value clients with explicit test dependencies. Equatable actions need equatable domain failures, not `any Error`.
- Own `.run` effects/streams with typed cancellation IDs; no escaped sends or live persistence captures.

## Review checklist

- [ ] Upstream anti-patterns checked; historical scar dates/exhibits preserved
- [ ] Compiler, language mode, SDK/floor, isolation and sendability stated honestly
- [ ] Typed capability boundaries, pure logic and visible dependency composition
- [ ] Product status matches implementation; no provider/secret/private-location leaks
- [ ] Repository design tokens, native controls and accessibility respected
- [ ] Changed UI states have previews and applicable actual render/gallery proof
- [ ] Reduce Motion fallback and cancellable motion lifetime; still content is synchronous
- [ ] Tests match affected contracts; baselines/provenance are distinct from review renders
- [ ] Privacy-safe typed telemetry and visible background ownership
- [ ] Generated output untouched by hand; no collateral dependency/minimum changes
- [ ] PR scope stays within the stated gate; all 15 canonical questions answered or justified N/A
- [ ] Required CI, substantive-feedback audit and milestone proofs before merge; no unrun-check claim

## References

Retain these local project-application references; each points to the upstream owner of general craft.

| Doc | Topic |
|-----|-------|
| [functional-swift.md](references/functional-swift.md) | Pure transforms, composition, Result and wire contracts |
| [upstream anti-patterns](../swift-canon/references/anti-patterns.md) | Historical bad-code exhibits and approved replacements |
| [concurrency.md](references/concurrency.md) | Isolation, actors, streams, Sendable |
| [combine.md](references/combine.md) | Publisher ownership and bridges |
| [tca.md](references/tca.md) | Reducers, value clients, TestStore |
| [swiftui-state.md](references/swiftui-state.md) | Ownership and data flow |
| [swiftui-views.md](references/swiftui-views.md) | Composition, lists, sheets, performance |
| [animations.md](references/animations.md) | Implicit/explicit, phase, keyframe, completion |
| [motion-haptics.md](references/motion-haptics.md) | Platform feedback and motion accessibility |
| [accessibility.md](references/accessibility.md) | VoiceOver, text size and announcements |
| [previews.md](references/previews.md) | Preview matrices and deterministic fixtures |
| [testing.md](references/testing.md) | Focused behavioral/snapshot proof |
| [platform-extensions.md](references/platform-extensions.md) | Intents, TipKit, widgets and activities |
| [macos-patterns.md](references/macos-patterns.md) | Menu-bar, window and status-item lifetimes |
| [hummingbird.md](references/hummingbird.md) | Server edges, middleware and tests |
| [opentelemetry.md](references/opentelemetry.md) | Privacy, context and exporter lifecycle |
| [liquid-glass.md](references/liquid-glass.md) | Availability-scoped custom glass |
| [latest-apis.md](references/latest-apis.md) | Qualified migration guidance |
| [spm.md](references/spm.md) | Package boundaries and build settings |
| [anima-delegation.md](references/anima-delegation.md) | Conditional domain context, not a second craft canon |
| [andromeda-review-canon.md](references/andromeda-review-canon.md) | Truth, scope, public boundary, gallery and merge rules |

## Pairing with repo/domain context

Use the [charter](../../../ANDROMEDA-CHARTER.md) and [control-plane contract](../../../docs/ANDROMEDA-CONTROL-PLANE.md) for product context, checking their claims against current implementation and dated proof. Do not copy private operational detail into this public projection. A MemoryKit/control-plane PR pairs that domain evidence with upstream Swift craft and this overlay's truth, capability and merge law.
