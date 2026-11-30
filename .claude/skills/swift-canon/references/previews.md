# Xcode Previews

Updated: 2026-11-30

## Goals

Iterate UI without a full app launch when previews fit the target. Maintain a state matrix with a named preview per major visual state; previews complement builds and tests, not replace them.

## Basic

```swift
#Preview("Healthy") {
    StatusView(state: .healthy)
}

#Preview("Degraded") {
    StatusView(state: .degraded(reason: "offline"))
}
```

## TCA

```swift
#Preview {
    FeatureView(store: Store(initialState: State()) {
        FeatureReducer()
    } withDependencies: {
        $0.apiClient = .preview
    })
}
```

Keep fixtures and dependency overrides aligned with the pinned TCA version. Preview effects must use in-memory deterministic clients, not production services.

## Interactive

```swift
#Preview("Toggle") {
    @Previewable @State var enabled = true
    Toggle("Enabled", isOn: $enabled)
}
```

`@Previewable` requires a toolchain that provides the macro; Apple introduced the inline-property workflow with Xcode 16, while the current API declaration lists iOS 17/macOS 14 runtime availability. Don't confuse compiler support with an OS deployment bump. Use an explicit preview harness view when the pinned toolchain cannot expand the macro.

## Fixtures module

Use a `PreviewSupport` target or feature-local fixtures with an explicit product-linking policy. Merely naming a target `PreviewSupport` does not prevent Release linkage. Share deterministic sample values with affected tests without linking unnecessary dependencies into the shipping product.

## Determinism

Pin dates/clocks, locale, time zone, sample IDs, seeded data, appearance, size, and dependencies for still specimens. Derive full text and revealed/settled state directly from an injected presentation policy or immutable fixture, not from waiting for `.task` or an entrance animation to fire. The example policy is a design seam, not a claim that a repository-specific key already exists.

Read the public `accessibilityReduceMotion` environment value for system preferences. Its current declaration is get-only: do not write it through `.environment` or depend on underscored SPI. To force a still specimen, use an app-owned writable preference/settled-state input, and combine the app preference with the system preference using logical OR. See `motion-haptics.md` and `testing.md`.

Interactive previews should separately exercise motion and live state changes with deterministic fake services. A still preview cannot prove cancellation, accessibility announcements, or actual animation timing.

## Rules

- No live network, real credentials, permission prompts, timers with uncontrolled data, or production-store writes in previews.
- Pin multiple named previews in the canvas grid; inspect light/dark and accessibility-size variants when relevant.
- Use Slow Animations for motion QA, plus an explicit reduced-motion specimen.
- Keep preview and snapshot fixtures aligned, but label captured images honestly: a recorded baseline is not automatically an actual review render.
- A `#Preview` declaration is not proof that it built, opened, or rendered. State which of those steps actually occurred.

## Build time

Separate UI SPM targets, avoid heavy server/telemetry imports in view files, and colocate preview support by feature. Do not run broad snapshot suites for documentation-only changes; use scoped compile/render evidence when a preview or UI implementation changes.

## Domain requirement example

A domain may require one preview per status enum case, such as anima-swift's `FabricStatus` matrix. Consult that domain's current contract for the state list; this reference owns the technique.

## Official guidance

- [Previewable macro](https://developer.apple.com/documentation/swiftui/previewable%28%29)
- [Reduce Motion environment value](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)
