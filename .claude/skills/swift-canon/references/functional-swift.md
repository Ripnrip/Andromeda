# Functional Swift

Updated: 2026-11-30

Pure core, imperative shell. Keep business rules in testable functions; put I/O at client/effect boundaries.

## Principles

1. **Immutable data** — prefer `let`, value types and inspectable `Sendable` payloads.
2. **Pure transforms** — no I/O or mutable globals; inject clocks, UUID generation and randomness when they affect output.
3. **Explicit failure** — use a typed error, `Result` or optional according to the contract, rather than force-unwrapping invalid input.
4. **Composition** — keep small functions and explicit pipelines; prefer a clear loop over a clever chain with hidden work.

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

// Shell: reducer effect or client method.
return .run { [client] send in
    let raw = try await client.fetch()
    let derived = deriveStatus(from: raw)
    await send(.derived(derived))
}
```

Keep cancellation distinct from domain failures. Use typed throws only where the error domain is genuinely closed; a narrow contract should not require misleading conversions of arbitrary network/storage errors. See [modern-swift.md](modern-swift.md).

## Collections

```swift
Dictionary(grouping: items, by: \.key)
items.filter { /* predicate */ }.map { /* transform */ }
```

Prefer declarative operations when clearer. State ordering explicitly: dictionary/set iteration and concurrent completion order are not stable presentation or wire ordering. Sort by a defined key when order is contractual. Avoid repeated allocation or traversal in measured hot paths.

## Result

```swift
public func decode<T: Decodable>(
    _ type: T.Type, from data: Data
) -> Result<T, DecodeError> {
    Result { try JSONDecoder().decode(type, from: data) }
        .mapError { _ in .invalidData }
}
```

This example deliberately exposes a sanitized closed failure. Keep diagnostic detail inside a privacy-aware adapter when useful; do not use `try?` or `.mapError` to erase load-bearing failure distinctions.

## Serialization and deterministic output

Use `Codable`, explicit `CodingKeys` and configured `JSONEncoder`/`JSONDecoder`, not hand-escaped JSON string concatenation. Specify dates, nonconforming floats and wire enum keys at the contract boundary. Version schemas and test round trips plus known wire fixtures.

`.sortedKeys` stabilizes JSON object-key order, **not canonical JSON**. Arrays still follow their supplied order, and number/date/escaping representation can differ across encoders. For cross-language hashes/signatures, adopt an explicit canonicalization specification and fixture bytes; do not assume pretty printing or sorted keys proves interoperability. Apple's option promises lexicographic key ordering; RFC 8785 additionally specifies primitive serialization, sorting rules and UTF-8 output. [1] [2]

## Testing

Test pure functions with deterministic input/output fixtures and `#expect`; no mocks are needed inside the pure core. Add boundary, invalid-input and ordering cases. Inject effects in shell tests, and preserve behavior with identical fixtures/digests when replacing an implementation.

## Anti-patterns

- Side effects in `map` or computed presentation properties.
- Long functions mixing policy, serialization, retries and I/O.
- Mutable singletons for domain state.
- Snapshotting current time, random IDs or unnormalized iteration order.

## Sources

[1]: https://developer.apple.com/documentation/foundation/jsonencoder/outputformatting-swift.struct/sortedkeys "Apple JSONEncoder sorted-key guarantee"
[2]: https://www.rfc-editor.org/rfc/rfc8785.html "RFC 8785 JSON Canonicalization Scheme"
