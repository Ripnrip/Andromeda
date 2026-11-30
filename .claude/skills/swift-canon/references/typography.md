# Typography

Updated: 2026-11-30

Default to semantic system typography unless the product has a deliberate brand override. SF Pro is the default on iOS, iPadOS, macOS, tvOS, and visionOS; watchOS uses SF Compact. Let system font APIs choose the appropriate platform and language variant rather than hard-coding a font's PostScript name.

## Rules

- Prefer semantic text styles over hand-picked point sizes.
- Build hierarchy with weight, style, spacing, and layout before inventing custom fonts.
- Respect Dynamic Type where the platform supports it, including accessibility sizes and Bold Text. macOS does not have the same system Dynamic Type behavior; test native control fonts, window resizing, and any app-provided text-size controls separately.
- Scale a required custom font relative to its semantic style, and use `@ScaledMetric` for related geometry where appropriate. Avoid shrinking meaningful text to force a fixed layout.
- Allow wrapping and stacked layouts for long localized strings and larger text. Check truncation, right-to-left layout, and meaningful symbol legibility.
- Use the repository's semantic color/design tokens for text emphasis; color alone must not carry hierarchy or status.

## Typical hierarchy

- `.largeTitle` / `.title`
- `.headline`
- `.body`
- `.subheadline`
- `.caption`

## Avoid

- decorative font stacks for ordinary product UI
- fixed tiny text
- arbitrary kerning/tracking everywhere
- mixing too many weights/styles in the same surface

## Review questions

- Does this look native and calm?
- Is the hierarchy clear without over-styling?
- Will it survive large text, localization, and resizing on the supported platform?
- Is custom typography actually required here?

For text/layout changes, inspect the affected specimens at a representative large size and appearance. Documentation-only changes do not require a broad snapshot run. Pin custom-font availability and rendering-environment provenance for baselines; review renders are separate evidence. See `testing.md`.

## Official guidance

[Apple HIG: Typography](https://developer.apple.com/design/human-interface-guidelines/typography)
