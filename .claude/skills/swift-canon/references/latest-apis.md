# Latest APIs — Migration Quick Reference

Updated: 2026-11-30

Check the package's deployment target, pinned compiler, and SDK before adopting an API. This is a migration guide, not a claim that every recommendation is a deprecation or that the examples establish the latest released platform version. Preserve lower-floor implementations behind availability boundaries.

## High-impact migrations

| Existing pattern | Preferred direction | Qualification |
|------------------|---------------------|---------------|
| `onChange(of:) { value in }` | Zero- or two-parameter `onChange(of:initial:_:)` | New overloads: iOS 17+/macOS 14+; keep compatible older code below that floor |
| `.animation(.default)` with no value | `.animation(_:value:)` or event-scoped `withAnimation` | Avoid broad implicit-animation scope |
| `NavigationView` | `NavigationStack` or `NavigationSplitView` | Match stack vs multicolumn behavior; iOS 16+/macOS 13+ |
| `foregroundColor` | `foregroundStyle` | Verify shape-style behavior rather than a blind replacement |
| `cornerRadius(_:)` | `clipShape(RoundedRectangle(cornerRadius:))` | Explicit shape; modern shorthand requires a compatible SDK |
| `ObservableObject` + `@Published` | `@Observable` for suitable new models | **Not blanket-deprecated**; retain legacy bridges and lower-floor support |
| `Task.sleep(nanoseconds:)` | `Task.sleep(for:)` with a duration | Readability preference, not blanket deprecation; propagate cancellation |
| `fontWeight(.bold)` | `.bold()` when simple emphasis is intended | Styling preference, not blanket deprecation; explicit weights remain useful |

## SwiftUI state (iOS 17+/macOS 14+)

- `@Observable` + private `@State` for owned reference models.
- Plain references for observable reads; `@Bindable` when bindings are needed.
- Observation tracks reads; it does not provide actor isolation. See `swiftui-state.md`.

## Concurrency

Use Swift 6 strict-concurrency checks according to the pinned project configuration. Make crossing values `Sendable` and preserve actor ownership at callback boundaries; don't label every async closure `@Sendable` without checking its actual contract.

## Platform

- ActivityKit for supported Live Activity surfaces, with separate availability and entitlement checks.
- App Intents for appropriate new shortcut/control integrations; keep supported existing SiriKit integrations where needed.
- Base `symbolEffect` APIs start at iOS 17/macOS 14; `.rotate` starts at iOS 18/macOS 15. Provide a static or supported fallback.
- Control widgets use `ControlWidget` plus `StaticControlConfiguration` or `AppIntentControlConfiguration`, not a `.control` widget family. See `platform-extensions.md`.
- `WindowDragGesture` and the SwiftUI scene `windowLevel` modifier require macOS 15; macOS 14 needs an appropriate AppKit boundary. See `macos-patterns.md`.
- Liquid Glass examples require the specific supported platform's availability guard. Don't raise the canon's iOS 17/macOS 14 deployment floor to obtain styling. See `liquid-glass.md`.

## Official guidance

- [Managing model data](https://developer.apple.com/documentation/swiftui/managing-model-data-in-your-app)
- [RotateSymbolEffect](https://developer.apple.com/documentation/symbols/rotatesymboleffect)
- [Creating controls](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)
- [WindowDragGesture](https://developer.apple.com/documentation/swiftui/windowdraggesture)

When a deprecation or introduction version matters, inspect the exact symbol declaration in Apple's documentation and compile the affected target with the pinned toolchain. A documentation refresh date is not a compiler-validation claim.
