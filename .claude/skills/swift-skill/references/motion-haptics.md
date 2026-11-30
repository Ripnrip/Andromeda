# Motion & Haptics

Updated: 2026-11-30

Read [upstream motion/haptics](../../swift-canon/references/motion-haptics.md) for platform details. Product status/interaction mappings belong to [domain context](anima-delegation.md), not a second generic canon.

## iOS haptics

```swift
@MainActor
enum Haptic {
    case light, medium, success, warning, error

    func play(enabled: Bool = true) {
        guard enabled else { return }
        switch self {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}
```

Fire on meaningful transitions, not loops/polls. Respect explicit tactile preference and hardware support. Reduce Motion is a visual preference, not haptics-disable. Feedback supplements visible/spoken results. Consider supported SwiftUI sensoryFeedback for UI-owned triggers; check each feedback kind's platform behavior.

## macOS

```swift
NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
// .generic, .levelChange, .alignment
```

Supported trackpad hardware only; visual feedback remains primary.

## Reduce Motion

```swift
@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
@AppStorage("reduceMotion") private var appReduceMotion = false
private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }
```

An app may reduce motion further, not override system reduction. Provide fully informative static labels/icons/content. Cancel or pause active loops when policy/visibility changes.

The public system environment value is get-only. Do not write it through `.environment` or use underscored SPI. For deterministic stills, use an app-owned writable/immutable presentation input that affects rendering synchronously; this is a proposed seam, not a claim that a repository adapter shipped. See [previews](previews.md) and [testing](testing.md).

## SF Symbols

```swift
if #available(iOS 18, macOS 15, watchOS 11, tvOS 18, visionOS 2, *) {
    Image(systemName: "arrow.triangle.2.circlepath")
        .symbolEffect(.rotate, isActive: isLoading && !reduceMotion)
} else {
    Image(systemName: "arrow.triangle.2.circlepath")
}
```

Verify each effect independently of the base modifier. Show accessible textual status too; stop indefinite effects when hidden/inactive. “Success” feedback must follow a real operation result.

## Sound

Optional effects are off by default behind an explicit preference. Required notifications follow platform authorization/user settings, never an app bypass.
