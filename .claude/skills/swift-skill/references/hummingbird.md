# Hummingbird

Updated: 2026-11-30

Read [upstream Hummingbird](../../swift-canon/references/hummingbird.md) for reusable framework craft. Use the project's supported Hummingbird 2.x pin; this is not a package/toolchain upgrade or compilation claim.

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

The address is a generic development loopback, not a real operational endpoint. A static health example proves no live downstream capability. Keep bind and readiness semantics explicit; never silently expose a local bridge publicly.

## Middleware and WebSocket

Make request correlation, privacy-aware logging, authorization and error-boundary nesting deliberate. Verify middleware names/registration APIs against the resolved package. Keep request state in context, not globals; no blocking I/O on cooperative/event-loop paths.

WebSocket is a separate supported integration; do not assume `router.ws` is universal. Bound messages/queues and define auth-at-upgrade, connection ownership, cancellation and shutdown.

## Testing

```swift
// Match the resolved HummingbirdTesting API.
import HummingbirdTesting
try await app.test(.router) { client in
    try await client.execute(uri: "/health", method: .get) { response in
        #expect(response.status == .ok)
    }
}
```

Use focused router tests for affected handler/middleware contracts; real-server execution only when transport/full-path behavior changed. Include malformed input, auth rejection, limits and typed error envelopes; no live secrets or uncontrolled network.

## Andromeda boundary

- Public responses use stable capabilities, never backend/provider or operational details.
- Call the capability before direct backend fan-out; report an unavailable boundary instead of hiding the gap.
- Authorization precedes privileged effects; validate path/symlink containment and bound bodies, retries and deadlines.
- Keep lifecycle, cancellation, idempotency, health and telemetry visible; no hidden daemons or maintained shell installers.
- Generated OpenAPI code stays generated; handwritten adapters own business mapping. See [upstream OpenAPI law](../../swift-canon/references/openapi-server.md).

Domain routes belong to [domain context](anima-delegation.md); observability applies through [telemetry](opentelemetry.md). A server sketch or build does not establish all six control-plane pillars are shipped.
