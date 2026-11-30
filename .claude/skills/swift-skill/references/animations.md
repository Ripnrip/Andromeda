# Animations

Updated: 2026-11-30

Read [upstream animations](../../swift-canon/references/animations.md) and [component patterns](../../swift-canon/references/animated-components.md) for the complete reusable inventory. Historical provenance stays upstream; this overlay does not claim components are installed or freshly validated.

## Core rules

- Scope `.animation(_:value:)` to the intended value/subtree.
- Use `withAnimation` for event-driven changes; prefer transforms over layout animation when suitable.
- Pair transitions with animation outside conditional content. Transactions are scoped through the hierarchy, not a universal “last animation wins” rule.
- Respect system/app Reduce Motion and scene lifetime; cancel delayed/repeating tasks on teardown or replacement. Never swallow cancellation and then mutate stale state.

## Implicit vs explicit

```swift
// Sketch: reduceMotion combines system and app policy.
withAnimation(reduceMotion ? nil : .spring(duration: 0.35)) {
    isExpanded.toggle()
}

.scaleEffect(scale)
.animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: scale)
```

## Transitions

```swift
.transition(.asymmetric(
    insertion: .scale(scale: 0.92).combined(with: .opacity),
    removal: .opacity
))
```

Provide a reduced-motion fallback; persistent IDs do not guarantee continuity across a changed container branch.

## Phase & keyframe (iOS 17+/macOS 14+ examples)

```swift
.phaseAnimator([false, true], trigger: isActive) { content, phase in
    content.scaleEffect(phase ? 1.1 : 1.0)
} animation: { _ in reduceMotion ? nil : .easeInOut(duration: 0.5) }

.keyframeAnimator(initialValue: Values(), trigger: mood) { content, values in
    content.scaleEffect(values.scale)
} keyframes: { _ in
    KeyframeTrack(\.scale) {
        LinearKeyframe(1.08, duration: 0.55)
        LinearKeyframe(1.0, duration: 0.55)
    }
}
```

`Values` and triggers are illustrative. Gate the keyframe branch with a static fallback and check each platform's availability. Custom Animatable/Shape needs explicit continuous `animatableData`; integer topology changes can still jump.

## Completion

Use `withAnimation(_:completionCriteria:_:completion:)` or `Transaction.addAnimationCompletion` on supported platforms, not `.transaction(value:)` as a completion callback. Completion may occur immediately if no animation is created; it proves no backend operation completed.

## Performance and feedback

`.rotate` symbol effects require iOS 18/macOS 15, not the older base modifier floor. Use [motion/haptics](motion-haptics.md) for guarded fallback. Keep drawing pure; pause timing sources while hidden/inactive/reduced-motion, and measure claims about cost.

## Andromeda truth and proof

Stages advance from actual operation results, never animation delays. Label simulated progress as demo. Render fully settled content synchronously from an app-owned presentation input; do not depend on `.task` starting or write system environment SPI. Changed motion needs scoped temporal proof plus a reduced-motion specimen; stills do not prove timing/cancellation. Label actual review renders separately from recorded baselines. See [previews](previews.md), [testing](testing.md) and [review law](andromeda-review-canon.md). Docs-only edits do not need broad snapshots.
