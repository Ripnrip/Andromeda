# Control Plane — Six Pillars

Andromeda is a local-first Swift control plane for AI agents. It is more than a HUD or a
memory store: it owns six areas and puts all of them behind one set of stable capability IDs.

Status: ✅ shipped · 🚧 partial · 📐 specified, not built. Never report a 🚧 or 📐 item as shipped.

| # | Pillar | What exists | What is missing | Status |
|---|--------|-------------|-----------------|--------|
| 1 | **Memory (Anima)** | `memory.store` / `memory.recall`, durable local capture, Markdown and Qdrant projections, local Memory v1 installed acceptance, egress policy + fanout-disabled + `infer.write` encoding receipts | Real embeddings, graph serving, live CloudKit / cross-device replica activation, knowledge-sync invoke | 🚧 |
| 2 | **MCP host** | `AndromedaMCPHub` runs shared upstream servers over Unix sockets through `andromeda-mcp-shim` | Moving every client off per-terminal servers | 🚧 |
| 3 | **Skills** | `SkillRegistry` scans and reports on skill folders | Invoking skills | 🚧 |
| 4 | **LLM proxy** | Anthropic prompt-cache proxy, see [Autocache](../Documentation/Architecture/AUTOCACHE-SWIFT.md) | Multi-provider routing, `write.too` | 🚧 |
| 5 | **Secrets broker** | Keychain-backed one-shot leases for `github_proxy` and `slack_proxy`, injected when the MCP hub starts a server | `write.too` | 🚧 |
| 6 | **Fleet runtime** | Observes LaunchAgents, health and power leases; typed Swift installers | One source of truth for every job, full typed lifecycle control | 🚧 |

## The capability curtain

A client asks for a stable ID. Andromeda picks the provider, finds the secret and does the
work on its own side.

| Capability ID | Status | What the client never sees |
|---------------|--------|----------------------------|
| `memory.recall`, `memory.store` | ✅ | Store paths, index brands, projection retries |
| `memory.journal`, `memory.session_dump` | ✅ | They are `memory.store` with a different write kind |
| `project.state.list` / `get` / `create` / `update` | ✅ | Which tracker holds the project |
| `github_proxy`, `slack_proxy` | 🚧 | Tokens and Keychain references |
| `write.too` | 📐 | Provider, model and API key |

`infer.write` is a deprecated name for `memory.store`. It has never meant LLM inference, so
do not offer it to new clients.

## Rules

- Client menus show capability IDs only, never provider, tracker or store brands.
- Raw secrets never enter a client's config or environment. The hub passes a leased secret
  only to the upstream server process it starts.
- Records are stored durably before anything is projected or indexed. A failed index never
  invalidates the original record.
- Visibility defaults to `private`. `private` and `internal` records do not leave the machine.
- Installing, signing and deploying LaunchAgents is done in Swift, not shell scripts.
- Background work always has a visible status, an owner and a way to stop it.

## Read next

- [Memory architecture](MEMORY-ARCHITECTURE.md)
- [Data contracts](DATA-CONTRACTS.md)
- [Control routes](CONTROL-PLANE-ROUTES.md) and [HUD app control](APP-CONTROL-HUD.md)
- [Setup and doctor](SETUP-DOCTOR.md)
- [Decision records](adr/)
