# Combine — Publisher Boundaries

Updated: 2026-11-30

Read [upstream Combine](../../swift-canon/references/combine.md) for the full bridge contract. Default to one-shot async/await or an appropriate AsyncSequence for new clients. Combine remains supported for real publisher composition and legacy modules; it is not blanket-deprecated.

## Native async iteration

```swift
// Consume at the isolated client/adapter, not across a reducer boundary.
for await value in nonFailingPublisher.values {
    // Map to a Sendable domain value before crossing isolation.
}
```

Use `for try await` for failing publishers and preserve failure. `.values` requires iOS 15/macOS 12. Review demand, subscription timing, burst delivery and cancellation; it does not promise every hot event is retained.

## Custom bridges

A custom stream must specify buffering/drop behavior, completion, failure, subscription installation races and termination cleanup. A latest-value buffer may suit UI status, not authoritative events.

Do not capture AnyCancellable directly in `continuation.onTermination`: the Sendable callback may run outside the subscription owner's actor. Synchronize installation/cancellation behind a narrow client seam; deinitialization cancellation alone does not establish safe ownership. No blanket unchecked Sendable workaround.

## When to use

| Combine | async/await |
|---------|-------------|
| NotificationCenter, Timer, KVO, useful publisher pipelines | New typed client/effect interfaces |
| Existing URLSession.dataTaskPublisher composition | URLSession.data(for:) one-shot work |
| Existing Published modules | Suitable new observable UI stores |

## Operators

| Operator | Use |
|----------|-----|
| map / compactMap | Pure transform before bridge |
| removeDuplicates | Skip redundant state updates |
| debounce | Search fields |
| switchToLatest | Cancel stale requests |

## Rules and TCA

Confine publishers/subscriptions to clients/adapters; expose documented async/stream contracts outward. No AnyCancellable in reducer State. `receive(on:)` is scheduling, not actor isolation. Own subjects, cancellation and retain-cycle prevention explicitly.

```swift
// Sketch: client owns publisher lifecycle and exports Sendable values.
return .run { [client] send in
    for await value in client.updates() {
        await send(.updated(value))
    }
}.cancellable(id: CancelID.observer)
```

Match the pinned [TCA](tca.md) API and cancel when feature ownership ends. Test immediate completion, before/after-install cancellation, bursts and teardown at the affected adapter; do not claim an example adapter shipped.
