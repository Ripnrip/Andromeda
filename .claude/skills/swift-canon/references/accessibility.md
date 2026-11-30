# Accessibility

Updated: 2026-11-30

## Controls

- Prefer `Button` over `onTapGesture` for actions — native activation, VoiceOver semantics, keyboard, and focus behavior.
- Provide `accessibilityLabel` when the default label is unclear, and `accessibilityHint` only for non-obvious outcomes.
- Adding `.isButton` traits alone does not provide keyboard activation or a complete control implementation. Prefer a real control or an equivalent accessibility representation.
- Expose meaningful values and actions for custom sliders, steppers, and drag interactions; hints alone do not make gestures operable.

## Grouping

```swift
.accessibilityElement(children: .combine)
```

Join related text into a single swipe stop when it improves reading order. Don't combine independently actionable child controls into an inaccessible group.

## Dynamic Type

```swift
@ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 8
```

Use semantic fonts for body content, not a fixed `.font(.system(size: 12))`. Allow wrapping and layout changes at large sizes; don't shrink text merely to fit. Respect Bold Text and platform-specific text-size behavior. macOS resizing/native control typography needs its own review; see `typography.md`.

## Custom controls

```swift
.accessibilityRepresentation {
    Button("Perform action") { action() }
}
```

The representation must match the actual action, value, and enabled state. Keep visible and accessible content synchronized.

## Announcements

```swift
AccessibilityNotification.Announcement("Status changed").post()
```

Use on meaningful transitions, not every refresh or animation tick. Check the notification API's availability for lower-floor integrations, localize spoken text, and avoid unnecessary announcements when native controls already communicate the update.

## Motion and appearance

Read `accessibilityReduceMotion` and provide a static, fully informative fallback. Also inspect reduced transparency, increased contrast, and non-color status cues. A visual motion preference is not a haptics-disable preference; see `motion-haptics.md`.

## Previews

```swift
#Preview {
    MyView()
        .environment(\.dynamicTypeSize, .accessibility3)
}
```

An injected text-size preview verifies layout at that specimen size, not the entire system accessibility experience. Read-only system accessibility environment properties must not be written using SPI; use app-owned presentation inputs for deterministic stills.

## Testing

For affected controls, check VoiceOver reading order, rotor/actions, focus and keyboard navigation, and meaningful value announcements. Inspect representative large text and long localized content; use a targeted snapshot when layout regression coverage is relevant. A snapshot or automated audit alone cannot prove operability. Documentation-only edits do not require broad accessibility/snapshot suites.

## Domain copy

Spoken strings for product-specific states belong to the domain skill. Patterns belong here.

## Official guidance

- [SwiftUI accessibility modifiers](https://developer.apple.com/documentation/swiftui/view-accessibility)
- [Reduce Motion](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)
- [Typography and Dynamic Type](https://developer.apple.com/design/human-interface-guidelines/typography)
