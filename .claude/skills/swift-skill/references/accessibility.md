# Accessibility

Updated: 2026-11-30

Read [upstream accessibility](../../swift-canon/references/accessibility.md) and [typography](../../swift-canon/references/typography.md). Product-specific spoken copy belongs to [domain context](anima-delegation.md); expose stable capabilities and honest state, not private providers/configuration.

## Controls

- Prefer Button over onTapGesture for native activation, VoiceOver, focus and keyboard behavior.
- Supply a meaningful label; use hints for non-obvious outcomes.
- `.isButton` traits alone do not implement keyboard activation or a complete control.
- Custom drag/adjustment needs equivalent accessible actions and input methods; hints alone are not operability.

## Grouping

```swift
.accessibilityElement(children: .combine)
```

Combine related text when it improves reading order, not independently actionable controls.

## Text and layout

```swift
@ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 8
```

Use semantic fonts and repository design tokens, wrapping/stacking for large text and localization. Do not shrink meaningful content into fixed tiny text. Respect supported Dynamic Type/Bold Text; macOS native sizing/window resizing needs separate review.

## Custom controls

```swift
.accessibilityRepresentation {
    Button("Perform action") { action() }
}
```

Match the visible action, value and enabled state.

## Announcements

```swift
AccessibilityNotification.Announcement("Status changed").post()
```

Check platform availability and localize. Announce meaningful transitions, not every refresh or motion tick; do not duplicate native announcements or claim live success from demo state.

## Motion and appearance

Read system Reduce Motion; use a static fully informative fallback and app-owned still inputs rather than writing get-only environment/SPI. Review contrast, transparency and non-color status cues. Haptics preference is separate. See [motion/haptics](motion-haptics.md).

## Previews and proof

```swift
#Preview {
    MyView().environment(\.dynamicTypeSize, .accessibility3)
}
```

This specimen checks layout at one size, not the entire accessibility experience. For changed controls, check VoiceOver reading order/actions, keyboard focus and dismissal, large/long content, and value announcements. Screenshots cannot prove operability. Use scoped rendering proof when relevant, not broad suites for docs-only edits; see [testing](testing.md).
