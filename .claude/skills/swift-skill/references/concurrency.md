# Concurrency — Swift 6

Updated: 2026-11-30

Read [upstream concurrency](../../swift-canon/references/concurrency.md) and [modern Swift](../../swift-canon/references/modern-swift.md) for compiler facts and version-scoped APIs. Apply the following at Andromeda capability/package boundaries; this update does not validate a toolchain or change deployment floors.

## Defaults

- Swift 6 language mode already enables complete checking. Track compiler, language mode, SDK, default isolation and upcoming features separately; do not redundantly enable `StrictConcurrency` as an upcoming feature in Swift 6.
- Use `@MainActor` for UI mutation and UI-owned observable stores. `@Observable` alone is not isolation.
- Inspect Sendable payloads/captures across isolation boundaries, not just the outer conformance.

## Patterns

### AsyncStream

```swift
// Contract sketch: Event is a Sendable domain value.
public var events: @Sendable () async -> AsyncStream<Event>

for await event in await client.events() {
    try Task.checkCancellation()
    await handle(event)
}
```

Choose buffering and overflow for the real contract. Latest-value loss may suit status, not an authoritative journal. Finish finite streams and clean up upstream subscriptions; `yield` is not backpressure or durable delivery. Keep termination cleanup safe for its callback isolation.

### Task groups

```swift
// Sketch: FetchResult is Sendable; the input list is deliberately bounded.
await withTaskGroup(of: FetchResult.self) { group in
    for url in urls { group.addTask { await fetch(url) } }
    for await result in group { /* aggregate by stable identity */ }
}
```

Bound fan-out for large inputs. Completion order is not input order. A timeout race still waits for noncooperative children; cancellation is a request, not forced termination.

### Actor for shared mutable state

```swift
actor Cache {
    private var store: [String: Data] = [:]
    func get(_ key: String) -> Data? { store[key] }
}
```

Recheck invariants after suspension; prevent duplicate work and stale-result application. Own handles, cancellation and results for unstructured `Task {}`/`Task.detached`. Swift 6.2+ awaited `@concurrent` async helpers remain in the current task; they are not detached aliases or blocking-I/O threads.

## Boundary rules

| Do | Don't |
|----|-------|
| Transfer Sendable snapshots/IDs | Capture live persistence objects in effects |
| Capture explicit value clients | Hide mutable state behind implicit captures |
| Hop explicitly to the UI actor from callbacks | Assume callback scheduling proves isolation |
| Check cancellation and tear down subscriptions | Fire-and-forget work with no owner |

## SwiftData

A `@Model` is not universally MainActor-isolated. Keep access on its owning context: main-context UI on MainActor; background persistence may use a dedicated `@ModelActor`. Send snapshots/IDs, not live model/context references, across boundaries.

## Repository application

Call stable capabilities before backend plumbing. A callback stream does not justify a hidden watcher/daemon: expose state, owner and controls, classify failures, and keep secret/provider details behind the curtain. See [review law](andromeda-review-canon.md) and [upstream process law](../../swift-canon/references/cli-and-process.md).
