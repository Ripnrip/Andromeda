# Combine — Legacy Bridges

Updated: 2026-11-30

Default to async/await for one-shot operations and an appropriate `AsyncSequence` for new stream interfaces. Combine remains supported and useful for publisher composition, debounce, KVO, notifications, and existing `ObservableObject` modules; it is not blanket-deprecated.

## Native async iteration

For a publisher owned on the correct actor, `.values` exposes an asynchronous sequence:

```swift
// Consume at the isolated client boundary, not by capturing a raw publisher
// into a reducer effect across an actor boundary.
for await value in nonFailingPublisher.values {
    // Map to a Sendable domain value before handing it to another actor.
}
```

For a failing publisher, use `for try await` and handle the error explicitly. The native bridge is available from iOS 15/macOS 12. Review demand, subscription timing, cancellation, and burst behavior for a hot source; an async sequence is not a guarantee that every event is buffered or durably retained.

## Custom bridge contract

A custom `AsyncStream` bridge must define buffering/drop behavior, map output to `Sendable` values, finish on publisher completion, and cancel its subscription when the consumer terminates. `AsyncThrowingStream` must preserve failure where that matters. Test immediate completion, cancellation before/after subscription installation, re-subscription, burst delivery, and teardown.

Do not copy a generic `sink` helper that captures `AnyCancellable` directly in `continuation.onTermination`. That handler is `@Sendable` and may run outside the subscription owner's actor. Keep installation and cancellation synchronized behind a narrowly scoped client boundary; do not silence the compiler with a blanket `@unchecked Sendable`. `AnyCancellable` automatically cancels on deinitialization, but that does not establish safe cross-actor ownership or delivery semantics.

A bounded latest-value buffer can be appropriate for UI status; it is not appropriate for events whose loss would violate a product contract. Use an explicit durable/replayable event design where required.

## When to use

| Combine | async/await |
|---------|-------------|
| NotificationCenter, Timer, KVO and useful publisher pipelines | New clients and effect-facing async interfaces |
| Existing `URLSession.dataTaskPublisher` composition | `URLSession.data(for:)` for one-shot operations |
| Existing `@Published` modules | Suitable new `@Observable` UI models |

## Operators

| Operator | Use |
|----------|-----|
| `map` / `compactMap` | Transform before a bridge |
| `removeDuplicates` | Skip redundant UI updates |
| `debounce` | Search fields |
| `switchToLatest` | Cancel stale requests |

## Rules

- Confine publisher/subscription ownership to the client or adapter layer.
- Expose async methods or a documented stream interface outward.
- No `AnyCancellable` in reducer `State`.
- `receive(on:)` selects delivery scheduling; it is not a Swift actor-isolation annotation. Keep UI mutation and subject ownership explicitly isolated.
- Cancel streams with feature lifetime, and avoid retain cycles through subscriptions/tasks.

## TCA

```swift
return .run { [client] send in
    for await value in client.updates() {
        await send(.updated(value))
    }
}.cancellable(id: CancelID.observer)
```

`client.updates()` illustrates a typed client contract, not an already-shipped adapter. Its implementation owns the publisher, teardown, and buffering rules. Keep the example aligned with the pinned TCA dependency API.

## Official guidance

- [Publisher values](https://developer.apple.com/documentation/combine/publisher/values-v7nz)
- [AnyCancellable](https://developer.apple.com/documentation/combine/anycancellable)
