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
    tagline: "Graph-native memory fabric",
    description:
      "Append-first into a local hot store; curated vault + rebuildable indexes behind the curtain. Clients call memory.store and memory.recall. Provenance stays; index failure never erases the source.",
    capabilities: ["memory.recall", "memory.store", "memory.journal", "project.state.*"],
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
      "Registry, health monitoring, and subprocess containment bend the tool surface back into view. A single supervised MCP host replacing per-terminal sprawl is the target; shared consolidation is not complete.",
    capabilities: ["mcp.registry", "mcp.scan", "mcp.health"],
  },
  {
    index: 3,
    key: "skills",
    name: "Skills",
    short: "Registry",
    icon: Boxes,
    status: "spec",
    tagline: "A home for agent skills",
    description:
      "One registry surface for skill discovery and invocation is specified, not complete. Downloadable lessons are resources, not proof that agents can invoke skills through this pillar.",
    capabilities: ["skill.list", "skill.invoke"],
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
      "Clients ask for capabilities, never provider brands. The implemented single-provider proxy supports prompt caching and usage analytics; broader routing remains incomplete.",
    capabilities: ["write.too", "route.capability", "usage.metrics"],
  },
  {
    index: 5,
    key: "secrets",
    name: "Secrets Broker",
    short: "Vault",
    icon: KeyRound,
    status: "spec",
    tagline: "Keys never touch client env",
    description:
      "The target: stable proxy IDs resolve to Keychain-backed secrets server-side, with credentials injected at call time rather than into client environments. The full broker contract is not declared shipped.",
    capabilities: ["slack_proxy", "github_proxy", "write.too"],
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
      "LaunchAgents, plists, and runtime state become first-class entities with a health pulse and telemetry. Observation is partial; full centralization and typed Swift mutation remain incomplete.",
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
    hides: "Hot-store recall and document fallback; broader indexing remains incomplete",
    neverSees: "Store paths, index brands",
  },
  {
    id: "memory.store",
    hides: "Append-first capture; later document materialization is a target",
    neverSees: "Write path internals, materialization schedule",
  },

  {
    id: "project.state.*",
    hides: "Project-state routing and operator adapters",
    neverSees: "Tracker brand names in menus",
  },
  {
    id: "slack_proxy",
    hides: "Specified broker mediation with server-owned credentials",
    neverSees: "Raw credentials or client environment values",
  },
  {
    id: "github_proxy",
    hides: "Specified broker mediation with server-owned credentials",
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
