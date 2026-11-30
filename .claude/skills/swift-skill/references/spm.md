# SPM — Package Practices

Updated: 2026-11-30

Read [upstream SPM](../../swift-canon/references/spm.md) for tools-version, isolation and build-system details. Keep Andromeda package boundaries intact; do not bump dependencies/minimums during a compile or documentation repair.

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

This is an illustrative baseline, not a repository manifest change. Tools-version/PackageDescription APIs, compiler, language mode, dependencies, SDK and OS floor are different settings.

## Rules

- Align products with domains; keep dependencies acyclic and UI independent of server implementations.
- Use deliberate local path dependencies, never private filesystem assumptions in published packages.
- PreviewSupport/test fixtures need explicit Release-linking policy, not just a name.
- Declare resources and access via bundles, not working-directory guesses.
- Review manifest/lockfile churn; no incidental package upgrades.
- Repository design tokens/parity belong to their declared modules; no package import cycle to obtain colors.

## Strict concurrency and build artifacts

Swift 6 language mode already enables complete checking; do not unconditionally add `.enableUpcomingFeature("StrictConcurrency")`. During Swift 5 migration use supported complete-checking settings. MainActor default isolation and NonisolatedNonsendingByDefault are separate target choices; a blanket UI default is unsuitable for concurrent servers/libraries. Read [upstream modern Swift](../../swift-canon/references/modern-swift.md).

SwiftPM 6.4 changes build/artifact layout; typed installers locate output with `swift build --show-bin-path` using matching configuration/architecture. Do not assume `.build/debug` or adopt a new build system silently.

## Focused proof

```console
swift build --package-path Packages/MyLib
swift test --package-path Packages/MyLib --filter RelevantSuite
swift build --package-path Packages/MyLib --show-bin-path
```

Documentation commands only, not maintained shell automation. Select the actual affected package/filter; dependency order is core → client → UI. Check Release only when release behavior/distribution changed. Docs-only edits require no broad build/test suite. Actual domain graph belongs to [domain context](anima-delegation.md); record exact commands/results/limits through [review law](andromeda-review-canon.md).
