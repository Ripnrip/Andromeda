# SPM — Package Practices

Updated: 2026-11-30

## Structure

```text
Package/
├── Package.swift
├── Sources/MyLib/
└── Tests/MyLibTests/
```

## Package.swift

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MyLib",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MyLib", targets: ["MyLib"])],
    targets: [
        .target(name: "MyLib"),
        .testTarget(name: "MyLibTests", dependencies: ["MyLib"]),
    ]
)
```

This is an illustrative baseline, not an instruction to bump an existing package. Distinguish the tools-version header and PackageDescription API availability, the selected Swift compiler, language mode, package dependencies, SDK and OS deployment targets.

## Rules

- Keep library products aligned with domains and dependencies acyclic.
- Use `path:` dependencies for deliberate monorepo-local packages; ensure published packages do not accidentally depend on private filesystem paths.
- Keep preview support and test fixtures out of the Release app target.
- Keep UI packages independent from server implementations.
- Review dependency/lockfile churn explicitly; do not update packages as an incidental compiler repair.
- Use declared package resources and bundle access, not assumptions about the working directory.

## Strict concurrency and isolation

Swift 6 language mode already enables complete concurrency checking; do not unconditionally add `.enableUpcomingFeature("StrictConcurrency")` to Swift 6 targets. During Swift 5 migration, enable complete checking through supported build settings and fix boundaries before switching modes. [1]

In tools-version 6.2+ manifests, `.defaultIsolation(MainActor.self)` is available as a separate per-target opt-in. It is not a requirement for strict concurrency and is usually unsuitable as a blanket default for highly concurrent libraries/servers. `NonisolatedNonsendingByDefault` independently controls nonisolated async caller-context execution. See [modern-swift.md](modern-swift.md) and [concurrency.md](concurrency.md). [2] [3]

## SwiftPM 6.4 build-system changes

SwiftPM 6.4 uses **Swift Build** by default. Artifact locations and test-runner layout change; use `swift build --show-bin-path` with the same configuration/architecture arguments as the build. Do not hard-code artifact paths in typed installers or diagnostics. When diagnosing a concrete migration failure, `--build-system native` is a documented comparison/fallback, not permission to hide a failure or permanently rewrite CI. [4]

Record exact compiler/Xcode/SDK versions and build arguments in evidence. A latest downloadable toolchain is not proof that the selected local toolchain or every supported package has been tested.

## Focused verification

```console
swift build --package-path Packages/MyLib
swift test --package-path Packages/MyLib --filter RelevantSuite
swift build --package-path Packages/MyLib --show-bin-path
```

These are documentation examples, not a maintained shell script. Select the actual affected package and filter; do not run every package or snapshot suite by default. Build in dependency order: core → client → UI. Test a release configuration when release-only behavior or distribution changes.

## Domain package graph

Domain-specific package layouts belong in the project skill, such as **anima-swift** `spm-modularity.md`; this reference owns general package craft.

## Sources

[1]: https://developer.apple.com/documentation/swift/adoptingswift6 "Apple strict-concurrency language-mode adoption"
[2]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md "SE-0466 per-target default isolation"
[3]: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md "SE-0461 caller-context execution opt-in"
[4]: https://docs.swift.org/latest/documentation/packagemanagerdocs/6.4/ "SwiftPM 6.4 release notes"
