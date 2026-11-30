# Latest APIs — Migration Quick Reference

Updated: 2026-11-30

Read [upstream API migrations](../../swift-canon/references/latest-apis.md) and [modern Swift](../../swift-canon/references/modern-swift.md) for current qualifications and release context. Preserve the project's selected compiler, SDK and deployment floor; a documentation date is not validation or upgrade authority.

## High-impact migrations

| Existing pattern | Direction | Qualification |
|------------------|-----------|---------------|
| Single-parameter onChange | Zero/two-parameter form | iOS 17/macOS 14; retain compatible older code below floor |
| Implicit animation without value | animation(_:value:) or event-scoped withAnimation | Scope intended transaction |
| NavigationView | NavigationStack/SplitView | Match stack/multicolumn behavior, availability |
| foregroundColor | foregroundStyle | Verify semantic rendering, not blind replacement |
| cornerRadius | Explicit clipShape | Shorthand also depends on SDK |
| ObservableObject/Published | Observation for suitable new UI stores | Not blanket-deprecated; retain supported legacy bridges |
| Task.sleep(nanoseconds:) | Duration-based sleep | Readability, not blanket deprecation; preserve cancellation |
| Explicit font weight | bold() for simple emphasis | Preference, not blanket deprecation |

## State and concurrency

Private State owns observable UI models; plain references suffice for reads and Bindable for writable controls. Observation does not provide isolation. Swift 6 language mode already enables complete checking; default MainActor/caller-context options are separate. Read [state](swiftui-state.md) and [concurrency](concurrency.md).

## Platform boundaries

- Base symbol effects begin at iOS 17/macOS 14; rotate requires iOS 18/macOS 15 and a supported/static fallback.
- Control widgets use ControlWidget/configurations, not an ordinary `.control` family.
- WindowDragGesture/windowLevel require macOS 15; macOS 14 uses an AppKit boundary.
- Custom Liquid Glass needs every relevant symbol/platform guard; it is not a reason to raise minimums.
- App Intents/ActivityKit need actual entitlement, lifecycle and privacy contracts; supported older integrations remain legitimate.

Read [extensions](platform-extensions.md), [macOS](macos-patterns.md) and [glass](liquid-glass.md) before adoption. For any remaining concrete contradiction, inspect the exact official symbol/source and compile the affected target with the pinned toolchain; do not infer availability from “current SDK year” or claim all CI passed.
