# OpenTelemetry

Updated: 2026-11-30

Read [upstream telemetry](../../swift-canon/references/opentelemetry.md) and [logging](../../swift-canon/references/logging.md). Use the resolved SDK/existing adapters; these shapes are conceptual, not a newly installed or compiled SDK claim.

## Bootstrap

Configure once at a visible composition root, with typed configuration, privacy policy and test seams. Keep exporter destinations, credentials and provider selection out of public product UI.

```swift
// Version-specific sketch; verify imports/initializers in the supported SDK.
import OpenTelemetryApi
import OpenTelemetrySdk

func bootstrap(serviceName: String) {
    let exporter = StdoutSpanExporter() // development only
    let processor = SimpleSpanProcessor(spanExporter: exporter)
    OpenTelemetry.registerTracerProvider(
        tracerProvider: TracerProviderBuilder()
            .add(spanProcessor: processor)
            .with(resource: Resource(attributes: ["service.name": .string(serviceName)]))
            .build()
    )
}
```

Production export needs bounded queues/timeouts, drop/failure reporting and bounded flush/shutdown. An unavailable exporter must not stall work or cause unbounded growth. No hidden background jobs.

## Spans and metrics

```swift
let span = tracer.spanBuilder(spanName: "operation").startSpan()
defer { span.end() }
span.setAttribute(key: "operation.phase", value: "fetch")
// Record classified/scrubbed failure using the pinned API.
```

Close on success, failure and cancellation; model expected cancellation honestly. Propagate async parent context explicitly, not via assumed thread-local inheritance or detached-task context. Correlate trace/span IDs in structured logs.

Metrics use explicit units and bounded dimensions. SDK construction/recording signatures vary; consult upstream/pinned adapters rather than a copied histogram pseudocode signature. Do not label metrics with user/operation IDs, paths, URLs or arbitrary errors.

## Privacy and project application

Truncation is not privacy filtering. Scrub before export; prefer typed bounded failure codes/counts and omit unknown diagnostics. No auth headers, prompts, user content or environment dumps in attributes/events. Missing visibility is private; credential/cloak content is internal.

Meaningful decisions use the project's typed event surface, consistent glyphs and OSLog bridge where required. Glyphs supplement metadata. A bounded visible journal exposes state without exposing providers, secrets or operator locations. Logs alone do not prove background ownership/controls.

Domain span/event vocabulary belongs to [domain context](anima-delegation.md). Use an in-memory exporter for focused closure/parentage/privacy/exporter-unavailable/shutdown tests when that contract changes; no broad network suite for docs-only edits. See [testing](testing.md).
