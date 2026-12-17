# MCP hub spawn-time secret lease injection

**Status:** implemented in source with focused `HubSecretLeaseInjectionTests`; awaiting macOS CI verification (cloud VM is Linux without Darwin `Security`/`OSLog`).

## Scope

- Additive `secretBindings` schema on `HubServerConfig` (`HubSecretBinding`: `SecretCapabilityID` + `environmentKey`), backwards-compatible with existing ADR-0019 `servers.json` files.
- Strict config validation rejecting invalid POSIX env keys, reserved `EnvironmentAllowKey` targets, collisions with `environment`, duplicate bound keys, and unknown capabilities (including `write.too`).
- `HubSecretLeaseInjector` + `UpstreamSupervisor.ensureRunningAsync()` + `MCPHub.start()` async spawn and respawn paths issuing one-shot `SecretsBroker` leases for `github_proxy` and `slack_proxy` with single-flight coalescing and zero secret caching.
- Explicit opt-in Keychain catalog wiring in `andromeda mcp-hub run` (`--github-token-service`/`--github-token-account`, `--slack-token-service`/`--slack-token-account`, and `ANDROMEDA_*_TOKEN_*` env equivalents); unwired capabilities remain fail-closed deny-all.
- Privacy-safe typed telemetry (`upstream.secret_lease_injected`, `upstream.secret_lease_denied`) and `DiagnosticScrub` redaction for bare GitHub PAT / Slack tokens on stderr.

## Non-goals

- `write.too` capability support.
- Migrating `CuratedToolBroker` onto `SecretsBroker` leases.
- MCP consolidate or non-`shared` placement modes.

## ADR

[ADR-0021](../adr/ADR-0021-mcp-hub-lease-injection.md)
