# Platform Extensions

Updated: 2026-11-30

Check each extension's supported platform, deployment target, entitlements, execution lifetime, and data-sharing contract. The snippets below are API patterns, not evidence that a product adapter or extension is shipped.

## App Intents

```swift
struct MyIntent: AppIntent {
    static let title: LocalizedStringResource = "Do Thing"
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Service.shared.run()
        return .result(dialog: "Done")
    }
}
```

`Service` is an illustrative app-specific dependency. Resolve a typed client at the composition boundary; don't use a singleton merely because the snippet does. Use `@MainActor` for UI-owned access, not to run blocking work. Return success/dialog only after the real operation has completed, and preserve typed failures, cancellation, authorization, and idempotency.

`openAppWhenRun` is shown as a compatibility-era pattern, not a claim that every newer SDK execution-mode API is needed at the current deployment floor. Follow the pinned App Intents contract when adopting newer execution modes.

```swift
struct AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MyIntent(), phrases: ["Do thing in \(.applicationName)"])
    }
}
```

Parameterized example: `@Parameter(title: "Query") var query: String`. The domain owns the intent list and user-visible vocabulary; consult anima-swift `platform-surfaces.md` where applicable, and keep internal providers and credentials behind typed capabilities.

## TipKit

```swift
// Configure once at the app startup boundary; handle/log thrown errors there.
try Tips.configure([.displayFrequency(.immediate)])

struct MyTip: Tip {
    var title: Text { Text("Helpful guidance") }
    var rules: [Rule] { [#Rule(Self.$shown) { !$0 }] }
    @Parameter static var shown: Bool = false
}

// view
.popoverTip(MyTip())
```

Use `Tips.MaxDisplayCount(1)` in a tip's options for one-shots. For UI tests that must hide tips, use `Tips.hideAllTipsForTesting()`; `showTipsForTesting` is not a boolean hide-all switch. Isolate test/previews from the person's live TipKit datastore and restore/reset only test-owned state. Availability and presentation vary by platform.

## WidgetKit

```swift
struct MyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "example.status", provider: Provider()) { entry in
            WidgetView(entry: entry)
        }
        .supportedFamilies([.systemSmall])
    }
}
```

Use `TimelineProvider` plus `TimelineEntry` for compatible timeline-driven widgets; use App Intent configuration where the user needs configuration. Pick families for the actual platform rather than assuming every family can be mixed everywhere. Request reloads deliberately, preferably by kind when applicable; system budgets mean reloads are not a real-time polling contract.

## Live Activities (ActivityKit)

```swift
struct MyAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { /* bounded dynamic values */ }
}
```

Use the supported `Activity.request` / `update` / `end` overloads with the current content model and relevant availability guard. Define a lifecycle, stale/end handling, and privacy-safe content. Dynamic Island is a supported-device surface, not a universal extension UI. The domain owns the content model; see anima-swift `fabric-live-activity.md` where applicable, not as a claim that an extension is shipped.

## watchOS

Use WidgetKit complication families such as `.accessoryCircular` and `.accessoryRectangular` as supported. `WatchConnectivity` has reachability, transfer, and eventual-delivery distinctions; do not treat every phone-to-watch payload as immediate. Prefer glanceable, native interactions; a read-only list is a product choice, not a watchOS limitation.

## App Groups

`UserDefaults(suiteName:)` or a shared container can support app-to-extension data. Configure matching entitlements, handle container unavailability, and use a defined schema/concurrency policy. An App Group does not authorize storing raw credentials in widget-visible defaults.

## Control widgets (iOS 18+)

Controls use `ControlWidget`, with `StaticControlConfiguration` or `AppIntentControlConfiguration`, and `ControlWidgetButton` / `ControlWidgetToggle`. They are not a `.control` family of ordinary timeline widgets.

```swift
@available(iOS 18, *)
struct ActionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "example.action") {
            ControlWidgetButton(action: MyIntent()) {
                Label("Do Thing", systemImage: "checkmark.circle")
            }
        }
        .displayName("Do Thing")
    }
}
```

Guard registration in the widget bundle as well as declarations. Persist the action's state before `perform()` returns; provide deterministic preview values and honest current values. Sensitive controls need explicit authentication/locked-device privacy behavior and appropriate target membership.

## Official guidance

- [Creating controls to perform actions across the system](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)
- [Hide all tips for testing](https://developer.apple.com/documentation/tipkit/tips/hidealltipsfortesting%28%29)
