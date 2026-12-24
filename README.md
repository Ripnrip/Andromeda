# Andromeda

> A macOS-first, Swift-native control plane for AI agents: shared memory, tools, secrets and background jobs in one place you can see.

![Andromeda orbital command center](Documentation/Assets/banner-reveal.svg)

Running several AI agents usually means scattered scripts, hidden background jobs, API keys in
every config file, and lessons that vanish when a session ends. Andromeda puts one local
control plane in front of all of it. Agents ask for a capability such as `memory.recall`, and
Andromeda handles the store, the provider and the secret behind it.

## What it covers

| Pillar | What works today |
|--------|------------------|
| **Memory** | Store and recall over HTTP and MCP, with Markdown and Qdrant copies |
| **MCP host** | A shared hub, so terminals can reuse tool servers instead of starting their own |
| **Skills** | A registry that scans the skills your agents use |
| **LLM proxy** | An Anthropic proxy that adds prompt caching and reports the savings |
| **Secrets** | Keychain-backed, one-shot leases for GitHub and Slack |
| **Fleet** | Visibility into LaunchAgents, health and power use |

Every pillar is still partial. The [control plane page](docs/ANDROMEDA-CONTROL-PLANE.md) lists
what is missing from each.

## Quick start

You need macOS 14 or later and Swift 6.1.

```console
swift build
swift test
swift run andromeda status
```

To try the LLM proxy:

```console
ANTHROPIC_API_KEY=sk-ant-... swift run andromeda serve --port 8080
```

Then point an Anthropic client at `http://127.0.0.1:8080`. Responses carry headers such as
`X-Autocache-Injected` and `X-Autocache-Cache-Ratio`.

## Documentation

| Start here | |
|---|---|
| [Control plane](docs/ANDROMEDA-CONTROL-PLANE.md) | The six pillars, capability IDs and current status |
| [Memory architecture](docs/MEMORY-ARCHITECTURE.md) | How memories are stored, projected and recalled |
| [Setup and doctor](docs/SETUP-DOCTOR.md) | Configure a host and check its health |
| [Autocache](Documentation/Architecture/AUTOCACHE-SWIFT.md) | The LLM proxy: endpoints, headers and strategies |

| Reference | |
|---|---|
| [Control routes](docs/CONTROL-PLANE-ROUTES.md) · [HUD app control](docs/APP-CONTROL-HUD.md) | Local HTTP control surfaces |
| [Data contracts](docs/DATA-CONTRACTS.md) | Schemas the code relies on |
| [Design system](DESIGN.md) · [SwiftUI guide](docs/SWIFT-UI-DESIGN-RESOURCE.md) | Tokens and interface rules |
| [Decision records](docs/adr/) | Why things are built this way |
| [Charter](ANDROMEDA-CHARTER.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) | Principles, direction and history |

Contributing with an agent? Read [AGENTS.md](AGENTS.md) and the
[public-repo rules](docs/PUBLIC-REPO-RULES.md) first.

## License

See [LICENSE](LICENSE).
