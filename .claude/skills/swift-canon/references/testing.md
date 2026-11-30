# Testing

Updated: 2026-11-30

## Match proof to the change

Documentation-only changes need focused content/link/scope checks, not broad snapshot suites merely because snapshots exist. Logic changes need behavioral tests at the affected boundary. UI changes need actual affected-surface review renders and scoped regression coverage; motion changes also need temporal proof and reduced-motion review. State exactly what ran, rendered, recorded, or was not verified.

## Pyramid

| Layer | Tool | Target |
|-------|------|--------|
| Pure logic | Swift Testing `#expect` | transforms, decode |
| TCA | `TestStore` | effects, state |
| UI pixels | SnapshotTesting | stable views |
| E2E | XCUITest | critical paths only — sparingly |

## Pure

```swift
@Test
func derivesCorrectly() {
    #expect(transform(input) == expected)
}
```

Inject clocks, random sources, filesystem/network clients, and telemetry at the affected boundary. Keep tests isolated from live stores and credentials. Avoid wall-clock sleeps when a controllable test clock can drive the behavior.

## TestStore

```swift
@Test
func flow() async {
    let store = TestStore(initialState: State()) { Reducer() } withDependencies: {
        $0.client = .test
    }
    await store.send(.start) { $0.loading = true }
    await store.receive(\.done) { $0.loading = false }
}
```

This is a schematic flow; dependency keys and received-action syntax must match the pinned TCA version. Assert cancellation, failures, and state transitions, not only the happy path.

## Snapshots

```swift
import SnapshotTesting

@Test @MainActor
func appearance() {
    let view = MyView(state: .error).frame(width: 320)
    assertSnapshot(of: view, as: .image(layout: .sizeThatFits))
}
```

The historical example assumes a project/pinned-library SwiftUI image strategy. Use the actual supported host/strategy for the target; don't claim a snippet compiled just because it appears in documentation.

Record example: `SNAPSHOT_TESTING_RECORD=1 swift test` is a repository convention only where test helpers read that variable. The historical CI convention uses a `[record-snapshots]` tip and a baselines artifact; check the actual workflow before invoking it. Normal verification compares rather than silently records.

Commit `__Snapshots__/` only from the environment that verifies those bytes. **Recorded regression baselines are not automatically actual review renders.** A PR gallery must label each evidence type and show the affected surface from the stated revision; baseline artifacts alone do not prove the app was opened or the gallery rendered. Use sanitized, revision-pinned review assets rather than private artifact URLs in public PRs.

**The snapshot environment is image + Xcode pin + fonts**, plus runtime/device, scale, appearance, locale, and capture configuration where relevant. Historical font substitution caused text-metric divergence in PR #65/#67, Sep 2026. Provision and verify required fonts through the approved CI setup; don't rely on an operator machine's installed fonts. A shared rendering-environment change requires considering every affected baseline tree, not just the current feature lane. This docs refresh does not assert that the historical environment pins are current.

## Determinism

Every nondeterminism source must be forced to a still, complete frame with pinned content before capture:

- Read `accessibilityReduceMotion` for the system preference. Its current public declaration is get-only; do not write `.environment(\.accessibilityReduceMotion, true)` or rely on `\._accessibilityReduceMotion` SPI. Use a public app-owned writable motion/settled-state input, combined with the system preference using OR. The recommended seam is not a claim that a repository adapter has shipped.
- Derive fully revealed content synchronously from that input. A `.task`-driven reveal can be captured before the task starts. A historical AppKit workaround pre-hosted in an `NSWindow`, displayed it, and pumped the run loop for 0.4 seconds; fixed waiting is not a deterministic contract and should not be the default remedy. When asynchronous lifecycle behavior itself is under test, await an explicit readiness condition with a bounded timeout.
- Pin the random source, not only motion. Prefer deterministic source fixtures shared by gallery specimens and tests; pin metrics, IDs, dates/clocks, locale, and time zone too.
- Mock all effectful clients; no live permission prompts, production persistence, or uncontrolled ambient loops.
- Exercise cancellation and changed motion preferences separately from still captures. A static image cannot prove those behaviors.

## Swift Testing + SnapshotTesting (historical 1.19 integration note)

The original pinned integration used the suite trait `.snapshots(record:)` and passed `file:` / `testName:` through helpers rather than assuming `assertSnapshot` accepted `sourceLocation:`. Keep helper source/test identity explicit so baselines don't all inherit a helper's name, and verify signatures against the pinned library instead of treating 1.19 as a newly verified latest release.

Swift Testing and XCTest may coexist in a target. Avoid registering the same case twice through wrappers or dual-framework annotations, and investigate runner/test-name differences before landing duplicate baseline trees. Use XCTest for UI testing or framework-specific integration where it is required; there is no need for a blanket project-wide migration.

## Telemetry in tests

Inject no-op or test telemetry rather than bootstrapping production globals. `XCTestConfigurationFilePath` can identify some XCTest-hosted runs, but is not a universal Swift Testing/test-host detector. Avoid parallel-suite interference from process-global setup.

## Anti-patterns

- Capturing only the full app window when small specimens can isolate a regression.
- XCUITest for pure pixel-layout regression when snapshots cover the requirement.
- Live network in unit tests.
- Treating a declaration, skipped CI step, or baseline artifact as rendered proof.

## Baseline integrity — never green against a void (Aug 2026)

A snapshot comparison verifies consistency, not meaningful content: a blank baseline can continue passing. Historical guardrails and lessons:

- `BaselineIntegrityTests` in AndromedaOrchestrator scans committed PNGs for flat images using sampled-color thresholds, adaptive stride, and a minimum sample count. This is a heuristic guard, not proof of visual correctness; legitimate sparse specimens need deliberate treatment rather than blind threshold weakening.
- Historical record flow: `[record-snapshots]` tip → strict `swift build --build-tests` gate → record step → artifact upload. Every record lane needs its own compile gate and evidence that its tests executed. A tolerant step can otherwise upload old committed bytes after a swallowed compile failure.
- Compare artifact bytes and provenance against the intended revision before landing. Identical bytes can be correct when nothing changed; they are **not by themselves proof that recording failed**. For an expected visual/environment change, investigate unchanged outputs with test execution, artifact manifests, and logs rather than claiming fresh renders from upload success alone.
- Baselines are verifying-environment-bound: don't substitute workstation PNGs for runner artifact bytes.
- Historically, `[record-snapshots]` denoted a shared image-change event and re-recorded every snapshot lane behind compile gates. Preserve that workflow meaning where configured; it is not a reason to trigger records for ordinary docs-only changes. Record detection must precede a scope early-exit when the marker is meant to override scope.
- The marker can travel in squash-merge subjects. Strip `[record-snapshots]` from merge/PR titles according to the workflow so main verifies instead of unexpectedly records after merge.

## Deterministic vs flaky — discriminate before fixing (Sep 2026)

Identical match percentages across runs suggest deterministic divergence against stale bytes; differing magnitudes suggest timing or state variation. These are diagnostic clues, not proof. Inspect the actual images, environment, and revision first; only refresh baselines after accepting the intended visual change. Fix rendering determinism when a race is demonstrated.

A single-job lane can appear non-failing because an earlier failure skipped later steps. Check that each required step/test actually executed, not just the overall job label or failed-step list.

Byte-diff loops must use unambiguous absolute paths on both sides. A relative path resolved from the wrong working directory can compare a file to itself; this produced a historical false "515/515 byte-identical" finding. Prefer the approved typed tooling rather than adding maintained shell automation.

## Determinism from the environment

Reduce-motion stills, journal clocks, RNG, and locale derive from injected values (`shown || reduceMotion`, an app-owned settled policy, or a clock seam), never from hoping a `.task` fires before capture. See anti-patterns **Exhibit 7**; preserve its historical scar context rather than redating the incident.

## Official guidance

- [Reduce Motion environment value](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)
- [Managing model data](https://developer.apple.com/documentation/swiftui/managing-model-data-in-your-app)
- [Previewable macro](https://developer.apple.com/documentation/swiftui/previewable%28%29)
