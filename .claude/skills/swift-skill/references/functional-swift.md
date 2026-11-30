# Functional Swift

Updated: 2026-11-30

Read [upstream functional Swift](../../swift-canon/references/functional-swift.md) for reusable craft and serialization detail. Keep Andromeda business rules pure and I/O at typed capability/client/effect edges.

## Principles

1. **Immutable data** — `let`, value types, inspectable Sendable payloads.
2. **Pure transforms** — no I/O or mutable globals; inject time, IDs and randomness.
3. **Explicit failure** — typed errors, `Result` or optional according to contract, not force-unwraps or silent zero values.
4. **Composition** — small functions and clear pipelines; use loops when streaming/effects or allocation make them more honest.

## Layout

```text
Feature/
├── Models/
├── Transform/     # pure only — no SwiftUI, network or storage
├── Clients/       # effects
└── UI/ or TCA/
```

## Patterns

```swift
// Contract sketches; Input/Output are domain value types.
public func deriveStatus(from input: Input) -> Output { /* pure transform */ }

return .run { [client] send in
    let raw = try await client.fetch()
    await send(.derived(deriveStatus(from: raw)))
}
```

Keep cancellation distinct from domain failure. Derive public status from actual results, not timers, provider labels or imagined success.

## Collections

```swift
Dictionary(grouping: items, by: \.key)
items.filter { /* predicate */ }.map { /* pure transform */ }
```

Specify ordering where presentation/wire contracts require it; dictionary iteration and concurrent completion are not stable ordering guarantees.

## Result

```swift
public func decode<T: Decodable>(
    _ type: T.Type, from data: Data
) -> Result<T, DecodeError> {
    Result { try JSONDecoder().decode(type, from: data) }
        .mapError { _ in .invalidData }
}
```

`DecodeError` is a domain error in this sketch. A sanitized public failure is valid only if it preserves the distinctions callers need; retain private diagnostics at the classified adapter boundary.

## Wire and test contracts

Use typed DTOs, Codable and explicit CodingKeys for production and valid fixtures. Test required null members separately from omission; `encodeNil(forKey:)` differs from `encodeIfPresent`. Sorted keys stabilize member order, not canonical cross-language JSON. Only an actual ordering/exact-byte/signing contract requires its configured ordering or specified canonical scheme. Preserve intentionally malformed raw fixtures and independent byte oracles. See [canonical review law](../../swift-canon/references/review-canon.md) and [anti-patterns](../../swift-canon/references/anti-patterns.md).

Test pure functions with deterministic input/output and `#expect`, without effect mocks inside the pure core. Cover invalid input, boundary and ordering cases; inject shell effects through production seams. Do not trigger UI suites for a nonvisual transform/doc change.

## Anti-patterns

- Side effects in `map` or presentation properties
- Large functions mixing policy, serialization and I/O
- Mutable singletons for domain state
- Current time/random IDs/ambient iteration in proof fixtures
