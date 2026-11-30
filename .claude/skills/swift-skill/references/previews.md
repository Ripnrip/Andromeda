# Xcode Previews

Updated: 2026-11-30

Read [upstream previews](../../swift-canon/references/previews.md) for macro/toolchain details. Previews complement builds/tests; a declaration is not evidence it compiled, opened or rendered.

## Goals and state matrix

Iterate without a full app launch when appropriate. Name previews for relevant loading, empty, content, error, long content, large text and appearance states. Derive the product state list from [domain context](anima-delegation.md), not an invented capability.

```swift
#Preview("Healthy") { StatusView(state: .healthy) }
#Preview("Degraded") { StatusView(state: .degraded(reason: "offline")) }
```

These are illustrative deterministic fixtures, not live probes.

## TCA

```swift
#Preview {
    FeatureView(store: Store(initialState: State()) {
        FeatureReducer()
    } withDependencies: {
        $0.apiClient = .preview
    })
}
```

Match the resolved TCA API and define deterministic preview clients with no live I/O.

## Interactive

```swift
#Preview("Toggle") {
    @Previewable @State var enabled = true
    Toggle("Enabled", isOn: $enabled)
}
```

`@Previewable` needs macro support from the selected toolchain (introduced with Xcode 16); current runtime availability is iOS 17/macOS 14. Do not confuse compiler support with an OS-minimum bump. Use a harness view on unsupported toolchains.

## Fixtures and determinism

Use feature-local fixtures or PreviewSupport with explicit target/product-linking policy; the name alone does not exclude Release linkage. Share fixtures with affected tests.

Pin clocks/dates, IDs, random source, locale/time zone, content, appearance and size. Fully settled/revealed content comes synchronously from an app-owned presentation input, never from waiting for `.task`. Read public system Reduce Motion and combine extra app reduction with OR; do not write the get-only system key or use SPI. A recommended input is not a shipped-adapter claim. See [motion/haptics](motion-haptics.md) and [testing](testing.md).

## Rules

- No live network, credentials, production stores, uncontrolled timers or permission prompts.
- Keep named specimens and snapshot fixtures aligned; label recorded baselines separately from actual review renders.
- Inspect light/dark and text-size variants when supported/relevant, plus motion and reduced-motion specimens separately.
- Keep heavy server/telemetry imports out of view targets; colocate preview support by feature.
- State exactly which compile/open/render steps occurred. Docs-only edits require no broad snapshot run.
