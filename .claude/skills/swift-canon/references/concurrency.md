# Concurrency — Swift 6

Updated: 2026-11-30

## Defaults

- Prefer Swift 6 language mode for migrated modules; it already enables complete concurrency checking. Use complete checking in Swift 5 mode to stage a migration, not an upcoming-feature toggle that redundantly re-enables Swift 6 checking. [1]
- Isolate UI mutation and UI-owned observable stores to `@MainActor`; `@Observable` itself is not a synchronization guarantee.
- Prefer `Sendable` DTOs and `@Sendable` client closures across isolation boundaries. Inspect captured reference payloads, not just the outer struct's conformance.
- Record compiler version, language mode, default isolation and upcoming features separately. See [modern-swift.md](modern-swift.md) for the Swift 6.2+ opt-ins. [2] [3]

## Patterns

### AsyncStream for callback/delegate bridges

```swift
public var events: @Sendable () async -> AsyncStream<Event>

// Consume in a task whose lifetime is owned by the feature/client.
for await event in await client.events() {
    try Task.checkCancellation()
    await handle(event)
}
```

Use `AsyncThrowingStream` when the producer can fail. Choose a bounded buffer when loss is acceptable, and handle `yield`'s dropped/terminated result. Unbounded buffers need an explicit growth budget. Streams do not provide producer backpressure or durable delivery. Finish finite streams; use termination cleanup to cancel/remove the upstream subscription. Capture cleanup dependencies safely for the termination callback.

### Task groups for parallel independent I/O

```swift
// Sketch: fetch returns a Sendable FetchResult.
await withTaskGroup(of: FetchResult.self) { group in
    for url in urls { group.addTask { await fetch(url) } }
    for await result in group { /* aggregate result */ }
}
```

Bound fan-out for large inputs. Results arrive in completion order, not input order; retain stable IDs/indices when order matters. Task-group scope waits for its children, including cancelled children, so a timeout race is not a hard deadline when the losing operation ignores cancellation.

### Actor for shared mutable state

```swift
actor Cache {
    private var store: [String: Data] = [:]
    func get(_ key: String) -> Data? { store[key] }
    func set(_ value: Data, for key: String) { store[key] = value }
}
```

Actors serialize isolated access, not whole async transactions. Recheck invariants after each suspension; prevent duplicate in-flight work and use revision/token checks before applying stale results.

## Rules

| Do | Don't |
|----|-------|
| Snapshot DTOs across persistence/effect boundaries | Capture live persistence objects in concurrent effects |
| `[client]` capture in effects | Hide mutable shared state behind implicit captures |
| Hop to `@MainActor` from nonisolated callbacks | Assume callbacks or `@Observable` imply main-actor safety |
| Check cancellation and clean up subscriptions | Treat a cancellation flag as automatic termination |
| Own handles for unstructured tasks | Assume `Task {}` is a structured child |
| Use an awaited Swift 6.2+ `@concurrent` helper for suitable CPU work | Treat it as a detached-task alias or blocking-I/O thread |

`Task {}` inherits eligible lexical actor context; `Task.detached` intentionally does not. Both are unstructured and need an owner for cancellation/results. A normal awaited `@concurrent` call stays in the current task while leaving actor isolation. See [modern-swift.md](modern-swift.md). [2] [4]

## @Model / SwiftData

A SwiftData `@Model` is not universally MainActor-isolated. Access models through their owning context/isolation: main-context UI code belongs on MainActor, while background persistence can use a dedicated `@ModelActor`. Pass `Sendable` snapshots or stable identifiers across boundaries, not live model/context references. Keep context access and change notification assumptions explicit. [5] [6]

## Compiler configuration

In Xcode, select Swift language mode independently from the compiler, and use **Strict Concurrency Checking: Complete** when migrating Swift 5 modules. In Swift 6 mode, complete checking is already part of the language. MainActor default isolation and `NonisolatedNonsendingByDefault` are separate choices, not prerequisites for Swift 6 checking. Do not change project settings solely because a reference example uses them. [1] [2] [3]

## Sources

[1]: https://developer.apple.com/documentation/swift/adoptingswift6 "Apple strict-concurrency adoption"
[2]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md "SE-0461 async execution and task isolation"
[3]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md "SE-0466 optional module isolation"
[4]: https://developer.apple.com/documentation/swift/task "Apple task lifetime and cancellation"
[5]: https://developer.apple.com/documentation/swiftdata/modelcontainer/maincontext "Apple MainActor-bound model context"
[6]: https://developer.apple.com/documentation/swiftdata/modelactor "Apple model actor serialization context"
