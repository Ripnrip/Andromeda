# ADR-0021 — MCP hub spawn-time secret lease injection

- **Status:** Accepted
- **Date:** 2026-12-17
- **Related:** ADR-0019 (MCP hub config schema), ADR-0020 (`SecretsBroker` capability leases), `docs/plans/SHARED-MCP-HUB.md` §2.3 / §3 Phase 3

## Context

ADR-0019 deliberately rejects credential-shaped keys inside `servers.json`'s `environment` map so raw API tokens never land in config files or client environments. ADR-0020 evolved `SecretsBroker` to issue, authorize, and one-shot resolve Keychain-backed leases for the two read/proxy curtain capabilities (`github_proxy`, `slack_proxy`), while leaving MCP hub host-side wiring as a follow-up.

This ADR defines the additive `servers.json` schema extension and the spawn-time lease injection lifecycle in `AndromedaMCPHub` and `andromeda mcp-hub run`.

## Decision

### 1. Additive `secretBindings` schema (`HubServerConfig`)

Each server entry in `~/.andromeda/mcp-hub/servers.json` accepts an optional `secretBindings` array:

```json
{
  "id": "github",
  "packageName": "@modelcontextprotocol/server-github",
  "command": "/usr/local/bin/node",
  "arguments": ["~/.andromeda/mcp-hub/launchers/andromeda-mcpd-github.js"],
  "environment": {},
  "secretBindings": [
    {
      "capability": "github_proxy",
      "environmentKey": "GITHUB_PERSONAL_ACCESS_TOKEN"
    }
  ],
  "placement": "shared",
  "duplicateGroup": "server-github"
}
```

- **Backwards compatibility & migration:** Existing ADR-0019 `servers.json` documents omit `secretBindings` and decode cleanly with `secretBindings = []`. Secret-free configs omit `secretBindings` on encode. No file migration is required.
- **Closed curtain capabilities:** `capability` decodes as `SecretCapabilityID` (`github_proxy`, `slack_proxy`). Unknown capabilities — including `write.too` — fail closed at decode time. Config never holds raw secret bytes or Keychain service/account names.
- **Validation invariants (`MCPHubConfiguration.validated()`):**
  1. `environment` continues to reject all `SecretKeyMarker` credential-shaped keys.
  2. Each `HubSecretBinding.environmentKey` must be a valid POSIX identifier (`[A-Za-z_][A-Za-z0-9_]*`, max 128 bytes).
  3. A binding cannot target a reserved ambient allowlist key (`EnvironmentAllowKey`: `PATH`, `HOME`, `LANG`, `LC_ALL`, `TMPDIR`, `XDG_CACHE_HOME`).
  4. A binding cannot collide with `server.environment` or duplicate another binding's `environmentKey` on the same server.

### 2. Non-caching single-flight spawn injection (`HubSecretLeaseInjector` + `UpstreamSupervisor`)

```mermaid
sequenceDiagram
    autonumber
    participant Hub as MCPHub / UpstreamSupervisor
    participant Inj as HubSecretLeaseInjector
    participant Broker as SecretsBroker (actor)
    participant Host as UpstreamProcessHosting

    Hub->>Hub: Check live pipes, single-flight task, budget/backoff
    Hub->>Inj: resolveEnvironment(server, telemetry)
    loop For each HubSecretBinding
        Inj->>Broker: issueLease(for: capability)
        alt Lease denied
            Inj-->>Hub: failure(leaseDenied) -> abort before launch
        else Lease granted
            Inj->>Broker: resolve(leaseID) [one-shot consume]
            alt Resolve throws or invalid value
                Inj-->>Hub: failure(reason) -> abort before launch
            else Valid secret bytes
                Inj->>Inj: Record in local spawn-only map & emit 🔐 telemetry
            end
        end
    end
    Inj-->>Hub: success(local injectedEnv)
    Hub->>Host: launch(command, args, config.environment + injectedEnv)
    Note over Hub,Host: injectedEnv drops out of scope immediately (zero caching)
```

- **Zero caching:** Resolved secret bytes live only inside the local environment dictionary passed to a single `host.launch(...)` call. Every respawn after `upstreamExited()` mints fresh one-shot leases from `SecretsBroker`, automatically picking up rotated Keychain tokens.
- **Single-flight coalescing:** Concurrent `ensureRunningAsync()` callers coalesce onto one launch task under lock so two arriving shims never double-spawn or double-consume leases.
- **Fail-closed defaults:**
  - `MCPHub` and `UpstreamSupervisor` default to deny-all `SecretsBroker()`. Secret-free servers (`secretBindings.isEmpty`) still spawn without contacting the broker.
  - `andromeda mcp-hub run` wires `MacOSKeychainSecretProvider()` into `SecretsBroker` only for capabilities whose Keychain service + account pair was explicitly configured (`--github-token-service`/`--github-token-account` or `ANDROMEDA_GITHUB_TOKEN_SERVICE`/`ANDROMEDA_GITHUB_TOKEN_ACCOUNT`, and the matching `slack` pair). Unconfigured capabilities stay fail-closed.
  - The synchronous `UpstreamSupervisor.ensureRunning()` path fails closed (`asyncSpawnRequired`) if called on a server with `secretBindings`.
- **Observability & scrubbing:** `HubEvent.secretLeaseInjected` (`🔐`) and `HubEvent.secretLeaseDenied` (`🔒`) record only server ID, curtain capability ID, env var name, or typed `HubSecretLeaseFailureReason` — never secret bytes or Keychain refs. `DiagnosticScrub` additionally scans stderr lines with `SecretLeakDetector` and `github_pat_` so bare tokens printed to stderr are redacted wholesale.

## Operator runbook

### Configure a binding

1. Store the token as a generic-password item in a Keychain visible to the hub
   process. Record its exact service and account names; the provider does not
   normalize either value and never opens authentication UI.
2. Add a `secretBindings` entry to the server as shown above. Put only the
   capability and the upstream's expected environment-variable name in
   `servers.json`; do not put a token or Keychain reference in `environment`.
3. Validate the schema and executable before starting the hub:

   ```console
   andromeda mcp-hub validate --config ~/.andromeda/mcp-hub/servers.json
   ```

   Validation confirms the config shape, binding collisions, and executable.
   It does **not** read Keychain or prove that a secret can be resolved.
4. Start the hub with both parts of each Keychain reference:

   ```console
   andromeda mcp-hub run \
     --config ~/.andromeda/mcp-hub/servers.json \
     --github-token-service andromeda.github \
     --github-token-account token
   ```

   Slack uses `--slack-token-service` and `--slack-token-account`. The
   equivalent reference-only environment variables are
   `ANDROMEDA_GITHUB_TOKEN_SERVICE`, `ANDROMEDA_GITHUB_TOKEN_ACCOUNT`,
   `ANDROMEDA_SLACK_TOKEN_SERVICE`, and `ANDROMEDA_SLACK_TOKEN_ACCOUNT`.
   A missing half of either pair is a configuration error; a completely
   omitted pair leaves that capability deny-all.

For launchd, shell exports are not inherited. Add the reference pair as
arguments or environment variables in the launch-agent plist before installing
it with the typed `install-launch-agent` flow documented in
`ops/com.andromeda.mcp-hub.plist`. These values name Keychain items; they are
not tokens.

### Verify and troubleshoot

`andromeda mcp-hub status` reports socket availability, not Keychain health.
After a bound server spawns, inspect `~/.andromeda/logs/mcp-hub.jsonl` for:

- `upstream.secret_lease_injected`, followed by `upstream.spawned`: the
  capability was resolved and injected into that hosted upstream only.
- `upstream.secret_lease_denied`: the upstream was not launched. Its
  `f_reason` is safe to report:
  - `lease_denied`: the capability was not configured, the Keychain presence
    probe failed, or the lease budget was unavailable.
  - `secret_unavailable`: the provider failed between the presence probe and
    the one-shot resolution.
  - `invalid_secret_value`: a provider returned an empty value or a value
    containing a NUL byte after the lease was granted.
  - `async_spawn_required`: a caller used the synchronous supervisor path for
    a server with bindings.

Check Keychain access as the same login user and session that runs the hub.
Never print the item value while diagnosing. Correct the reference or item,
then retry the spawn (or restart the hub if startup exited) so it mints a fresh
one-shot lease. Rotation is picked up on the next spawn or respawn; it does not
change the environment of an already-running upstream.

## Rollback

Remove `secretBindings` from affected server entries in `servers.json` (or omit the CLI/env Keychain reference options so `SecretsBroker` returns to deny-all). No Keychain items, schemas, or existing secret-free servers are modified.

## Non-goals

- `write.too` capability support (remains omitted per ADR-0020).
- Migrating `CuratedToolBroker` off direct `SecretProviding` onto `SecretsBroker` leases.
- MCP consolidate / `pooled` or `passthrough` placement cutover.
