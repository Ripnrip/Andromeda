# OpenTelemetry

Updated: 2026-11-30

Use the project's resolved Swift telemetry SDK and existing adapters. OpenTelemetry Swift APIs, modules and exporter support vary by package/version; the shapes below are conceptual, not a claim that a newer SDK was installed or compiled.

## Bootstrap

Configure the tracer/meter provider once at the composition root. Keep service identity, sampling, exporter destinations and credentials behind typed configuration; do not expose integration names or secrets in public product UI.

```swift
// Version-specific shape; verify imports/initializers in the pinned SDK.
import OpenTelemetryApi
import OpenTelemetrySdk

func bootstrap(serviceName: String) {
    let exporter = StdoutSpanExporter()  // development only
    let processor = SimpleSpanProcessor(spanExporter: exporter)
    OpenTelemetry.registerTracerProvider(
        tracerProvider: TracerProviderBuilder()
            .add(spanProcessor: processor)
            .with(resource: Resource(attributes: ["service.name": .string(serviceName)]))
            .build()
    )
}
```

A stdout/simple processor is an illustrative development setup, not the production default. Use supported batching/export adapters with explicit queue capacity, export timeout and drop/failure reporting for remote delivery. Exporter outages must not block the operation or create unbounded memory growth. Flush/shutdown through the service's bounded lifecycle rather than hidden background jobs.

## Spans

```swift
let span = tracer.spanBuilder(spanName: "operation").startSpan()
defer { span.end() }
span.setAttribute(key: "operation.phase", value: "fetch")
// Record a scrubbed/classified failure and status according to the pinned API.
```

End spans on success, error and cancellation. Model expected cancellation separately from unexpected failure. Propagate parent context deliberately across task boundaries; do not assume thread-local context follows Swift async tasks, or that `Task.detached` inherits task-local context. Use the existing SDK's async-aware context mechanism and test parent/child linkage with an in-memory exporter.

## Metrics

```swift
// Pseudocode: instrument construction/recording APIs are SDK-specific.
let histogram = meter.histogram(name: "operation.duration")
histogram.record(duration, attributes: boundedDimensions)
```

Name units explicitly and keep values consistent with them, such as seconds versus milliseconds. Use bounded classifications for dimensions. Do not put operation IDs, user IDs, arbitrary paths, URLs or error descriptions into metric labels.

## Logging correlation

Include trace/span identifiers in structured log metadata when an active context exists; avoid ad-hoc parsing of log prose. Keep the logging adapter portable, with OSLog at Apple boundaries and swift-log where required. See [logging.md](logging.md).

## Privacy

Scrub before export. Truncating an error is not privacy filtering: its first bytes may contain tokens, URLs or personal data. Prefer typed failure codes and counts; classify optional diagnostics separately and default to omission for unknown payloads. Never send auth headers, full prompts, user content or environment dumps as attributes/events.

## Focused verification

Use an in-memory exporter to verify span closure, async parentage, failure classification, privacy scrubbing and bounded shutdown. Test exporter-unavailable behavior without contacting a live endpoint. Avoid broad telemetry/network suites for a docs-only change.

## Domain span names

Domain operation names belong in the project skill, such as **anima-swift** `anima-telemetry.md`. SDK composition and general observability practices stay here.
