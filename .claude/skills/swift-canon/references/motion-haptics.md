# Motion & Haptics

Updated: 2026-11-30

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

Fire on meaningful transitions, not loops or polls. Respect an explicit app haptics preference and hardware support. Reduce Motion controls visual motion; it does not mean the person has disabled tactile feedback. Haptics must supplement a visible/spoken result, never be the only signal. Keep feedback generators on the UI actor and prepare/reuse them only when latency warrants it.

For SwiftUI-owned triggers, consider `sensoryFeedback` instead of a manual
generator when its feedback type fits the supported platform. Use its condition
or feedback closure to honor the app preference and meaningful transitions;
audio/haptic availability differs by device and feedback kind.

## macOS

```swift
NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
// .generic, .levelChange, .alignment
```

Use on supported trackpad hardware; visual feedback remains primary. Not all feedback types or devices produce equivalent sensations.

## Reduce Motion

Read the public system value, then combine any app-owned reduction preference using logical OR:

```swift
@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
@AppStorage("reduceMotion") private var appReduceMotion = false

private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }
```

An app preference may reduce motion further, never force animation against the system preference. Apply it to shake, bounce, large spatial transitions, decorative loops, and reveals. Provide static labels/icons and fully revealed text so disabling animation cannot hide information. Cancel or pause already-running animation tasks when preferences or scene activity change.

Apple's current public `EnvironmentValues.accessibilityReduceMotion` declaration is get-only. Do not write `.environment(\.accessibilityReduceMotion, true)` or rely on the underscored storage SPI. For deterministic previews/tests, add a writable app-owned presentation input or custom environment key and combine it with the system value. A settled-state input must affect rendering synchronously, not wait for `.task`; see `previews.md` and `testing.md`. Such an input is a recommended seam, not an assertion that a repository adapter exists.

## SF Symbols

```swift
if #available(iOS 18, macOS 15, watchOS 11, tvOS 18, visionOS 2, *) {
    Image(systemName: "arrow.triangle.2.circlepath")
        .symbolEffect(.rotate, isActive: isLoading && !reduceMotion)
} else {
    Image(systemName: "arrow.triangle.2.circlepath")
}
```

The base symbol-effect modifier is older than `.rotate`; verify each effect independently. Use a text status or accessible value alongside a loading symbol, and stop indefinite effects when inactive or hidden.

## Sound

Off by default for optional app effects, behind an explicit preference. Avoid gratuitous automatic sounds; required notifications follow the platform's authorization and user settings rather than an app bypass.

## Domain mapping

Status-to-haptic/motion mappings live in domain skills, for example anima-swift `fabric-status.md`. This document explains implementation and accessibility boundaries.

## Official guidance

- [Reduce Motion environment value](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)
- [RotateSymbolEffect](https://developer.apple.com/documentation/symbols/rotatesymboleffect)
- [SensoryFeedback](https://developer.apple.com/documentation/swiftui/sensoryfeedback)
