import type { Status } from "./pillars"

export type MemoryLayer = {
  n: string
  name: string
  intent: string
  status: Status
  differentiator?: boolean
}

// §3 — the eight layers of memory. Status describes the conservative implementation baseline.
export const MEMORY_LAYERS: MemoryLayer[] = [
  { n: "01", name: "Episodic", intent: "\u201cWe talked Tuesday.\u201d Timed, ordered, compactable capture.", status: "shipped" },
  { n: "02", name: "Semantic", intent: "\u201cChapter 3 has the state machine.\u201d Structure-first recall.", status: "partial" },
  { n: "03", name: "Photographic", intent: "\u201cI\u2019ve seen that diagram.\u201d Vision recall over screenshots.", status: "spec" },
  { n: "04", name: "Integrity", intent: "\u201cCan I trust this memory?\u201d Merkle proofs over memory trees.", status: "partial", differentiator: true },
  { n: "05", name: "Meditation", intent: "Morning reflection that reads the dream journal and sets intention.", status: "partial" },
  { n: "06", name: "Soul", intent: "Presence, mood, relationship depth \u2014 context, not a chatbot.", status: "partial" },
  { n: "07", name: "Awareness", intent: "Speak only when it matters. Silence is a feature.", status: "partial", differentiator: true },
  { n: "08", name: "Dreaming", intent: "Night: Review \u2192 Shadow \u2192 Insight \u2192 Integration.", status: "partial", differentiator: true },
]

// §4 — public roles, not backing-store brands. Only the local hot store is implemented as hot storage.
// Source-of-truth roles describe durability; proposed indexes never become a second authority.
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
    answers: "On-device, append-first capture. Local before any proposed index catches up.",
    isHot: true,
    isSoT: true,
  },
  {
    name: "Cross-device replication",
    style: "specified adapter",
    answers: "A proposed replication boundary, not another implemented hot store. Clients still make one memory.store call.",
  },
  {
    name: "Curated document vault",
    style: "document fallback",
    answers: "Human-readable Markdown and auditable source documents. Indexes must remain rebuildable from durable inputs.",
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
    answers: "Ordered capture is an adapter role behind memory.store, never a separate client-selected authority.",
  },
  {
    name: "Similarity index",
    style: "proposed vector index",
    answers: "Proposed meaning search over curated inputs. Rebuildable, not a source of truth or a client-selected provider.",
    isIndex: true,
  },
  {
    name: "Relationship index",
    style: "proposed graph index",
    answers: "Proposed entity and relation analysis. Similar does not mean related; durable inputs remain authoritative.",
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
  answers: "Target: refinement and follow-up behind memory.recall. Broader coordination is not declared implemented.",
  duties: [
    "The implemented hot-store recall remains the baseline; broader index coordination is proposed.",
    "Clients keep one capability surface rather than choosing backing services.",
    "Cross-turn coordination and materialization must retain provenance and observable readiness.",
  ],
}

// §5 — product flows. Index materialization is a target, not proof of live multi-store fanout.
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
      { id: "dream", label: "Projection", sub: "target" },
    ],
    steps: [
      { from: "client", to: "curtain", label: "memory.store", style: "solid" },
      { from: "curtain", to: "hot", label: "seal and keep", style: "solid" },
      { from: "hot", to: "curtain", label: "id", style: "dashed" },
      { from: "curtain", to: "client", label: "ok", style: "dashed" },
      { from: "curtain", to: "dream", label: "proposed materialization", style: "dashed" },
      { from: "client", to: "curtain", label: "memory.recall", style: "solid" },
      { from: "curtain", to: "hot", label: "recent truth", style: "solid" },
      { from: "curtain", to: "curtain", label: "proposed index coordination", style: "dashed" },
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
      { id: "graph", label: "Relationships", sub: "proposed" },
      { id: "page", label: "Document structure", sub: "proposed" },
      { id: "vec", label: "Similarity", sub: "proposed" },
    ],
    steps: [
      { from: "hot", to: "vault", label: "target materialization", style: "dashed" },
      { from: "vault", to: "graph", label: "relations", style: "dashed" },
      { from: "vault", to: "page", label: "structure", style: "dashed" },
      { from: "vault", to: "vec", label: "meaning indexes", style: "dashed" },
    ],
    note: "Target flow: indexes are rebuildable; sources remain authoritative.",
  },
]

// §10 — conservative product status. Operator telemetry, providers and topology stay private.
export const STATUS_BOARD: { status: Status; heading: string; items: string[] }[] = [
  {
    status: "shipped",
    heading: "Shipped",
    items: [
      "memory.recall / memory.store \u2014 implemented hot-store surface and document fallback",
      "memory.journal / memory.session_dump",
      "project.state.* CRUD",
      "Structured checkpoint and session export primitives",
      "Single-provider LLM proxy surface",
      "Stable capability identifiers",
    ],
  },
  {
    status: "partial",
    heading: "Partial",
    items: [
      "MCP lifecycle primitives; shared deduplication is not shipped",
      "HUD journal and visibility integration",
      "Cross-store memory integration remains incomplete",
    ],
  },
  {
    status: "spec",
    heading: "Specified, not built",
    items: [
      "Full secrets broker contract (slack_proxy / github_proxy)",
      "write.too \u2014 LLM write capability (infer.write is only a deprecated memory.store alias)",
      "MCP consolidate \u2014 one shared host",
      "SkillRegistry product surface",
      "Full multi-provider LLM router",
      "Full lifecycle centralization and typed mutation",
      "Cross-device memory replication",
      "Image-based memory and synthesis runtime",
    ],
  },
]
