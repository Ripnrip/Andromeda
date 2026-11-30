# Testing

Updated: 2026-11-30

Read [upstream testing](../../swift-canon/references/testing.md) for complete snapshot integration and historical baseline/provenance lessons. Preserve those original scar dates and Exhibit 7 references; this documentation refresh does not rerun historical proof.

## Match proof to the diff

Enumerate affected contracts, run the smallest relevant check once, then expand only for an observed failure, flake or uncovered contract. Record commands, results and limitations. Docs-only changes need content/link/scope checks, not broad builds or snapshots. Logic changes need boundary behavior; changed UI needs actual review renders and scoped regression proof; changed motion needs temporal evidence and reduced-motion review.

| Layer | Tool | Target |
|-------|------|--------|
| Pure logic | Swift Testing `#expect` | transforms, decoding, ordering |
| TCA | TestStore | effects and state transitions |
| UI pixels | SnapshotTesting | deterministic affected specimens |
| E2E | XCUITest | changed critical full paths, sparingly |

## Pure and reducer tests

```swift
@Test
func derivesCorrectly() {
    #expect(transform(input) == expected)
}

// Schematic TCA flow; keys/actions match the supported package.
@Test
func flow() async {
    let store = TestStore(initialState: State()) { Reducer() } withDependencies: {
        $0.client = .test
    }
    await store.send(.start) { $0.loading = true }
    await store.receive(\.done) { $0.loading = false }
}
```

Inject time, IDs, effects and telemetry. Cover relevant invalid input, failure, cancellation and stale/duplicate-result cases, not only success. No production-store or uncontrolled network access.

## Snapshots

```swift
// Sketch: requires the project's supported host/image strategy.
import SnapshotTesting

@Test @MainActor
func appearance() {
    let view = MyView(state: .error).frame(width: 320)
    assertSnapshot(of: view, as: .image(layout: .sizeThatFits))
}
```

Use actual pinned helpers/strategies. Environment record flags such as `RECORD_SNAPSHOTS` work only if helpers read them; there is no universal recording switch. Verify the configured record workflow before use; normal CI compares rather than silently records.

Commit baselines from the verifying environment. Inspect non-void content and fresh test/artifact provenance; a flat-image detector is a heuristic, not visual correctness. Unchanged bytes can be legitimate and alone prove neither a failed record nor a fresh render. Preserve the historical compile-gated record/byte-diff lesson without claiming the old workflow/pins are current.

A recorded regression baseline is not automatically an actual review render. Changed UI needs a sanitized revision-pinned [PR-body gallery](andromeda-review-canon.md), explicitly labeling evidence types and verifying the links render.

## Determinism

Pin content, image/SDK/toolchain/fonts/runtime, dimensions/scale/appearance, clocks, IDs, randomness, locale and time zone as relevant. Derive complete settled content synchronously from an app-owned presentation input. Read the public get-only system Reduce Motion value, never write it or promote historical SPI; combine app reduction with OR. Use bounded readiness conditions when asynchronous lifecycle is the tested behavior, not arbitrary waiting.

A still cannot prove cancellation, timing or operability. Exercise those changed contracts separately. See [previews](previews.md) and [motion/haptics](motion-haptics.md).

## Telemetry and anti-patterns

Inject test/no-op telemetry instead of production globals. `XCTestConfigurationFilePath` is not a universal Swift Testing/host detector. Swift Testing and XCTest can coexist; avoid duplicate registrations and parallel global-bootstrap interference.

Avoid full-window-only proof where small specimens isolate the regression, live network in unit tests, XCUITest solely for pixel layout, or claiming a declaration/upload/skipped step is rendered evidence. Required CI and milestone checks remain the [merge gate](andromeda-review-canon.md); a focused docs check is not all CI green.
