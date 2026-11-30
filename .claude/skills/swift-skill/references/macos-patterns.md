# macOS Patterns

Updated: 2026-11-30

Read [upstream macOS patterns](../../swift-canon/references/macos-patterns.md) for full window/panel recipes. Product surface choices belong to [domain context](anima-delegation.md); no example proves a shipped panel or observer.

## MenuBarExtra

```swift
@main
struct App: App {
    var body: some Scene {
        MenuBarExtra("App", systemImage: "star") { MenuContent() }
            .menuBarExtraStyle(.window)
    }
}
```

Prefer native scenes when suitable. Keep services/permission/background ownership outside transient menu content; opening a menu must not duplicate subscriptions/jobs.

## Floating window

```swift
Window("Panel", id: "panel") { ContentView().background(.clear) }
    .windowStyle(.plain)
```

Plain styling alone does not imply floating level, draggable chrome or cross-Space behavior. `.windowLevel(.floating)` requires macOS 15; macOS 14 uses an appropriate AppKit host configuration. A retained MainActor window coordinator owns panel/root lifetime, focus, dismissal and hidden-state cleanup. Floating/nonactivating flags do not guarantee precedence above all system/full-screen windows.

## NSStatusItem

```swift
// Hosting sketch: retain these in a MainActor-owned coordinator.
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let hosting = NSHostingView(rootView: StatusLabel())
item.button?.addSubview(hosting)
```

Constrain the hosted content, provide accessible label/action, and remove the status item at teardown. Prefer MenuBarExtra unless custom rendering requires the bridge.

## Keyboard and drag

```swift
.focusable()
.onKeyPress(.space) { handle(); return .handled }
```

Use native controls/commands where possible; focusability alone is not complete keyboard support. Test Escape/dismissal and focus order. WindowDragGesture requires macOS 15; lower-floor AppKit drag behavior must not interfere with controls/accessibility.

## File watching

Own descriptor/source, map callbacks to typed events, coalesce bursts and hop explicitly to the consumer actor. Cancel/close on teardown. Do not add an invisible watcher or launch job merely to keep UI fresh; surface owner, state and controls.

## Reduce Motion and proof

SwiftUI reads the environment preference; AppKit boundaries may read NSWorkspace's display preference and react to changes. Use app-owned deterministic still inputs as described in [motion/haptics](motion-haptics.md), not system-key writes. Render truthful capability status and sanitized public evidence. Prove the affected window/focus/lifecycle contract, not every UI suite; see [testing](testing.md).
