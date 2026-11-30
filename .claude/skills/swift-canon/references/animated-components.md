# Animated Component Patterns [VK]

Updated: 2026-11-30

> Historical inventory extracted from VibeKit — the SwiftUI pattern
> library built Sep 1, 2026 from web-animation references (motion.dev,
> Bklit charts, Kokonut components, Manus staged flows). Original source tabs:
> `ComponentsTab.swift` / `MotionTab.swift` / `ChartsTab.swift` /
> `ManusTab.swift` / `HUDTab.swift`. This refresh does not claim those
> implementations or proof recordings were newly validated or shipped here.

## Component inventory

| Component | Key techniques | Source tab |
|---|---|---|
| TypewriterText | Task.sleep char loop, cancellable, a11y label = full text | Components |
| GlitchText | 120ms timer toggle over async loop; layered offset/blur | Components |
| SwooshText | per-word stagger: blur 8→0, opacity, offset y 14→0 on appear | Components |
| AILoadingDots | repeatForever autoreverse + `.delay(Double(i) * 0.15)` stagger | Components |
| AnimatedCounter | `.contentTransition(.numericText())` + spring roll-up (response 1.2) | Components |
| SpringyCard | hover/press `scaleEffect` + shadow, separate springs per state | Motion |
| DraggableChip | `DragGesture` + spring-back to zero on end | Motion |
| LayoutSwitcher | grid↔list morph via shared identity + one container animation | Motion |
| LiveChart | TimelineView-driven streaming series (Swift Charts) | Charts |
| StagedProgress | enum stage machine → checkmark pop / spinner / completion card | Manus |

## Typewriter (character-by-character)

```swift
struct TypewriterText: View {
    let text: String
    var isSettled = false // Explicit preview/test input; not a shipped adapter.
    @State private var shown = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct PlaybackID: Hashable {
        let text: String
        let still: Bool
    }

    var body: some View {
        Text(reduceMotion || isSettled ? text : shown)
            .task(id: PlaybackID(text: text, still: reduceMotion || isSettled)) {
                guard !reduceMotion, !isSettled else { return }
                shown = ""
                for ch in text {
                    do { try await Task.sleep(for: .milliseconds(28)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    shown.append(ch)
                }
            }
            .accessibilityLabel(text)   // VoiceOver gets full text instantly
    }
}
```

`.task` gives auto-cancellation on disappear — but note the cancellation
guard: `Task.sleep` throws `CancellationError` on cancel, and a bare `try?`
swallows it, after which every subsequent sleep throws instantly and the
loop appends the whole string in one frame. Always `guard !Task.isCancelled`
after the sleep (canon anti-pattern: swallowed cancellation).

The displayed still text derives synchronously from the motion/settled inputs,
so a capture cannot depend on the task starting. The task ID restarts/cancels on
content or motion-policy changes. Keep model progress independent of text timing.

## Per-word swoosh entrance

For a fixed immutable sentence, indices can identify per-word specimens. For
editable/reordered text, use stable token identity rather than persistent index IDs.
Each word applies
`.blur(radius: appeared ? 0 : 8).opacity(appeared ? 1 : 0).offset(y: appeared ? 0 : 14)`,
flip `appeared` once in `onAppear` with `.easeOut(duration: 0.5)`.
Guard Reduce Motion/settled capture in the rendered expression itself, not only
by setting `appeared` during `onAppear` or `.task`.

## Staggered infinite loop (AI dots)

```swift
Circle()
    .offset(y: phase ? -6 : 3)
    .animation(
        .easeInOut(duration: 0.4).repeatForever(autoreverses: true)
            .delay(Double(i) * 0.15),
        value: phase
    )
// .onAppear { phase = true }
```

The per-index `.delay` inside the animation modifier is what creates the wave.
Disable/reset the loop for reduced motion, hidden/inactive scenes, and teardown;
the historical snippet needs that lifecycle policy before product use.

## Staged progress flow (build/pairing/sync UI)

Model stages as an enum + index; each row renders its state with
symbolEffect/contentTransition as it advances; final stage triggers a
completion card transition (`.scale.combined(with: .opacity)`).
This is the "perceived performance" pattern for any multi-step wait
(pairing, sync, deploy). Advance real stages from real operation results, not
delays; explicitly label simulated flows as demos. A test/demo launch argument
can drive deterministic motion proof without claiming production delivery.

## Hover & press springs (cards)

Separate springs for separate state changes — fast for press
(response 0.25), softer for hover (response 0.3):

```swift
.scaleEffect(hover ? 1.04 : 1)
.scaleEffect(pressed ? 0.96 : 1)
.shadow(color: .black.opacity(hover ? 0.18 : 0.08), radius: hover ? 14 : 6, y: 4)
.animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.55), value: hover)
.animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.5), value: pressed)
```

## Live streaming chart (Swift Charts)

Use `TimelineView(.animation(minimumInterval: 1/30))` to derive drawing from
time, not to mutate a ring buffer inside a view's render closure. Own live data
updates in a cancellable client/model task; `Chart` with `AreaMark`/`LineMark`
renders its snapshot. Keep the display buffer bounded and define sample-drop
semantics; don't drop authoritative product events merely to bound a chart.
Pin the clock and sample series for previews/snapshots and pause decorative
updates for reduced motion or inactive scenes.

## Rules that cut across all components

1. Every animation gated on `accessibilityReduceMotion` (nil animation /
   instant set / static fallback) — including reveal loops like TypewriterText
   (instant full text), not just spring/scale animations.
2. Interactive custom views get real accessibility labels/hints — the
   animated value is not the accessible value.
3. Infinite loops live in `.task`/`.onAppear` with cancellation paths;
   never an unmanaged `Timer` on a view that can disappear.
4. Prefer an existing reusable component after checking its actual source and
   deployment floor. Prototype in a component gallery when helpful; no external
   private library location is a mandatory product dependency.
5. Motion changes need scoped video proof and a reduced-motion specimen; still
   screenshots cannot prove timing/cancellation. Docs-only changes do not
   require broad snapshots. Label baselines separately from actual review renders.

See `animations.md`, `motion-haptics.md`, `previews.md`, and `testing.md` for
deployment availability, public environment injection, and proof discipline.
