# EventKit productivity patterns (Reminders/Calendar from Swift)

Updated: 2026-11-30

Canon for Swift-first personal-productivity integration on macOS. Absorbed from a ReminderWatcher pattern and a one-shot Swift reminder helper, 2026-08-26. That historical example is provenance, not evidence that an Andromeda EventKit adapter is shipped.

## Law

Productivity integrations use Swift and native frameworks first, not scripting-language bindings or UI automation when EventKit provides the required API. `EKEventStore` is the native access boundary; the framework needs no third-party dependency. Permission, app identity, persistence, and downstream delivery still require explicit design.

## Authorization

Request only the access the feature needs. On iOS 17+/macOS 14+, use full access for reminders, and write-only or full access for calendar events according to whether reading is necessary. Below that floor, keep an explicitly guarded legacy access path if the product supports it. Handle denied, restricted, and revoked authorization as real states, not an empty successful result.

Provide the matching usage descriptions (`NSRemindersFullAccessUsageDescription`, `NSCalendarsWriteOnlyAccessUsageDescription`, or `NSCalendarsFullAccessUsageDescription`) and required platform entitlements. Sandboxed macOS calendar access needs the personal-information calendars entitlement. Request permission from the shipped app/helper identity; do not promise a once-per-host prompt or silently substitute a different binary identity. Retain the event store for the lifetime of associated EventKit objects.

## The watcher pattern (notifications, not tight polling)

```text
Authorize access
  → first-run baseline: fetch and mark existing items according to product policy
  → observe EKEventStoreChanged through NotificationCenter
  → coalesce changes; refetch and diff against persisted item/version state
  → submit a typed, idempotent domain operation
  → persist delivery state and surface health, ownership, pause, and retry controls
```

`EKEventStoreChanged` reports that the store changed, not the item delta. Refetch with an appropriate predicate and rebuild affected snapshots; don't rely on stale EventKit object instances. Remove observers and cancel outstanding work on teardown. Use bounded retries and cancellation, and distinguish permission loss from an empty store.

Seed on first run when history should not trigger actions. Deduplicate with a durable item/version or content-hash policy appropriate to edits, deletions, and replay. A blindly capped seen-set can evict old IDs and reprocess them on the next full fetch; bound storage with a documented reconciliation/retention strategy instead. Store private state in the app's designated data container, never a hard-coded operator home path.

## One-shot helper pattern (add/list)

- Await the asynchronous access request; don't block `MainActor` or a cooperative executor on a semaphore while waiting for a permission callback.
- Convert callback-based reminder fetches through a narrowly isolated async adapter. Preserve errors/cancellation, finish exactly once, and cancel outstanding fetch requests when the operation ends.
- Set `dueDateComponents` with an explicit calendar/time-zone policy; attach an `EKAlarm` when the feature intends an alert. A due date alone is not a guaranteed notification, and alarms remain subject to system settings.
- Priority mapping: EventKit `1/5/9` = high/medium/low, `0` = none.
- Date parsing and relative offsets need deterministic clock/time-zone tests, including daylight-saving boundaries.

## Canon fixes when absorbing watcher-style code

1. Prefer typed domain capabilities over backend-specific subprocess fan-out. Optional adapters remain planned until implementation and scoped proof exist.
2. If an external CLI is unavoidable, use `executableURL` and `arguments`, bounded process deadlines, concurrent stdout/stderr draining, and a typed result. See `cli-and-process.md`.
3. Confine EventKit objects to a deliberate actor/queue boundary and map to immutable `Sendable` domain values before crossing tasks. Merely declaring an actor does not make Objective-C objects or callbacks sendable.
4. Do not add a blanket `@unchecked Sendable` to bypass callback diagnostics. Keep any unavoidable interoperability seam narrow, documented, and tested.
5. Surface background activity and privacy-aware diagnostics. Never turn a watcher example into an invisible daemon.

## Product adaptation boundary

A notification-to-task pattern can support a reviewed productivity feature, but its destinations, authorization UI, persistence, and delivery contract belong to the product. No particular tracker, helper location, or fleet deployment is implied here. Client-facing surfaces expose stable capabilities and honest unavailable/planned states, not backend names.

## Official guidance

- [Accessing the event store](https://developer.apple.com/documentation/eventkit/accessing-the-event-store)
- [Request full access to reminders](https://developer.apple.com/documentation/eventkit/ekeventstore/requestfullaccesstoreminders%28completion:%29)
