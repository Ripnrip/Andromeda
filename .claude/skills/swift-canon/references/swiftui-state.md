# SwiftUI State Management

Updated: 2026-11-30

## Property wrapper guide

| Wrapper | Use |
|---------|-----|
| `@State` | Private, view-owned state; storage follows view identity |
| `@Binding` | Child needs a writable connection to another owner's value |
| `@State` + `@Observable` class | Owned model on iOS 17+/macOS 14+/watchOS 10+ |
| `@Bindable` | Observable reference needing `$model.property` bindings; not ownership |
| `let` | Value or observable reference passed from parent without a binding requirement |
| `@Environment(Model.self)` | Shared observable supplied by an ancestor |
| `@StateObject` / `@ObservedObject` | Owned / borrowed `ObservableObject` in existing code or below the Observation floor |

## Rules

- Keep `@State` private. Don't mirror changing parent inputs into state; receive them as values or bindings instead.
- An initializer may seed genuinely owned state once, but that seed does not resynchronize on later parent updates. Make the identity/reset contract explicit; don't use initialization as a hidden data-flow mechanism.
- A nested `ObservableObject` does not automatically forward its child's `objectWillChange`; observe the child directly or deliberately forward changes at the legacy boundary.
- Observation tracks properties actually read while evaluating a view. Nested objects must themselves be observable for their mutations to be tracked; `@Observable` does not make arbitrary nested references observable or thread-safe.
- Isolate UI-facing mutable models appropriately, normally `@MainActor`. Observation is not a concurrency isolation mechanism.
- Supply required environment models in previews/tests as well as production. A missing nonoptional type-based environment object is a runtime failure.

## Store (TCA)

```swift
struct MyView: View {
    let store: StoreOf<FeatureReducer>
    var body: some View {
        WithPerceptionTracking {
            // read store.state
        }
    }
}
```

This illustrates an existing Perception-compatible integration. Choose tracking wrappers according to the pinned TCA version and deployment target, not as an unconditional requirement for every native Observation view. See `tca.md`.

## Observable client

```swift
@MainActor
@Observable
final class AppClient {
    private(set) var items: [Item] = []
}
```

For read-only access, a plain reference is enough; SwiftUI tracks observable properties read in `body`:

```swift
struct ItemsView: View {
    let client: AppClient

    var body: some View {
        List(client.items) { item in
            Text(item.title)
        }
    }
}
```

Use `@Bindable` only when controls need bindings to writable model properties. It cannot make `private(set)` properties publicly writable. An owning parent uses `@State private var client = AppClient()` and passes the reference down.

## Sheets

Prefer `.sheet(item:)` for model-driven presentation: the optional item owns both presentation and content. `.sheet(isPresented:)` remains appropriate when no item is involved. Keep sheet identity stable and use the presentation environment's dismiss action.

## onChange

```swift
.onChange(of: value) { oldValue, newValue in
    // Respond to the transition; don't mirror derived state unnecessarily.
}
```

The zero- and two-parameter forms are available from iOS 17/macOS 14. Use the older compatible form only when maintaining a lower deployment floor. See `latest-apis.md` for migration distinctions.

## Official guidance

- [Managing model data in your app](https://developer.apple.com/documentation/swiftui/managing-model-data-in-your-app)
- [Bindable](https://developer.apple.com/documentation/swiftui/bindable)
