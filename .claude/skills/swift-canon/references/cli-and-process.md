# CLI tools & subprocess discipline

Updated: 2026-11-30

Preserve the practical lessons from production CLI failures without treating an incident workaround as a universal platform guarantee. Keep operational automation in typed Swift code; the console examples below are documentation only.

## Contents

- [Process lifecycle](#process-helpers-bounded-lifetime-and-concurrent-drains)
- [Repository roots](#guard-against-accidental-home-rooted-git-repos)
- [Shipping binaries](#shipping-swiftpm-binaries-on-macos)
- [UUID v5](#hash-interop-with-uuid-v5)
- [Regex](#regex-gotchas)
- [Interactive wrappers](#testing-interactive-command-wrappers)
- [Serialization](#serialization-boundary)

## Process helpers: bounded lifetime and concurrent drains

Every process runner needs a deadline and a cancellation policy. A child waiting on input or a full pipe must degrade the tool, never stall it.

The earlier runner polled for exit before reading stdout and left stderr unread. That is not a safe recipe: either pipe can fill, blocking the child before it can exit. **Start draining both stdout and stderr while the child is running**, concurrently with exit observation. After confirmed exit, finish the drains to EOF under a separate bound; descendants can retain pipe handles after their parent exits. Reading one pipe fully and only then the other is also unsafe.

Use a reviewed runner abstraction with these responsibilities:

1. Spawn the exact executable with typed arguments, a deliberate working directory and a minimal environment. Avoid shell interpolation; explicitly close/provide stdin for noninteractive tools.
2. Start stdout and stderr drains before waiting. Read chunks or bounded lines, not a per-byte bulk loop. Cap retained output; keep draining/discarding or terminate by policy once the cap is reached.
3. Observe exit without blocking a cooperative executor thread. Use a monotonic deadline and explicit cancellation checks; `Thread.sleep` polling is neither automatically cancellation-safe nor appropriate inside async code.
4. On timeout/cancellation, request graceful termination, then escalate to forceful termination after a bounded grace period. Define process-group/descendant ownership rather than assuming killing one PID kills a tree.
5. Confirm termination/reaping and bound EOF cleanup. Return a typed result distinguishing spawn failure, nonzero exit, signal, timeout, cancellation and truncated output.

```swift
// Contract sketch, not a complete runner implementation.
enum ProcessOutcome: Sendable {
    case exited(code: Int32, stdout: Data, stderr: Data, truncated: Bool)
    case signaled(Int32)
    case timedOut
    case cancelled
    case spawnFailed(String)
}
```

At an optional observation boundary, translate failure into “observation unavailable” and record the reason; do not erase every failure into `nil` inside the runner. Avoid logging raw arguments, environment values or captured output before privacy filtering.

Swift's separately distributed **Subprocess** package reached 1.0 alongside Swift 6.4. Its repository documents bounded collection, concurrent output streaming and configurable cancellation teardown. Prefer evaluating that reviewed implementation over a bespoke runner when dependency policy permits, but check the **pinned tag's** API, SDK and toolchain requirements: `main` examples are not a compatibility promise. No dependency adoption is implied here. [1] [2]

## Guard against accidental home-rooted git repos

A stray `.git` in the user's home can make repository scans traverse the whole home tree. Compare the discovered root against the intended repository and reject unexpected home/filesystem roots before expensive commands:

```swift
let standardized = (trimmedRoot as NSString).standardizingPath
let home = (FileManager.default.homeDirectoryForCurrentUser.path as NSString).standardizingPath
if standardized == home || standardized == "/" {
    return RepositorySnapshot(capturedAt: .now)
}
```

Standardizing resolves lexical path components, not symlink identity. Use canonicalized URLs/resource identity when that distinction matters, and keep repository discovery subject to a deadline.

## Shipping SwiftPM binaries on macOS

- Build a fresh artifact and install through a typed installer with rollback; do not overwrite a running executable's bytes. Use a prepared replacement and controlled rename/activation where appropriate.
- Locate the build output using `swift build --show-bin-path` with matching build arguments. SwiftPM 6.4 changes artifact layout; do not assume `.build/debug`. [3]
- Inspect actual load commands/rpaths. If the executable relies on `@loader_path`, the corresponding dylibs must be next to it. SwiftPM does **not** promise that every dynamic dependency uses that arrangement.
- Preserve the historical macOS 26 beta lesson: stale/invalid signatures produced `Code Signature Invalid / Invalid Page` crashes, and re-signing the copied executable and its dylibs repaired that local installation. This is an incident workaround, not evidence that every beta/release requires ad-hoc re-signing.
- Match signing to distribution policy. Ad-hoc `codesign -f -s -` can suit permitted local development artifacts; it is not a substitute for release signing, entitlements or notarization. Do not re-sign third-party artifacts indiscriminately.

## Hash interop with UUID v5

When identifiers must match a UUID v5 namespace/name contract, hash the namespace bytes plus the exact UTF-8 name, then set the version/variant bits. Foundation's UUID value is not itself a namespace/name hashing API.

```swift
import Foundation
import CryptoKit

/// Derive the UUID v5 URL-namespace identifier for an exact UTF-8 name.
func uuid5String(_ name: String) -> String {
    var digest = Insecure.SHA1()
    digest.update(data: Data([0x6b,0xa7,0xb8,0x11,0x9d,0xad,0x11,0xd1,
                              0x80,0xb4,0x00,0xc0,0x4f,0xd4,0x30,0xc8])) // NAMESPACE_URL
    digest.update(data: Data(name.utf8))
    var b = Array(digest.finalize().prefix(16))
    b[6] = (b[6] & 0x0F) | 0x50
    b[8] = (b[8] & 0x3F) | 0x80
    let hex = b.map { String(format: "%02x", $0) }.joined()
    let i = hex.startIndex
    func s(_ f: Int, _ t: Int) -> String {
        String(hex[hex.index(i, offsetBy: f)..<hex.index(i, offsetBy: t)])
    }
    return "\(s(0,8))-\(s(8,12))-\(s(12,16))-\(s(16,20))-\(s(20,32))"
}
```

The URL namespace is `6ba7b811-9dad-11d1-80b4-00c04fd430c8`. Keep cross-language known-answer fixtures for deduplication contracts. The historical source reported byte-identical Python interoperability; this update has not rerun that proof. UUID v5 is for deterministic identity, not authentication or a modern security digest. [4]

## Regex gotchas

- `String.range(of:options:[.regularExpression])` has no dot-matches-newlines option. Use `NSRegularExpression` with `.dotMatchesLineSeparators` for multiline blocks, and bridge ranges with `Range(match.range, in: text)` rather than assuming UTF-16 offsets are Swift indices.
- Canonicalize paths according to the required identity/security policy before comparison; lexical normalization alone does not prove containment through symlinks.

## Testing interactive command wrappers

Use a documented noninteractive `--version` or `--help` path with stdin closed and an owned deadline. Compare the direct executable with any wrapper to isolate startup/environment effects. Interactive shell startup can restore sessions and print banners; do not rely on it for production subprocess execution or maintain shell-based operational automation.

## Serialization boundary

Use typed `Codable` models and `JSONEncoder`/`JSONDecoder` for JSON; do not assemble escaped JSON strings in process/CLI helpers. `.sortedKeys` can stabilize object-key order for fixtures, but is not canonical JSON and cannot alone define cross-language signatures or hashes. See [functional-swift.md](functional-swift.md).

## Sources

[1]: https://www.swift.org/blog/swift-6.4-released/ "Swift 6.4 and Subprocess 1.0 release"
[2]: https://github.com/swiftlang/swift-subprocess "Official Subprocess collection streaming and teardown guidance"
[3]: https://docs.swift.org/latest/documentation/packagemanagerdocs/6.4/ "SwiftPM 6.4 artifact-location changes"
[4]: https://www.iana.org/assignments/uuid "IANA UUID namespace registry"
