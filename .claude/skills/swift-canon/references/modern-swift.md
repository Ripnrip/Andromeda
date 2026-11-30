# Modern Swift — version-scoped additions

Updated: 2026-11-30

Use newer features when the project's compiler, SDK and deployment targets support them. This reference is guidance, not permission to raise a manifest, dependency or OS minimum.

## Contents

- [Release configuration](#release-context-and-configuration)
- [Typed throws](#typed-throws--se-0413-swift-60)
- [Synchronization](#mutex--atomic--synchronization-swift-60)
- [Async isolation](#async-execution-and-isolation--se-0461--se-0466-swift-62)
- [Streams](#asyncstreammakestream--se-0388-swift-59)
- [Safe spans](#span--rawspan--se-0447-swift-62)
- [Swift 6.4](#swift-64-additions-to-evaluate-not-mandate)
- [Choices and sources](#what-to-prefer)

## Release context and configuration

As of this update, Swift.org distributes **Swift 6.4.3**. Apple's supported-Xcode table lists **Xcode 27.2**, with a **Swift 6.4 compiler**, as its newest non-beta entry; Xcode 27.3 is marked beta. Verify the selected toolchain separately from the downloadable release. [1] [2]

A compiler version is not a language mode: Swift 6.x supports Swift 6 and older compatibility modes. Swift 6 language mode enables complete concurrency checking; Swift 5 mode can enable complete checking during staged migration. Neither a newer compiler nor Swift 6 language mode automatically chooses MainActor default isolation or enables every future-language feature. [2] [3]

## Typed throws — SE-0413, Swift 6.0

```swift
enum RetainError: Error, Sendable {
    case unauthorized, malformedPayload, enqueueFailed(String)
}

// Contract sketch; OutboxRecord belongs to the calling project.
func retain(_ record: OutboxRecord) throws(RetainError) { /* implementation */ }
```

Use typed throws at narrow contracts where callers meaningfully handle the complete error domain. Keep plain `throws` for app-edge glue or open-ended failures. Model cancellation honestly: do not erase `CancellationError` into an unrelated domain failure. Swift 6.0 did not implement the original proposal's full closure thrown-type inference; annotate where the supported compiler needs context. [4]

## Mutex / Atomic — Synchronization, Swift 6.0

```swift
import Synchronization

// Requires the Synchronization deployment availability below.
final class Counter: Sendable {
    private let count = Mutex(0)
    func increment() -> Int { count.withLock { $0 += 1; return $0 } }
}
```

Prefer `Mutex` over new hand-rolled lock wrappers when supported. Apple's `Mutex` requires iOS 18, macOS 15, tvOS 18, watchOS 11 or visionOS 2; a Swift 6 compiler alone does not make it available on this canon's older OS baseline. Retain an audited compatible lock implementation when needed. [5]

`Mutex` is **non-recursive**: re-entering the same lock can deadlock. Keep critical sections short and synchronous, with no `await`, blocking I/O, or callbacks into unknown code. `Atomic<Value>` is for supported counters/flags with explicit memory-ordering reasoning, not a replacement for compound invariants or actors.

## Async execution and isolation — SE-0461 / SE-0466, Swift 6.2

```swift
// Swift 6.2+; an async function that explicitly leaves caller actor isolation.
@concurrent
func checksum(_ bytes: [UInt8]) async throws -> UInt64 {
    try Task.checkCancellation()
    return bytes.reduce(0) { $0 &+ UInt64($1) }
}
```

`@concurrent` applies to **async**, not synchronous, functions. It switches off the caller's actor to the generic executor, while remaining in the same task. It does not create a task, guarantee a particular background thread, or make blocking work safe for the cooperative executor. Prefer an awaited `@concurrent` helper for suitable CPU work when no independent lifetime is required. [6]

`Task.detached` instead creates an **unstructured detached task**. It is not a drop-in equivalent: isolation, task-local values and priority are not inherited as with a normal task; cancellation and result observation need an explicit owner. Keep it only when that independent task context is intentional. `Task {}` can inherit **lexical actor isolation**, a behavior that predates Swift 6.2, but remains unstructured. In particular, a task created inside a `nonisolated(nonsending)` function does not automatically inherit that function's dynamic caller actor. [6] [7]

`nonisolated(nonsending)` is a **Swift 6.2 async** spelling for running in the caller's actor context. Cheap synchronous nonisolated helpers already execute inline on the caller; do not add `(nonsending)` to them. The changed default for nonisolated async functions is separately gated by `NonisolatedNonsendingByDefault`. Without that option in Swift 6 mode, unannotated nonisolated async functions retain the earlier executor-switching behavior. [6]

Default MainActor inference is a **different**, per-module setting: `-default-isolation MainActor`, or `.defaultIsolation(MainActor.self)` in manifests using PackageDescription 6.2+. An unset setting defaults to nonisolated; imported modules retain their own isolation choices. Choose UI-oriented defaults deliberately, not globally for concurrent server/library code. [8]

## AsyncStream.makeStream — SE-0388, Swift 5.9

```swift
let (stream, continuation) = AsyncStream.makeStream(
    of: Event.self, bufferingPolicy: .bufferingNewest(1)
)
```

Use the factory to obtain the paired stream and continuation without an implicitly unwrapped optional. Choose buffering for the event contract: newest-only can suit replaceable state, but loses events and is wrong for a durable journal. `yield` is not producer backpressure; define overflow handling, finish and termination cleanup. See [concurrency.md](concurrency.md). [9]

## Span / RawSpan — SE-0447, Swift 6.2

Use lifetime-scoped non-owning views over contiguous memory for profiled parsers and interop. They reduce unsafe-pointer exposure but do not replace owned storage. Respect lifetime and deployment availability; do not introduce systems-level complexity to ordinary app models without evidence. [10]

## Swift 6.4 additions to evaluate, not mandate

Swift 6.4 adds async calls in `defer` and cancellation shields for cleanup. Use shields only for necessary, bounded cleanup, not to make business work ignore cancellation. It also adds source-level warning control; keep suppressions narrow and justified rather than hiding isolation defects. [11]

SwiftPM 6.4 uses Swift Build by default and changes artifact locations. Locate binaries with `swift build --show-bin-path` using the same build arguments; do not hard-code `.build/debug`. See [spm.md](spm.md). Subprocess reached 1.0 as a separate package; assess its version/toolchain requirements before adoption, without silently adding a dependency. See [cli-and-process.md](cli-and-process.md). [11] [12]

## What to prefer

| Older idiom | Version-scoped choice |
|---|---|
| Detached task solely to escape a UI actor | Swift 6.2+ awaited `@concurrent` async helper, when the same task lifetime is wanted |
| New bespoke lock wrapper | `Mutex` where OS/toolchain availability permits; audited fallback otherwise |
| Callback continuation capture dance | Swift 5.9+ `AsyncStream.makeStream`, with an explicit lifetime/buffer contract |
| Opaque failures at a closed contract | Swift 6.0+ `throws(DomainError)` when the error domain is actually closed |
| Hard-coded SwiftPM artifact directory | `swift build --show-bin-path` with matching configuration/architecture |

## Sources

[1]: https://www.swift.org/install/macos/ "Swift.org macOS release downloads"
[2]: https://developer.apple.com/xcode/system-requirements/ "Apple Xcode compiler and language-mode matrix"
[3]: https://developer.apple.com/documentation/swift/adoptingswift6 "Apple Swift 6 strict-concurrency adoption"
[4]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0413-typed-throws.md "SE-0413 typed throws"
[5]: https://developer.apple.com/documentation/synchronization/mutex "Apple Mutex availability and semantics"
[6]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md "SE-0461 async function isolation"
[7]: https://developer.apple.com/documentation/swift/task "Apple task ownership and cancellation"
[8]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md "SE-0466 default actor isolation"
[9]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0388-async-stream-factory.md "SE-0388 AsyncStream factory"
[10]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0447-span-access-shared-contiguous-storage.md "SE-0447 Span and RawSpan"
[11]: https://www.swift.org/blog/swift-6.4-released/ "Swift 6.4 release announcement"
[12]: https://docs.swift.org/latest/documentation/packagemanagerdocs/6.4/ "SwiftPM 6.4 release notes"
