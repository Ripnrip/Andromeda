# Liquid Glass (iOS 26+ examples)

Updated: 2026-11-30

Read [upstream Liquid Glass](../../swift-canon/references/liquid-glass.md). Keep custom styling to scoped requested design work, not a blanket restyle or deployment-floor bump. Standard components may adopt system treatment with the applicable SDK/OS; prefer native controls and the [repository design contract](../../../../DESIGN.md).

## Basic

```swift
// iOS-specific sketch; other platforms need their own symbol guards.
if #available(iOS 26, *) {
    content.padding()
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
} else {
    content.padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
}
```

Interactive styling does not create control semantics. Use it only for real interaction; fallback preserves hierarchy, not identical pixels. Prefer controls/navigation over glass backgrounds on every content row.

## Grouped and buttons

```swift
if #available(iOS 26, *) {
    GlassEffectContainer(spacing: 24) {
        HStack { /* related glass controls */ }
    }
}

if #available(iOS 26, *) {
    Button("Confirm", action: confirm).buttonStyle(.glassProminent)
} else {
    Button("Confirm", action: confirm).buttonStyle(.borderedProminent)
}
```

Guard containers/styles/IDs as well as the first glassEffect call. For macOS or another target, inspect the exact symbol; an iOS guard is not universal. Container spacing controls effect blending, not HStack layout alone.

## Rules and proof

Apply glass after layout/appearance modifiers; use container/namespace/IDs only for deliberate transitions. Keep shapes and semantic token tints consistent, no raw color literals. Inspect contrast, transparency, Reduce Motion, varied backgrounds and supported appearance states. UI changes need actual affected renders and temporal proof if motion changed; baselines remain verifying-environment artifacts and separate evidence. A docs-only refresh triggers no broad snapshots. See [testing](testing.md) and [review law](andromeda-review-canon.md).
