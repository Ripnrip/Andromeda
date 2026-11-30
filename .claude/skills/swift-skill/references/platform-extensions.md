# Platform Extensions

Updated: 2026-11-30

Read [upstream extensions](../../swift-canon/references/platform-extensions.md) for complete framework patterns. The domain owns which intents/widgets/tips/activities exist; snippets are not shipped capability proof. Check platform availability, entitlements, data schema and execution lifetime independently.

## App Intents

```swift
// Sketch: Service is an app-specific typed dependency, not a mandated singleton.
struct MyIntent: AppIntent {
    static let title: LocalizedStringResource = "Do Thing"
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Service.shared.run()
        return .result(dialog: "Done")
    }
}

struct AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MyIntent(), phrases: ["Do thing in \(.applicationName)"])
    }
}
```

Resolve dependencies at a visible composition boundary; do not adopt a singleton because a sketch uses it. MainActor is for UI-owned access, not blocking work. Return success only after the real result, preserving authorization, cancellation and idempotency. `openAppWhenRun` is a compatibility-era pattern; inspect the pinned SDK before newer execution-mode APIs.

Parameterized example: `@Parameter(title: "Query") var query: String`. Public phrases expose capability-level vocabulary, not provider/configuration internals.

## TipKit

```swift
// Configure once at startup and observe errors, not try? suppression.
try Tips.configure([.displayFrequency(.immediate)])

struct MyTip: Tip {
    var title: Text { Text("Helpful guidance") }
    var rules: [Rule] { [#Rule(Self.$shown) { !$0 }] }
    @Parameter static var shown: Bool = false
}

.popoverTip(MyTip())
```

Use MaxDisplayCount in tip options for one-shots. `Tips.hideAllTipsForTesting()` hides tips; `showTipsForTesting` is not a boolean off switch. Keep test-owned state separate from the person's datastore.

## WidgetKit

```swift
// Provider and WidgetView are illustrative domain implementations.
struct MyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "example.status", provider: Provider()) { entry in
            WidgetView(entry: entry)
        }
        .supportedFamilies([.systemSmall])
    }
}
```

Choose supported families per platform; timelines/reloads are budgeted, not real-time polling. Prefer reloads by kind where appropriate. Bound and privacy-classify displayed content.

## Live Activities and watchOS

```swift
struct MyAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { /* bounded dynamic values */ }
}
```

Use supported request/update/end APIs with stale/end lifecycle and availability. Dynamic Island is not universal. WatchConnectivity has reachability/eventual-transfer distinctions; glanceable read-only lists are product choices, not platform restrictions.

## App Groups

Define shared schema/concurrency and matching entitlements; handle unavailable containers. Shared defaults are not a place for raw credentials. Do not infer backend/broker delivery from a working extension build.

## Control widgets (iOS 18+)

Use ControlWidget with StaticControlConfiguration/AppIntentControlConfiguration and ControlWidgetButton/ControlWidgetToggle, **not** an ordinary `.control` widget family. See the [upstream control example](../../swift-canon/references/platform-extensions.md). Guard declarations and bundle registration, persist real state before intent completion, and design locked-device authentication/privacy explicitly.

Consult [domain context](anima-delegation.md) for actual shipped surfaces and [review law](andromeda-review-canon.md) for focused proof. Do not install tools or trigger broad suites for a docs-only extension reference update.
