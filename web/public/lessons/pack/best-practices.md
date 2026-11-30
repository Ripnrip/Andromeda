# Swift engineering best practices

Updated: 2026-11-30

Read this before implementation or review, then load the linked reference for the affected boundary. Apply repository policy above these reusable defaults.

## Version-sensitive facts

As of this date, Swift.org's current release is **Swift 6.4.3**; Apple's newest non-beta supported-Xcode entry is **Xcode 27.2**, with compiler **Swift 6.4**. Xcode 27.3 is listed as beta. This is release context, not a repo upgrade or a claim of local validation. [1] [2]

Keep **compiler version**, **Swift language mode**, **SDK/deployment target** and **isolation options** distinct. Swift 6 language mode already enables complete concurrency checking. Swift 6.2 introduced separate MainActor default-isolation and nonisolated-async caller-context opt-ins; merely selecting a newer compiler does not imply them. [2] [3] [4] [5]

`@concurrent` is Swift 6.2+ **async function** executor switching in the current task, not a `Task.detached` alias. `Mutex` is Swift 6-era API but requires iOS 18/macOS 15 or corresponding supported platforms. SwiftPM 6.4 changes build artifacts and uses Swift Build by default; resolve the binary path with matching `swift build --show-bin-path` arguments. [4] [6] [7]

## Engineering checklist

- [ ] **State the supported matrix.** Record selected toolchain/Xcode, language mode, isolation/feature settings, SDK and oldest supported OS. Do not bump dependencies or minimums as collateral cleanup. See [modern-swift.md](modern-swift.md) and [spm.md](spm.md).
- [ ] **Model the domain.** Prefer typed IDs and enums with exhaustive behavior switches; keep wire keys stable and handle external unknown cases deliberately. See [enum-design.md](enum-design.md).
- [ ] **Keep a pure core.** Inject time, IDs and randomness; make ordering and failure contracts explicit. Use Codable, not hand-escaped JSON; sorted keys alone are not canonical cross-language bytes. See [functional-swift.md](functional-swift.md).
- [ ] **Expose dependencies.** Use initializer injection and visible composition roots; choose protocol/closure clients and erasers for actual boundaries, not ceremony. See [dependency-injection.md](dependency-injection.md).
- [ ] **Prove isolation.** Inspect Sendable captures, actor ownership and static state. Recheck invariants after suspension; `@Observable` is not a synchronization mechanism. See [concurrency.md](concurrency.md).
- [ ] **Own async lifetime.** Prefer structured tasks; explicitly own unstructured task handles, cancellation and result observation. Bound task-group fan-out; a timeout race is not hard termination for a noncooperative child. See [concurrency.md](concurrency.md).
- [ ] **Define stream delivery.** Choose buffering/loss policy, finish finite streams and clean up upstream subscriptions. `yield` is not backpressure or durable delivery. See [concurrency.md](concurrency.md).
- [ ] **Contain processes.** Use typed executable/arguments, bounded output, concurrent stdout/stderr drains, deadlines and bounded teardown/reaping. No maintained shell automation or hidden daemons. See [cli-and-process.md](cli-and-process.md).
- [ ] **Keep UI native.** Render state with stable identity, semantic typography, accessibility and Reduce Motion; keep business logic out of `body`. See [swiftui-views.md](swiftui-views.md), [typography.md](typography.md) and [accessibility.md](accessibility.md).
- [ ] **Keep effects at boundaries.** On supported TCA versions, use value clients, explicit test dependencies and cancellation IDs; do not send from escaped callbacks. See [tca.md](tca.md).
- [ ] **Preserve server contracts.** Keep auth, input limits and cancellation observable; generated APIs stay generated and adapters stay handwritten. See [hummingbird.md](hummingbird.md) and [openapi-server.md](openapi-server.md).
- [ ] **Make failures observable and private.** Use structured events and bounded-cardinality metrics; scrub before export and propagate context across async work without assuming thread-local storage. See [logging.md](logging.md) and [opentelemetry.md](opentelemetry.md).
- [ ] **Test the changed behavior.** Use deterministic fixtures, boundary/failure/cancellation cases and focused package tests. Add snapshots and a PR-body gallery only for changed visuals; identify baselines versus review renders. See [testing.md](testing.md) and [review-canon.md](review-canon.md).
- [ ] **Review honestly.** Keep scope narrow, preserve historical scar dates/exhibit numbers, answer substantive threads and distinguish executed checks from unverified examples. Never claim all CI green from a docs-only check. See [anti-patterns.md](anti-patterns.md) and [review-canon.md](review-canon.md).

## Sources

[1]: https://www.swift.org/install/macos/ "Swift.org stable release downloads"
[2]: https://developer.apple.com/xcode/system-requirements/ "Apple supported Xcode compiler and language modes"
[3]: https://developer.apple.com/documentation/swift/adoptingswift6 "Apple strict-concurrency adoption"
[4]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md "SE-0461 async execution and caller-context opt-in"
[5]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md "SE-0466 optional MainActor module defaults"
[6]: https://developer.apple.com/documentation/synchronization/mutex "Apple Mutex availability"
[7]: https://docs.swift.org/latest/documentation/packagemanagerdocs/6.4/ "SwiftPM 6.4 build system and artifact paths"
