import type { Status } from "./pillars"

export type MemoryLayer = {
  n: string
  name: string
  intent: string
  status: Status
  differentiator?: boolean
}

// Shipped record kinds in Sources/AndromedaMemory/MemoryModels.swift (`MemoryKind`).
export const MEMORY_RECORD_KINDS = [
  "decision",
  "discovery",
  "workflow",
  "issue",
  "checkpoint",
  "note",
] as const

// Audited memory capabilities & roadmap layers against main (Dec 2026).
// Integrity is intentionally excluded here — it is a cross-cutting property, not a memory kind.
export const MEMORY_LAYERS: MemoryLayer[] = [
  {
    n: "01",
    name: "Episodic",
    intent: "\u201cWe talked Tuesday.\u201d Append-first capture in SQLite + JSONL (AndromedaMemory) and SwiftData (MemoryKit) over HTTP and MCP.",
    status: "shipped",
  },
  {
    n: "02",
    name: "Semantic & Graph",
    intent: "QdrantProjection (hash bag-of-words embeddings today) and RetrievalService fallback; Ladybug graph /nodes & /edges live serve pending.",
    status: "partial",
  },
  {
    n: "03",
    name: "Consolidation / Dreaming",
    intent: "Cold-path MarkdownVaultProjection / ObsidianMaterializer with DurableRetryQueue and nightly consolidate.py observation; multi-stage synthesis not yet in Swift.",
    status: "partial",
    differentiator: true,
  },
  {
    n: "04",
    name: "Photographic",
    intent: "\u201cI\u2019ve seen that diagram.\u201d Vision recall over screenshots \u2014 specified, not built.",
    status: "spec",
  },
  {
    n: "05",
    name: "Meditation",
    intent: "Morning reflection over consolidated notes \u2014 design concept only, no runtime implementation.",
    status: "spec",
  },
  {
    n: "06",
    name: "Soul",
    intent: "Presence, mood, and relationship context \u2014 design concept only, no runtime implementation.",
    status: "spec",
  },
  {
    n: "07",
    name: "Awareness",
    intent: "Speak only when it matters; silence-first gating \u2014 design concept only, no runtime implementation.",
    status: "spec",
    differentiator: true,
  },
]

export const INTEGRITY_NOTE = {
  heading: "Integrity (verification property, not a memory kind)",
  body: "AndromedaMemory stamps per-record checksums in SQLite and MemoryKit's CaptureService supports an optional AnimaSeal hash-chain ledger. MerkleTree exists in MemoryKit/Crypto with unit tests, but is not wired into any production capture or recall path.",
}

// §4 — public roles, not backing-store brands.
// Source-of-truth roles describe durability; rebuildable indexes never become a second authority.
export type Store = {
  name: string
  style: string
  answers: string
  isHot?: boolean
  isSoT?: boolean
  isIndex?: boolean
}

export const STORES: Store[] = [
  {
    name: "Local hot store",
    style: "implemented episodic",
    answers: "SQLite + JSONL event journal (AndromedaMemory) and SwiftData (MemoryKit). Append-first local capture before projections catch up.",
    isHot: true,
    isSoT: true,
  },
  {
    name: "Cross-device replication",
    style: "prototype / unwired",
    answers: "CloudKitSyncEngine exists as a MemoryKit prototype, not wired into the live runtime. Clients still make one memory.store call.",
  },
  {
    name: "Curated document vault",
    style: "implemented projection",
    answers: "Human-readable Markdown via MarkdownVaultProjection and ObsidianMaterializer behind DurableRetryQueue. Indexes remain rebuildable from durable inputs.",
    isSoT: true,
  },
  {
    name: "Session context",
    style: "document",
    answers: "Compact facts and pointers for session context. The client asks for memory, not a backing file format.",
  },
  {
    name: "Capture adapter",
    style: "ordered input",
    answers: "Ordered capture (including bearer-authenticated MCP memory.store and memory.ingress) behind one curtain, never a separate client-selected authority.",
  },
  {
    name: "Similarity index",
    style: "partial vector projection",
    answers: "QdrantProjection and QdrantIndexer are wired (using hash bag-of-words embeddings today). Rebuildable, never a source of truth.",
    isIndex: true,
  },
  {
    name: "Relationship index",
    style: "health probe only",
    answers: "LadybugHTTPHealthProbe records honest pending state; live /nodes and /edges upsert/query serve is still pending.",
    isIndex: true,
  },
  {
    name: "Combined query index",
    style: "proposed query adapter",
    answers: "A proposed graph-and-similarity query role. Its implementation and routing belong behind the capability curtain.",
    isIndex: true,
  },
  {
    name: "Document structure index",
    style: "proposed reasoning tree",
    answers: "Proposed structure and table-of-contents navigation over long documents, with provenance rather than only similarity.",
    isIndex: true,
  },
]

// A public coordination role, not a declaration that a backing service or multi-store fanout is shipped.
export type Librarian = {
  name: string
  style: string
  role: string
  answers: string
  duties: string[]
}

export const LIBRARIAN: Librarian = {
  name: "Recall coordinator",
  style: "specified coordination",
  role: "The recall boundary",
  answers: "Target: refinement and follow-up behind memory.recall. Broader multi-index coordination is not declared shipped.",
  duties: [
    "Hot-store recall (SQLite / SwiftData) with vault and semantic fallback is the current baseline; full graph+vector routing is still in progress.",
    "Clients keep one capability surface rather than choosing backing services.",
    "Cross-turn coordination and projections must retain provenance and observable readiness.",
  ],
}

// §5 — product flows.
export type SeqParticipant = { id: string; label: string; sub?: string }
export type SeqStep = {
  from: string
  to: string
  label: string
  style?: "solid" | "dashed"
}
export type SeqDiagram = {
  id: string
  title: string
  subtitle: string
  participants: SeqParticipant[]
  steps: SeqStep[]
  note?: string
}

export const SEQUENCES: SeqDiagram[] = [
  {
    id: "curtain",
    title: "One write. One recall.",
    subtitle: "The curtain owns implementation selection.",
    participants: [
      { id: "client", label: "Client" },
      { id: "curtain", label: "Andromeda", sub: "curtain" },
      { id: "hot", label: "Hot memory" },
      { id: "dream", label: "Projections", sub: "retry queue" },
    ],
    steps: [
      { from: "client", to: "curtain", label: "memory.store", style: "solid" },
      { from: "curtain", to: "hot", label: "append + checksum", style: "solid" },
      { from: "hot", to: "curtain", label: "id", style: "dashed" },
      { from: "curtain", to: "client", label: "ok", style: "dashed" },
      { from: "curtain", to: "dream", label: "async vault + Qdrant", style: "dashed" },
      { from: "client", to: "curtain", label: "memory.recall", style: "solid" },
      { from: "curtain", to: "hot", label: "recent truth", style: "solid" },
      { from: "curtain", to: "curtain", label: "fallback + partial semantic", style: "dashed" },
      { from: "curtain", to: "client", label: "what matters \u00b7 provenance kept", style: "dashed" },
    ],
  },
  {
    id: "vault",
    title: "Indexes may fail.",
    subtitle: "Sources must not vanish.",
    participants: [
      { id: "hot", label: "Hot episodic" },
      { id: "vault", label: "Curated vault" },
      { id: "vec", label: "Similarity", sub: "partial" },
      { id: "graph", label: "Relationships", sub: "pending" },
      { id: "page", label: "Structure", sub: "proposed" },
    ],
    steps: [
      { from: "hot", to: "vault", label: "MarkdownVaultProjection", style: "solid" },
      { from: "hot", to: "vec", label: "QdrantProjection", style: "dashed" },
      { from: "vault", to: "graph", label: "Ladybug /nodes & /edges", style: "dashed" },
      { from: "vault", to: "page", label: "structure index", style: "dashed" },
    ],
    note: "Indexes are rebuildable; SQLite/JSONL hot records and durable Markdown sources remain authoritative.",
  },
]

// §10 — conservative product status audited against main (Dec 2026).
export const STATUS_BOARD: { status: Status; heading: string; items: string[] }[] = [
  {
    status: "shipped",
    heading: "Shipped",
    items: [
      "memory.store / memory.recall / memory.ingress over HTTP and bearer-authenticated MCP",
      "SQLite operational store + JSONL event journal (AndromedaMemory) and SwiftData hot store (MemoryKit)",
      "ProjectionRuntime with MarkdownVaultProjection, QdrantProjection, and DurableRetryQueue",
      "MemoryChainProofRunner (andromeda memory-chain prove) for agent-to-agent verification",
      "Keychain-backed SecretsBroker capability leases (github_proxy, slack_proxy) with fail-closed default",
      "Single-provider Anthropic Autocache LLM proxy (AndromedaGateway / AndromedaAutoCache)",
    ],
  },
  {
    status: "partial",
    heading: "Partial",
    items: [
      "MCP Hub (AndromedaMCPHub + andromeda-mcp-shim) multiplexing; full cutover and hub secret injection pending",
      "SkillRegistry observe-only disk scan in MemoryKit; skill.invoke and HUD/CLI wiring not built",
      "Semantic & graph indexing: Qdrant uses hash bag-of-words embeddings; Ladybug /nodes & /edges live serve pending",
      "Fleet runtime (LaunchEntityRegistry, AndromedaHostOps, AndromedaPowerKit); full centralization incomplete",
      "Integrity primitives: record checksums and optional AnimaSeal chain exist; MerkleTree is unit-tested only and unwired",
    ],
  },
  {
    status: "spec",
    heading: "Specified, not built",
    items: [
      "write.too \u2014 capability-routed LLM inference surface",
      "Multi-provider LLM router (gateway is Anthropic-only today)",
      "skill.invoke and /knowledge-sync fan-out",
      "Photographic / vision memory over screenshots",
      "Meditation, Soul, and Awareness layers (design concepts only \u2014 no runtime code)",
      "Cross-device memory replication (CloudKit sync engine is an unwired prototype)",
    ],
  },
]
