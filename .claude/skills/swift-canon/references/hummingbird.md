# Hummingbird

Updated: 2026-11-30

Use the project's supported **Hummingbird 2.x** version. Examples illustrate the established server shape, not a latest-version assertion or an instruction to upgrade the package or toolchain.

## Minimal app

```swift
import Hummingbird

let router = Router()
router.get("/health") { _, _ -> String in "ok" }

let app = Application(
    router: router,
    configuration: .init(address: .hostname("127.0.0.1", port: 8080))
)
try await app.runService()
```

The address is an illustrative development loopback, not an operational endpoint. Make bind configuration explicit at the composition root; never silently turn a local bridge into a public service.

## Middleware

Keep middleware order explicit: request correlation → privacy-aware logging → authentication/authorization → handler. Ensure the error boundary wraps every failure it must translate; nesting/registration order determines what it can observe.

```swift
// Version-scoped sketch: use the middleware available in the pinned package.
router.middlewares.add(LogRequestsMiddleware(.info))
// Register project error/auth/correlation middleware at deliberate boundaries.
```

Do not assume a middleware name or initializer copied from another Hummingbird release is supported. Keep per-request mutable state in the request context, not shared global variables, and keep blocking storage/process work off event-loop/cooperative executor paths.

## WebSocket

Use the separate `hummingbird-websocket` integration when required. Its upgrade router, connection configuration and handler APIs depend on the supported version; do not assume `router.ws` is universally available. Bound message sizes/queues, define authentication at upgrade and ownership/cancellation for each connection.

## Testing

```swift
import HummingbirdTesting

try await app.test(.router) { client in
    try await client.execute(uri: "/health", method: .get) { response in
        #expect(response.status == .ok)
    }
}
```

Use router tests for handler/middleware behavior on the supported test API; use focused real-server tests only when transport behavior is the change. Test malformed input, auth rejection, body limits and error envelopes. Avoid live secrets or uncontrolled network calls in unit tests.

## Security and lifecycle

- Bind loopback for local bridges unless public exposure is explicitly designed.
- Validate paths and symlink containment; prevent directory traversal.
- Set body/response size budgets and bounded downstream timeouts/retries.
- Propagate cancellation, idempotency and request correlation through clients.
- Keep shutdown, ownership, health and telemetry visible; do not install hidden daemons.
- Return capability-level public responses, not backend/provider or operational details.

## Domain routes

Domain endpoints belong to the project skill, such as **anima-swift** `anima-bridge.md`. Framework patterns stay here. See [openapi-server.md](openapi-server.md) for generated contracts and [opentelemetry.md](opentelemetry.md) for observability.
