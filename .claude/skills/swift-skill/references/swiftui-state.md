# SwiftUI State Management

Updated: 2026-11-30

Read [upstream state management](../../swift-canon/references/swiftui-state.md) for data-flow detail. Keep Andromeda UI ownership explicit and product/client effects behind typed boundaries.

## Property wrapper guide

| Wrapper | Use |
|---------|-----|
| `@State` | Private view-owned state, lifetime follows identity |
| `@Binding` | Child needs a writable connection to another owner's value |
| `@State` + `@Observable` class | Owned model at iOS 17+/macOS 14+/watchOS 10+ |
| `@Bindable` | Observable reference needing writable bindings, not ownership |
| `let` | Parent value/reference for read-only rendering |
| `@Environment(Model.self)` | Shared observable supplied by an ancestor |
| `@StateObject` / `@ObservedObject` | Owned/borrowed legacy ObservableObject where appropriate |

## Rules

- Keep `@State` private. A one-time initializer seed is allowed for genuinely owned state; it does not resynchronize changing parent input. Use values/bindings instead of hidden mirroring.
- Nested ObservableObject changes need direct observation or deliberate forwarding. Observation tracks reads; nested mutable objects must themselves be observable. Neither system supplies arbitrary thread safety.
- Isolate UI-owned mutation, normally to MainActor. Inject required environment models in production, previews and tests.

## Store (TCA)

```swift
// Existing Perception-compatible sketch; match the project's TCA/floor.
struct MyView: View {
    let store: StoreOf<FeatureReducer>
    var body: some View {
        WithPerceptionTracking { /* read/render store state */ }
    }
}
```

Do not add a tracking wrapper to every native Observation view by habit. See [TCA](tca.md).

## Observable UI store

```swift
@MainActor
@Observable
final class AppClient {
    private(set) var items: [Item] = []
}

struct ItemsView: View {
    let client: AppClient
    var body: some View {
        List(client.items) { item in Text(item.title) }
    }
}
```

`Item` is an Identifiable domain fixture in this sketch. An owning parent retains the model in private State. Use Bindable only for writable controls; it cannot make `private(set)` properties externally writable. Keep effect-facing clients as Sendable value contracts.

## Sheets and changes

Prefer `.sheet(item:)` for model-owned presentation; a boolean remains suitable when there is no item. Keep identity stable and use the presentation dismiss environment.

```swift
.onChange(of: value) { oldValue, newValue in /* transition */ }
```

Zero/two-parameter onChange forms require iOS 17/macOS 14. Preserve compatible older forms below the floor; see [API migrations](latest-apis.md). Render honest loading/empty/error/unverified states rather than invented success. See [review law](andromeda-review-canon.md).
