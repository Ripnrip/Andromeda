# macOS Patterns

Updated: 2026-11-30

## MenuBarExtra

```swift
@main
struct App: App {
    var body: some Scene {
        MenuBarExtra("App", systemImage: "star") {
            MenuContent()
        }
        .menuBarExtraStyle(.window)  // window-style menu-bar presentation
    }
}
```

Prefer native menu-bar scenes when they fit the feature. Keep permission, service, and background-work ownership outside the transient menu content; opening a menu must not create duplicate observers or jobs.

## Floating window

```swift
Window("Panel", id: "panel") {
    ContentView()
        .background(.clear)
}
.windowStyle(.plain)
```

On macOS 15+, the scene modifier `.windowLevel(.floating)` provides a native window-level setting. For a macOS 14 deployment floor, use an appropriate AppKit host configuration rather than an unguarded newer modifier. Plain styling alone does not establish floating level, draggable chrome, or cross-Space behavior.

### Companion HUD (NSPanel) [ML — historical Morphling pattern]

For a deliberately chosen utility overlay, a retained `NSPanel` can host SwiftUI:

```swift
// Configure and retain from a MainActor-owned window coordinator.
let panel = NSPanel(
    contentRect: .init(x: 0, y: 0, width: 340, height: 420),
    styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: false
)
panel.isFloatingPanel = true
panel.level = .floating
panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
panel.isOpaque = false
panel.backgroundColor = .clear
panel.contentView = NSHostingView(rootView: CompanionView())
panel.orderFrontRegardless()
```

These flags configure utility behavior, not a guarantee of appearing above every system/full-screen window. Validate Spaces, Mission Control, full-screen behavior, activation, dismissal, and keyboard accessibility on the supported OS. A nonactivating panel changes activation policy; interactive content still needs intentional focus/key-window behavior and an accessible way to dismiss it.

Retain the panel and hosted root for their intended lifetime, observe visibility/scene state, and stop loops/work when hidden or closed. Size the panel for its largest intended form, adapting to display bounds rather than assuming one screen. See `animations.md` for the illustrative shape-morphing pattern.

## NSStatusItem (custom)

When `MenuBarExtra` is insufficient for a custom-drawn icon or badge:

```swift
// Retain item and hosting view in a MainActor-owned coordinator.
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
let hosting = NSHostingView(rootView: StatusLabel())
item.button?.addSubview(hosting)
```

This is only a hosting sketch: constrain the hosted view to the button, provide an accessible label/action, and remove the status item on explicit teardown. Prefer `MenuBarExtra` first; the domain owns the product-surface choice (for example anima `ui-surfaces.md`).

## Keyboard

```swift
.focusable()
.onKeyPress(.space) { handle(); return .handled }
```

Focusability alone is not complete keyboard support. Use standard controls, commands, and shortcuts where possible; test focus order and Escape/dismissal for custom panels.

## File watching

`DispatchSourceFileSystemObject` is an event boundary, not a UI actor. Own the descriptor/source, map callbacks to typed events, hop explicitly to the consumer's actor, coalesce bursts, and close/cancel on teardown. Do not introduce an invisible watcher merely to keep a view current.

## Drag

`WindowDragGesture` requires macOS 15+. Below that floor, use an AppKit drag boundary such as `mouseDownCanMoveWindow` where appropriate, and ensure custom chrome does not interfere with controls or accessibility.

## Reduce Motion

Prefer SwiftUI's `accessibilityReduceMotion` environment value for SwiftUI content. AppKit boundaries may read `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`; reflect preference changes rather than caching the value forever. See `motion-haptics.md` for deterministic app-owned overrides.

## Official guidance

- [WindowDragGesture](https://developer.apple.com/documentation/swiftui/windowdraggesture)
- [Scene window level](https://developer.apple.com/documentation/swiftui/scene/windowlevel%28_:%29)
