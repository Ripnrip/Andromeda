# TCA — The Composable Architecture

Updated: 2026-11-30

Use the project's pinned, supported TCA 1.x version. The established TCA 1.15+ shapes below use `@Reducer`, `@ObservableState` and `@Dependency`; they are not a latest-version assertion or upgrade instruction. Match API spelling and isolation to the resolved package.

## Reducer shape

```swift
// Sketch: implement the Reduce switch and dependency key in the project.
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

Use a closed, equatable domain failure when equatable actions are needed; `Result<Data, any Error>` does not synthesize `Equatable`. Do not blanket-mark every reducer/store as `Sendable`: inspect the concrete package API and captured dependency/state payloads.

## Actions

| Kind | Naming |
|------|--------|
| User | verb: `.submit`, `.refresh` |
| Effect callback | `.response`, `.progress` |

## Clients

```swift
struct APIClient: Sendable {
    var fetch: @Sendable () async throws -> Data
}
extension APIClient: DependencyKey {
    static let liveValue = /* production closure */
    static let testValue = /* explicit test behavior */
}
```

Keep clients as value/closure contracts, not `@Observable` reference stores. Inject clocks, IDs and network behavior at the dependency boundary. Test values must fail loudly for unconfigured effects or provide deliberate fixtures; never fall through to live I/O.

## Effects

```swift
// Sketch: classify failures without leaking raw diagnostics into state.
return .run { [apiClient] send in
    let data = try await apiClient.fetch()
    await send(.response(.success(data)))
} catch: { error, send in
    guard !(error is CancellationError) else { return }
    await send(.response(.failure(.unavailable)))
}
```

Retain meaningful domain failure distinctions rather than using one generic case in real contracts. Guard duplicate in-flight work. Add typed cancellation IDs and `.cancellable(id:cancelInFlight:)` where replacement is intended; cancel long-lived streams when feature ownership ends. Keep sends inside the effect's lifetime, not escaped callback closures. Bridge publishers/delegates at the client boundary, never inside reducers.

## Composition

```swift
Scope(state: \.child, action: \.child) { ChildReducer() }
```

## TestStore

```swift
let store = TestStore(initialState: State()) { FeatureReducer() } withDependencies: {
    $0.apiClient.fetch = { Data() }
}
await store.send(.userTapped) { /* state expectation */ }
await store.receive(\.response.success)
```

Await expected effects and prove cancellation, duplicate requests and stale-response handling. Keep state transitions deterministic; snapshots belong to changed UI, not every reducer edit.

## Rules

- Prefer value-shaped reducer state and actions; keep persistence objects out of concurrent effects.
- Put business rules in pure functions, not views. Views send actions and render state.
- Choose protocol/initializer injection below reducer boundaries when simpler; see [dependency-injection.md](dependency-injection.md).
- Scope Swift 6.2+ isolation opt-ins to targets and the supported TCA package; see [modern-swift.md](modern-swift.md).
- Domain-specific MemoryReducer shape belongs to **anima-swift**.
