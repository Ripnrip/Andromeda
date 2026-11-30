# TCA — The Composable Architecture

Updated: 2026-11-30

Read [upstream TCA](../../swift-canon/references/tca.md). Use the project's resolved supported TCA 1.x APIs; the established 1.15+ shapes are sketches, not an upgrade instruction or fresh compilation claim.

## Reducer shape

```swift
// Sketch: implement the dependency key and exhaustive Reduce switch.
enum APIError: Error, Equatable, Sendable { case unavailable }

@Reducer
struct FeatureReducer {
    @ObservableState
    struct State: Equatable, Sendable { }

    enum Action: Equatable, Sendable {
        case userTapped
        case response(Result<Data, APIError>)
    }

    @Dependency(\.apiClient) var apiClient

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action { /* exhaustive cases */ }
        }
    }
}
```

`Result<Data, any Error>` cannot synthesize Equatable. Use meaningful equatable domain failures where actions require equality, preserve cancellation, and inspect concrete state/dependencies before applying Sendable to reducers or stores.

## Actions and clients

User actions use verbs (`submit`, `refresh`); effect callbacks describe outcomes (`response`, `progress`).

```swift
struct APIClient: Sendable {
    var fetch: @Sendable () async throws -> Data
}
extension APIClient: DependencyKey {
    static let liveValue = /* typed production capability */
    static let testValue = /* explicit fixture or loud unimplemented effect */
}
```

Clients are value contracts, not observable UI stores. Inject clocks, IDs and effects; tests/previews must never fall through to live services. Simpler lower-level seams use [upstream initializer injection](../../swift-canon/references/dependency-injection.md).

## Effects

```swift
// Sketch: classify real failure distinctions at the client/domain boundary.
return .run { [apiClient] send in
    let data = try await apiClient.fetch()
    await send(.response(.success(data)))
} catch: { error, send in
    guard !(error is CancellationError) else { return }
    await send(.response(.failure(.unavailable)))
}
```

Guard duplicate work and stale responses. Use typed cancellation IDs and `.cancellable(id:cancelInFlight:)` where replacement is intended; cancel streams when feature ownership ends. Sends stay within effect lifetime. Bridge publishers at the client boundary, not in reducers; no live persistence captures.

## Composition and TestStore

```swift
Scope(state: \.child, action: \.child) { ChildReducer() }

let store = TestStore(initialState: State()) { FeatureReducer() } withDependencies: {
    $0.apiClient.fetch = { Data() }
}
await store.send(.userTapped) { /* state expectation */ }
await store.receive(\.response.success)
```

Match syntax to the pinned package and prove relevant cancellation/failure/state transitions once. Snapshots are for changed rendering, not every reducer edit. Domain-specific MemoryReducer/capability semantics belong in [domain context](anima-delegation.md), not a second general canon.
