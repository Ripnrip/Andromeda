# Logging

Updated: 2026-11-30

Use `os.Logger` on Apple platforms and the project's `swift-log`/telemetry adapters on portable servers. Keep event intent structured; do not force an Apple-only logging import into cross-platform domain code.

## Baseline

```swift
import OSLog

let logger = Logger(subsystem: "com.example.app", category: "sync")
logger.info("Starting sync for \(itemCount, privacy: .public) items")
```

## Rules

- Log structured events, not diary entries. Use stable categories and bounded phase/status/error classifications.
- Classify identifiers as potentially private. Counts and sanitized enum codes can be public; arbitrary names, paths, URLs and error descriptions cannot.
- Never log secrets, tokens, raw auth headers or private payloads. Scrub before sending to an exporter; truncation alone is not redaction.
- Use levels honestly: `debug`, `info`, `notice`, `warning`, `error`, `fault`.
- Treat dynamic string interpolation as private unless deliberately classified otherwise. Do not mark `localizedDescription` public merely because it is convenient.
- Keep background work observable through state, ownership and controls as well as logs. Rate-limit repeated failures and preserve a final outcome.

## Emoji conventions

Emoji prefixes are optional. Use them only if they improve scanability and remain consistent; they do not replace severity or typed metadata.

```swift
logger.notice("✅ Cache warmed")
logger.warning("⚠️ Retry scheduled")
logger.error("❌ Upload failed; code=\(failureCode, privacy: .public)")
```

Here `failureCode` is a sanitized bounded domain code, not a user/server-supplied string. Avoid random emoji soup, decoration on every line, and emojis standing in for machine-readable status.

## Review questions

- Would the event diagnose the failure without exposing input?
- Are every interpolated field and exporter path privacy-classified?
- Is the convention consistent or noise?
- Should this be a metric/span rather than another log line?
- Can the operation be correlated without using a personal identifier?

## Emoji-prefixed, typed internal events — Aug 2026

Preserve the historical lesson: internal observability is a product surface, not an afterthought. The emoji requirement is a project-specific convention, not universal Swift law.

- **One event enum with associated values:** `case screenChanged(Screen)`; derive glyph/name/summary in exhaustive switches. Use `Codable` for export and `Sendable` for safe transfer.
- **One bridge to `os.Logger`:** categories map to streams, with no scattered arbitrary format strings. Keep exporter-facing attributes structured rather than parsing glyphs.
- **An observable bounded ring journal:** capacity is named, ownership and overflow are explicit, and an in-app status surface works even when downstream integrations are unavailable.
- **Injected clocks in journal views:** snapshots must remain deterministic.

Separate operation IDs from high-cardinality metric labels. Propagate span context with the SDK's async-aware mechanism; do not assume thread-local storage follows Swift tasks. See [opentelemetry.md](opentelemetry.md).
