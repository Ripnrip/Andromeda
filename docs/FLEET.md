# Fleet — Multi-Brain Hosts

Who runs what, at the level the product needs. This page is a sanitized projection:
hosts are named by role, and network, account and device details stay in the private
workspace docs (see [PUBLIC-REPO-RULES.md](PUBLIC-REPO-RULES.md)).
Ops detail: [RUNBOOK.md](RUNBOOK.md).

## Topology

```text
Studio (hub; canonical vault)
  ├─ habitat VM   Hermes state.db ingest (read-only)
  ├─ Fleet Node   <NODE>; Pi Fleet services
  └─ Book         laptop satellite; expected offline while travelling/asleep
Mini: isolated lane, not a hive satellite by default.
```

Host identity, transport, service role and availability policy are separate concerns.
An unreachable satellite is not proof that a host is down.

## Role matrix

| Capability | Studio (hub) | Book (satellite) | Fleet Node (<NODE>) |
|------------|--------------|------------------|---------------------|
| `run-nightly.sh` | documented 02:30 | documented 03:00; installed laptop job unverified | N/A (Swift services) |
| `healthcheck` + Telegram | documented hourly | documented hourly while running; installed laptop job unverified | systemd + HTTP /health endpoints |
| claude-mem capture | ✅ + worker LaunchAgent | ✅ (worker optional; CAPTURE_BROKEN flag seen historically) | N/A |
| Local Hermes extract | ✅ | ✅ if `~/.hermes` present | N/A |
| Multica extract | ✅ `:5442` | only if Multica local | N/A |
| habitat Hermes SSH | ✅ | optional | N/A |
| LadybugDB + index-server | ✅ | ❌ → health `n/a` | N/A |
| Letta + shim + bridge | ✅ | ❌ → health `n/a` | N/A |
| Qdrant knowledge-sync | ✅ `:6333` | usually ❌ | N/A |
| Weekly retro LaunchAgent | ✅ Mon 08:00 | ❌ | N/A |
| `brain` CLI | ✅ | after chezmoi alias sync + hub reachability | N/A |
| Pi Fleet MCP | via curtain | via curtain | ✅ port <PORT> |
| Pi Fleet Doorway | via curtain | via curtain | ✅ port <PORT> |
| Vault Sync Relay | via curtain | via curtain | ✅ port <PORT> |

## Full machine matrix

| Machine | Fleet role | Stores / flows | Current caveat |
|---------|------------|----------------|----------------|
| Studio | Phase-2 hub | canonical SecondBrain deposit, SwiftData hot store, `state.db`, Letta/Postgres, Ladybug, Qdrant, Multica | hub services are Python/native services, not a shipped all-Swift runtime |
| Book | Phase-1 laptop satellite; opportunistic | documented local vault mirror, nightly + health + Telegram | expected offline is not a hub incident; installed jobs remain unverified while unreachable |
| Mac Mini | isolated lane | its own local state only | **not** a hive satellite unless explicitly promoted |
| habitat VM | Hermes source | `~/.hermes/state.db` via read-only SSH extractor | tunnel can degrade without stopping Studio-local sources |
| iPhone | MinIO/Obsidian sync client | curated file sync/consumption | not CloudKit-shipped proof or a hub |
| iMac | aspirational CloudKit satellite | none declared live | planned only |
| Fleet Node (`<NODE>`) | Pi Fleet edge node (<ARCH>) | <SVC1> (MCP), <SVC2> (command log), <SVC3> (vault sync) | <ARCH> Swift 6.1; systemd services; deployed via AndromedaInstall (BIN-101) |

## Availability policy

- **Book** is a mobile laptop. Offline, asleep or travelling is expected absence, not hub RED. Keep `last_success` and data age visible; stale contributions are not fresh health.
- `role=satellite` exempts hub-only Letta/Ladybug checks, **not** capture freshness, dead-man age or anomaly alerts in the satellite's own health script. Do not disable stale/failure checks to simulate offline tolerance.
- **Laptop scheduling:** `StartCalendarInterval` can coalesce missed sleep-time runs at wake; `StartInterval` does not replay missed sleep firings. Login catch-up and multi-day backfill are not implemented guarantees.

## Fleet Node — systemd service policy (Example: <NODE>)

Fleet nodes running Debian/ARM64 use **systemd** (not launchd).
Deployed via AndromedaInstall Swift CLI (BIN-101), not bash scripts.

| Unit | Port | Description | Data Path |
|------|------|-------------|-----------|
| `<NODE>-mcp.service` | <PORT> | MCP server | `/var/lib/<NODE>/mcp` |
| `<NODE>-doorway.service` | <PORT> | Command log gateway | `/var/lib/<NODE>/doorway` |
| `<NODE>-vault-sync.service` | <PORT> | Vault sync relay | `/var/lib/<NODE>/vault`, `/var/lib/<NODE>/vault-sync-state` |

**Environment files:** `/etc/<NODE>/{mcp,doorway,vault-sync}.env`
**Logs:** `journalctl -u <NODE>-*` (structured JSON via swift-log)
**Health:** `curl http://localhost:<port>/health` — all return 200 OK with JSON

**Security hardening applied:**
- `NoNewPrivileges=yes`
- `PrivateTmp=yes`
- `ProtectSystem=strict`
- `ProtectHome=yes`
- `ReadWritePaths` limited to service data directories
- `CapabilityBoundingSet=CAP_NET_BIND_SERVICE`
- Run as `<NODE>` user (UID 1000)

## LaunchAgent install policy

| Plist | Studio | Book |
|-------|--------|------|
| `com.multibrain.nightly` | install (02:30) | install (remap HOME, **03:00**) |
| `com.multibrain.health` | install | install (remap HOME) |
| `com.multibrain.claude-mem-worker` | install | optional |
| `com.multibrain.letta*` | install | **do not** |
| `com.multibrain.index-server` | install | **do not** |
| `com.multibrain.retro` | install | **do not** |
| `com.multibrain.dreamcatcher` | install (`--no-llm`) | optional / **do not** by default |

Repo `ops/*.plist` bake Studio absolute paths (`/Users/<user>/...`). Always rewrite `HOME` + script paths for other users.

## Config expectations

**Studio (hub)** sets: `vault_dir`, `staging_dir`, `state_db`, `claude_mem_db`, `synthesis_backend=zai` (or omit — defaults to z.ai → `--no-llm`), `graphify_nightly`, Telegram keys, optional `"role": "hub"`.

**No OpenRouter on Studio nightly (locked 2026-07-15).** Hub `run-nightly.sh` ignores `synthesis_backend=openrouter` if Ladybug + Letta runtime are present. Dreamcatcher LaunchAgent forces `--no-llm`. Letta's conversational path may still reference OpenRouter in runtime env — rotate keys as a **human Linear-only** task (never commit secrets).

**Book (satellite)** may set `synthesis_backend=openrouter` only as an explicit opt-in (historically hit HTTP 402). Prefer `zai` or `no-llm`. Add `vault_dir` pointing at Book's `~/Developer/SecondBrain/07-Sessions` so consolidate and git steps agree. Auto-detect marks Book as `satellite` when no `.lbug` / Letta runtime is present.

## Fleet Node Config Expectations (Example: <NODE>)

Fleet node services configured via `/etc/<NODE>/*.env` (deployed by AndromedaInstall):

```bash
# /etc/<NODE>/mcp.env
SWIFT_MCP_PORT=<PORT>
VAULT_RELAY_URL=http://localhost:<VAULT_SYNC_PORT>

# /etc/<NODE>/doorway.env
GYMPI_DOORWAY_PORT=<PORT>
GYMPI_DOORWAY_DATA=/var/lib/<NODE>/doorway

# /etc/<NODE>/vault-sync.env
ANIMA_VAULT_ROOT=/var/lib/<NODE>/vault
ANIMA_VAULT_SYNC_STATE=/var/lib/<NODE>/vault-sync-state
ANIMA_VAULT_SYNC_PORT=<PORT>
```

No secrets in env files — all capability resolution via Andromeda curtain.

## Known satellite issues (2026-07-14; re-verify live)

- Book nightly recently hit **OpenRouter HTTP 402** → fell back to `--no-llm` templates; health went RED and Telegram fired. Prefer killing OpenRouter on satellites too when possible.
- Book repo tip can lag Studio; pull before expecting new hub-only scripts.
- Book `ops/` templates still look like Studio — trust installed LaunchAgents under `~/Library/LaunchAgents/`, not the raw templates.

## Mini

Mac Mini stays in an **isolated lane**. Do not install the hive nightly, Letta,
Ladybug, or Qdrant there by default. Any future promotion requires an explicit
operator decision and a fresh inventory. Horizon-4 "Docker Hermes on mini" is
outdated; habitat SSH remains the documented Hermes feeder.