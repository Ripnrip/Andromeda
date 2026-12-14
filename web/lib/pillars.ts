import {
  Brain,
  Server,
  Boxes,
  Waypoints,
  KeyRound,
  Radar,
  type LucideIcon,
} from "lucide-react"

export type Status = "shipped" | "partial" | "spec"

export const STATUS_LABEL: Record<Status, string> = {
  shipped: "Shipped",
  partial: "Partial",
  spec: "Specified",
}

export const STATUS_GLYPH: Record<Status, string> = {
  shipped: "●",
  partial: "◐",
  spec: "○",
}

export type Pillar = {
  index: number
  key: string
  name: string
  short: string
  icon: LucideIcon
  status: Status
  tagline: string
  description: string
  capabilities: string[]
}

export const PILLARS: Pillar[] = [
  {
    index: 1,
    key: "memory",
    name: "Memory",
    short: "Anima",
    icon: Brain,
    status: "partial",
    tagline: "Event-sourced memory fabric",
    description:
      "Append-first capture into SQLite + JSONL (AndromedaMemory) and SwiftData (MemoryKit), with async Markdown and Qdrant projections behind a durable retry queue. Clients call memory.store and memory.recall; Ladybug graph serve and real embeddings remain in progress.",
    capabilities: ["memory.store", "memory.recall", "memory.ingress", "memory-chain.prove"],
  },
  {
    index: 2,
    key: "mcp",
    name: "MCP Host",
    short: "Consolidate",
    icon: Server,
    status: "partial",
    tagline: "One supervised tool surface",
    description:
      "AndromedaMCPHub multiplexes upstream servers over Unix sockets with UpstreamSupervisor and andromeda-mcp-shim, alongside bearer-authenticated shared memory MCP endpoints. Full per-terminal cutover and hub secret injection remain in progress.",
    capabilities: ["mcp.hub", "mcp.shim", "mcp.health"],
  },
  {
    index: 3,
    key: "skills",
    name: "Skills",
    short: "Registry",
    icon: Boxes,
    status: "partial",
    tagline: "A home for agent skills",
    description:
      "Observe-only SkillRegistry in MemoryKit scans skill directories with typed failure reporting (checkpoint, knowledge-sync, close, graphify). Invocation, fan-out, and HUD/CLI skill.list wiring are not yet built.",
    capabilities: ["skill.scan", "skill.list", "skill.invoke"],
  },
  {
    index: 4,
    key: "llm",
    name: "LLM Proxy",
    short: "Router",
    icon: Waypoints,
    status: "partial",
    tagline: "Capabilities in, providers out",
    description:
      "Clients ask for capabilities, never provider brands. AndromedaGateway + AndromedaAutoCache ship a single-provider Anthropic prompt-cache proxy (/v1/messages, /metrics, /savings); multi-provider routing and write.too remain specified.",
    capabilities: ["write.too", "route.capability", "usage.metrics"],
  },
  {
    index: 5,
    key: "secrets",
    name: "Secrets Broker",
    short: "Vault",
    icon: KeyRound,
    status: "partial",
    tagline: "Keys never touch client env",
    description:
      "Keychain-backed SecretsBroker capability leases (issue, authorize, one-shot resolve) are shipped for github_proxy and slack_proxy with fail-closed defaults and privacy-safe logging. MCP hub secret injection and write.too remain unbuilt.",
    capabilities: ["github_proxy", "slack_proxy", "write.too"],
  },
  {
    index: 6,
    key: "fleet",
    name: "Fleet Runtime",
    short: "Observe",
    icon: Radar,
    status: "partial",
    tagline: "Every daemon on the record",
    description:
      "LaunchEntityRegistry, AndromedaHostOps, AndromedaPowerKit, and FleetCommands observe LaunchAgents, plists, and power leases with a health pulse. Full lifecycle centralization and typed mutation remain incomplete.",
    capabilities: ["fleet.roster", "fleet.health", "fleet.telemetry"],
  },
]

export type CurtainRow = {
  id: string
  hides: string
  neverSees: string
}

export const CURTAIN: CurtainRow[] = [
  {
    id: "memory.recall",
    hides: "SQLite/SwiftData hot-store recall, document fallback, and partial semantic indexing",
    neverSees: "Store paths, index brands",
  },
  {
    id: "memory.store",
    hides: "Append-first capture + async MarkdownVault and Qdrant projections via DurableRetryQueue",
    neverSees: "Write path internals, projection retry schedule",
  },
  {
    id: "memory.ingress",
    hides: "Bearer-authenticated Letta core-memory ingress routed into the shared runtime",
    neverSees: "Backing store credentials or internal sink wiring",
  },
  {
    id: "slack_proxy",
    hides: "Keychain-backed SecretsBroker leases + read-only CuratedToolBroker mediation (MCP hub injection pending)",
    neverSees: "Raw credentials or client environment values",
  },
  {
    id: "github_proxy",
    hides: "Keychain-backed SecretsBroker leases + read-only CuratedToolBroker mediation (MCP hub injection pending)",
    neverSees: "Raw credentials or authentication dumps",
  },
  {
    id: "write.too",
    hides:
      "Specified, not built. The target is capability-routed inference with server-owned provider selection, format validation, health checks and observable failures",
    neverSees: "Provider or model identities, API keys, raw transport errors",
  },
]

export const MISSION_LOOP = [
  { stage: "Observe", detail: "Capture events, outcomes, tool calls, and decisions." },
  { stage: "Evolve", detail: "Evaluate outcomes; improve prompts, skills, routing." },
  { stage: "Execute", detail: "Dispatch controlled work to agents, tools, providers." },
  { stage: "Internalize", detail: "Convert outcomes into durable graph knowledge." },
]
