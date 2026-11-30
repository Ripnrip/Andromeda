# Dependency Injection — framework-free default

Updated: 2026-11-30

Use protocol boundaries, constructor injection and **one composition root per executable/service**. Do not import a container for a handful of dependencies. A dependency framework can be an intentional upgrade when the graph warrants it; existing TCA dependency clients remain appropriate at reducer boundaries.

## Core rules

- **Put effects behind explicit boundaries.** Disk, network, clock, process and signal access need production and fixture/recording implementations. A protocol is useful when it expresses a real substitutable contract; a `Sendable` closure client can be the simpler equivalent.
- **Inject through the initializer.** Keep dependencies as `let` properties; do not resolve them inside methods or reach through mutable singletons.
- **Keep wiring visible.** A composition root such as `Environment.production` assembles the graph. Delegate domain wiring to small factories when necessary rather than making one unreviewable file.
- **Choose generics or existentials deliberately.** Keep a coordinator generic when associated types, specialization or type relationships matter. Use `any Protocol` for simpler heterogeneous storage. Add a small `Any*` eraser only when it bridges a genuine type-system/API boundary.
- **Test the same seam as production.** Unit tests inject fixtures and recorders through the same initializer. Keep real-boundary integration tests separate, explicitly authorized and deterministic where possible.

## The shape

```swift
// Contract sketch; ProcessSample/PressureProvider belong to the domain.
public protocol CensusProvider: Sendable {
    func sampleAll() throws -> [ProcessSample]
}

// Production and fixture implementations must both implement sampleAll().
public struct SystemCensus: CensusProvider { /* implementation */ }
struct FixtureCensus: CensusProvider {
    let samples: [ProcessSample]
    func sampleAll() throws -> [ProcessSample] { samples }
}

public struct Guardian<Census: CensusProvider, Sampler: PressureProvider>: Sendable {
    /* initializer-injected dependencies */
}

public struct GuardianEnvironment: Sendable {
    public let census: any CensusProvider
    public let sampler: any PressureProvider
    public static var production: GuardianEnvironment { /* composition */ }
    public func makeGuardian() -> Guardian<AnyCensusProvider, AnyPressureProvider> {
        /* bridge only where the generic coordinator needs erasure */
    }
}

public struct AnyCensusProvider: CensusProvider {
    private let sample: @Sendable () throws -> [ProcessSample]
    public init(_ base: any CensusProvider) { sample = { try base.sampleAll() } }
    public func sampleAll() throws -> [ProcessSample] { try sample() }
}
```

The fixture payload and captured production implementation must satisfy sendability too. For async effects, express `async throws` in the protocol/client rather than hiding blocking calls behind a task. See [concurrency.md](concurrency.md) and [cli-and-process.md](cli-and-process.md).

## When a dependency framework becomes worth it

Evaluate the project's supported `swift-dependencies` version when several packages share the same services, overrides vary by test context, or a deep graph makes manual threading the source of bugs. Map the existing environment to `DependencyValues` at the composition/effect boundary rather than allowing arbitrary use-site resolution.

A Swinject/Factory-style service locator is not the default: resolution at arbitrary call sites hides dependencies from the signature. Do not add or upgrade any library merely to match this reference. See [tca.md](tca.md).

## Isolation and mocks

A synchronous nonisolated protocol requirement cannot generally be fulfilled by an actor-isolated synchronous method. Prefer an async requirement if actor access is the real production contract. For synchronous fixtures, use immutable values or an audited locked final class; choose `Mutex` only when OS/toolchain availability permits, and keep lock scopes short. Do not use `@unchecked Sendable` to conceal a mutable payload or actor mismatch.

If the target uses Swift 6.2+ MainActor default isolation, check protocol and conformance isolation explicitly; the default is per module, not global across dependencies. See [modern-swift.md](modern-swift.md).

## Anti-patterns

- **Singletons as the seam** — global mutation makes the signature lie about needs.
- **Resolving inside methods** — hidden dependencies plus ordering hazards.
- **A container without a graph to justify it** — machinery without useful structure.
- **Mocks that bypass the production seam** — subclass overrides/swizzling instead of injected fixtures.
- **Actor mocks for synchronous nonisolated requirements** — change the contract or fixture design, not just the annotation.
