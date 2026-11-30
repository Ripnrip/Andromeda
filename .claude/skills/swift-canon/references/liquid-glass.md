# Liquid Glass (iOS 26+ examples)

Updated: 2026-11-30

Custom Liquid Glass styling is a scoped design choice, not a requirement to restyle every view or raise the canon's deployment floor. Standard SwiftUI, UIKit, and AppKit components adopt system treatment when built and run with the applicable SDK/OS combination. Use custom glass primarily for important controls/navigation, not as a background for every content row.

## Basic

```swift
// iOS-specific example; other platforms need their own availability guards.
if #available(iOS 26, *) {
    content
        .padding()
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
} else {
    content
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
}
```

Use `.interactive()` only when the element actually supports interaction, with native control semantics. An effect does not create a button, keyboard activation, or accessibility action. A material fallback preserves hierarchy, not identical pixels; provide a more opaque fallback when custom content needs it for contrast.

## Grouped

```swift
if #available(iOS 26, *) {
    GlassEffectContainer(spacing: 24) {
        HStack { /* related glass controls */ }
    }
}
```

Apply glass to the relevant children. Container spacing controls how nearby effects blend; it is not simply HStack spacing. Keep effect count bounded and avoid stacking unrelated containers.

## Buttons

```swift
if #available(iOS 26, *) {
    Button("Confirm", action: confirm)
        .buttonStyle(.glassProminent)
} else {
    Button("Confirm", action: confirm)
        .buttonStyle(.borderedProminent)
}
```

All newer glass symbols, including containers and styles, need availability boundaries, not just the first `.glassEffect` call. For macOS or other supported platforms, check the specific symbol declaration rather than relying on an iOS-only guard; Apple's `glassEffect` declaration lists macOS 26 as well. Do not infer unsupported platforms from a shared version number.

## Rules

- Apply `.glassEffect()` after modifiers that define layout/appearance to be captured by the effect.
- Use `glassEffectID` plus `@Namespace` inside an appropriate container for deliberate morph transitions.
- Preserve consistent shapes and semantic token-based tints across related controls.
- Prefer standard controls before custom glass, and avoid backgrounds that obscure system bars or scroll-edge contrast treatment.
- Check light/dark, varied underlying content, Reduce Transparency, Increase Contrast, and Reduce Motion. Custom effects need explicit review even when standard components adapt automatically.

For a glass UI change, provide actual affected-surface review renders and motion evidence when transitions changed. Record snapshot baselines only in the verifying CI environment, and label them separately from review renders. A documentation-only refresh needs no broad snapshot suite; see `testing.md`.

## Official guidance

- [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- [glassEffect declaration](https://developer.apple.com/documentation/swiftui/view/glasseffect%28_:in:%29)
