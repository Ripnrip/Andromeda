# SwiftUI Views — Composition & Performance

Updated: 2026-11-30

Read [upstream views](../../swift-canon/references/swiftui-views.md) and the repository [design contract](../../../../DESIGN.md). Keep this a project application guide, not a competing UI canon.

## Composition

- Extract complex subtrees into concrete subviews.
- Prefer modifiers when only styling changes; distinct content/behavior may require branches. Stable IDs alone cannot preserve identity across unrelated structural branches.
- Keep `body` pure: no side effects, expensive computation or I/O. Ordinary value construction is normal; do not create expensive services/owned models in rendering.
- Button actions send actions or call short methods; business logic belongs in models/services.
- Use adaptive layout, not hard-coded screen dimensions. Use semantic tokens, never raw color literals.

## Performance

- Pass needed values, not giant configuration objects.
- Use List/lazy stacks when suitable for large collections.
- Use stable domain identity in dynamic/reordered ForEach; prefilter for predictable per-element view counts.
- Prefer concrete rows over unnecessary AnyView.
- Gate geometry-driven state updates and avoid feedback loops.
- `Self._logChanges()` is a debug-only, toolchain-scoped diagnostic, not a production dependency.

## Lists

```swift
ForEach(items) { item in Row(item: item) } // Identifiable domain values
```

## Layout and scrolling

Use relative layout. A generic container stores concrete Content from a result-builder initializer; a `@ViewBuilder let` declaration alone is not the ownership contract. ScrollViewReader plus stable IDs is a compatible baseline; newer scroll APIs need independent availability checks.

## Images

Downsample large encoded images to the required pixels during decoding off the render path; UIImage(data:) alone does not downsample. Cancel stale work and cache deliberately.

## macOS

Prefer native MenuBarExtra/window scenes. The scene `.windowLevel(.floating)` requires macOS 15; macOS 14 uses an appropriate AppKit boundary. Plain styling alone does not establish floating or cross-Space behavior. See [macOS patterns](macos-patterns.md).

## Project proof

Render capability-level labels and truthful status, not provider/raw-storage internals. Define affected loading/empty/error/content, constrained-layout, large-text and appearance fixtures. Use [previews](previews.md) and [focused tests](testing.md); UI changes need actual PR-body renders labeled separately from baselines. Screenshots/extraction are not performance measurements, and docs-only edits need no broad snapshots.
