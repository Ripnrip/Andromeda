# SwiftUI Views — Composition & Performance

Updated: 2026-11-30

## Composition

- Extract complex subtrees into `struct` subviews.
- Prefer modifiers over `if/else` branches when only styling changes and identity should remain stable. Real content/behavior changes may require distinct branches; don't hide them behind styling.
- Keep `body` pure — no side effects, expensive I/O, or heavy computation.
- Keep button actions small; send an action or call a method rather than embedding business logic.
- Remain context-agnostic — no hard-coded screen sizes.

## Performance

- Pass only needed values, not giant config objects.
- Don't construct expensive services or owned observable models in `body`; trivial value construction is normal SwiftUI composition.
- Use `List` or lazy stacks for large collections when their behavior fits the product.
- Give `ForEach` stable domain identity — never indices for mutable/reorderable data. Indices are fine for a fixed immutable demonstration, not persistent row identity.
- Prefilter data so each element produces a predictable view count in lazy containers.
- Prefer concrete view types over unnecessary `AnyView` in list rows.
- Gate geometry-driven state updates by meaningful changes, and avoid layout feedback loops.
- Use `Self._logChanges()` only as a debug diagnostic when supported by the pinned toolchain; underscored diagnostics are not production dependencies.

## Lists

```swift
ForEach(items) { item in Row(item: item) }  // Identifiable
```

Keep the number of views produced per element predictable. Stable IDs alone do not preserve identity across unrelated conditional container branches; see `animations.md` for layout transitions.

## Layout

Prefer relative/adaptive layout over magic screen dimensions. Keep business logic in services/models. For generic containers, use a result-builder initializer that evaluates content once and stores a concrete `Content` value; `@ViewBuilder let content: Content` is not a substitute for an explicit ownership contract.

## Scroll

`ScrollViewReader` plus stable IDs provides a compatible programmatic-scroll baseline. Adopt newer scroll-position APIs only with their own availability guards; don't raise the deployment floor merely to modernize a helper.

## Images

Downsample large encoded images to the required pixel dimensions during decoding, off the UI rendering path; constructing `UIImage(data:)` alone does not guarantee downsampling. Cancel stale image work and cache deliberately.

## macOS

`MenuBarExtra` and `.windowStyle` provide native surfaces. The scene modifier `.windowLevel(.floating)` requires macOS 15; macOS 14 uses an appropriate AppKit bridge. See `macos-patterns.md`.

## Targeted proof

Use deterministic fixtures and previews for affected empty/loading/content/error states, appearance, large text, and constrained layout as relevant to the change. UI changes need actual review renders, with scoped baselines where regression coverage matters. Documentation-only edits do not trigger broad snapshot suites. Performance claims require a measurement, not merely extracted subviews or screenshots.

## Official guidance

- [Managing model data](https://developer.apple.com/documentation/swiftui/managing-model-data-in-your-app)
- [Scene window level](https://developer.apple.com/documentation/swiftui/scene/windowlevel%28_:%29)
