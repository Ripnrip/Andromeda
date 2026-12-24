# Data Contracts

The schemas the memory code agrees on. Source files and tests cite these sections by
number, so the numbers stay fixed even where earlier sections have been removed.

## 6. Deposit: session-learning note (`07-Sessions/YYYY-MM-DD--<project>--<agent>.md`)

```yaml
---
type: session-learning
created: 2026-07-01
date: 2026-07-01
agent: claude-code            # claude-code | codex | hermes | hermes-vm | multica
agent_session: <memory_session_id>
platform_source: claude
project: <name>
observation_types: [discovery, feature, bugfix]
concepts: [gotcha, pattern]
source: claude-mem
visibility: private              # optional during migration; missing means private
content_hash: sha256:...         # optional deterministic join/dedup key
community: null                # graphify fills on --update
tags: [session/claude-code, project/<name>, insight/discovery, community/<label>]
confidence: synthesized        # synthesized | verbatim
---
```
Body sections (fixed order): `## Key Insights` (each `[[wikilink]]`), `## What Changed`, `## Problem → Solution`, `## Files Touched`, `## Connections`, then an attribution footer.

**Tags use bare frontmatter form** (no `#`) to match Obsidian-native behavior and the newest real note; axes: `session/<agent>`, `project/<name>`, `insight/<obs-type>`, `concept/<concept>`, `community/<label>`.

`visibility` and `content_hash` are optional for backward-compatible materialized
notes. Readers MUST treat missing/unknown visibility as `private`; cloak, secret,
credential, token, password, or key markers force `internal`. Python writers do not
yet enforce this field consistently, so local success is not proof of safe egress.

## 9. `~/.multibrain/health.json` (health monitor output; UI + alert input)

`ok` may be `true` | `false` | `null`. When `status: "n/a"`, the check is intentionally skipped (Phase-1 satellite or feature gated) and does **not** contribute red.

```json
{
  "status": "green",
  "checked_at": "2026-07-14T06:00:00Z",
  "last_success": "2026-07-14T02:34:10Z",
  "checks": {
    "capture_fresh":   {"ok": true,  "detail": "412 obs in last 24h"},
    "sources":         {"ok": true,  "detail": "claude-mem reachable"},
    "notes_written":   {"ok": true,  "detail": "6 notes stamped 2026-07-14"},
    "graph_colored":   {"ok": true,  "detail": "20 colorGroups in graph.json"},
    "ladybug_query":   {"ok": true,  "detail": "HTTP 200 from http://127.0.0.1:8286/health"},
    "letta_api":       {"ok": true,  "detail": "HTTP 200 from http://127.0.0.1:8283/v1/health"},
    "git_committed":   {"ok": true,  "detail": "vault clean & committed"},
    "anomaly":         {"ok": true,  "detail": "counts within 7d baseline"},
    "dead_man":        {"ok": true,  "detail": "last success 3h ago"}
  },
  "baselines": {"notes_7d_avg": 5.4, "obs_7d_avg": 380}
}
```

Satellite example: `ladybug_query` / `letta_api` → `{"ok": null, "status": "n/a", "detail": "n/a (satellite — no … hub)"}`.

## 10. Letta tool signatures (custom tools)

```
read_sources(date: str) -> Digest           
write_vault_note(note: SessionNote) -> path   # §6/§7, via claude-obsidian transport
graphify_update() -> {colorGroups: int, communities: int}
index_ladybug() -> {nodes: int, vectors: int}
query_graph(q: str) -> [GraphHit]             # graphify MCP
vector_search(q: str, k: int) -> [Hit]        # LadybugDB HNSW
generate_daily_brief(date: str) -> path       # §8
generate_weekly_retro(week: str) -> path      # §8
```

## 12. Anima Hot Capture Store (SwiftData)

The implemented local hot storage of record for episodic capture is SwiftData at
`~/.multibrain/anima-hot.store`. Realm is not implemented. Capture is transactional
and returns before downstream projection.

### SwiftData Schema

```swift
@Model
final class AnimaEpisodicRecord: Sendable {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var contentHash: String // Primary join key derived from narrative
    var createdAt: Date
    var project: String
    var agent: String
    var narrative: String
    var visibility: String // public | friends | private | internal
    var provenance: String // source metadata
    var tags: [String]
    var materializedPath: String? // Nullable, populated on projection to Obsidian

    init(id: UUID = UUID(), contentHash: String, createdAt: Date = Date(), project: String, agent: String, narrative: String, visibility: String = "private", provenance: String, tags: [String] = [], materializedPath: String? = nil) {
        self.id = id
        self.contentHash = contentHash
        self.createdAt = createdAt
        self.project = project
        self.agent = agent
        self.narrative = narrative
        self.visibility = visibility
        self.provenance = provenance
        self.tags = tags
        self.materializedPath = materializedPath
    }
}
```

- **Execution Constraint:** `store_memory` MUST execute its transaction and seal (Merkle proof) against this hot store and return immediately. It MUST NOT block on materialization (Obsidian write) or vector index updates (Qdrant/Ladybug).

## 13. Index Upsert Contract (Qdrant & LadybugDB)

Qdrant and LadybugDB are derived, rebuildable caches, NOT databases of record. All upserts are best-effort, async-at-materialization, and idempotent.

### Idempotency Key
To avoid duplicate vectors, the vector point ID MUST be a deterministic UUID derived from the record's `content_hash` (e.g. truncated SHA-256 mapped to UUID format, or UUIDv5 using a custom namespace).

### Thin Payload Schema
Do not store heavy raw text bodies inside vector indexes. Store only the metadata required for filtering and the join pointer back to the source of truth.

```json
{
  "point_id": "deterministic-uuid-from-content-hash",
  "vector": [0.15, -0.22, 0.94, "... 384 dimensions"],
  "payload": {
    "content_hash": "sha256:...",
    "visibility": "public | friends | private | internal",
    "project": "multibrain",
    "date": "2026-07-14",
    "tags": ["insight/discovery", "gotcha"],
    "source_path": "07-Sessions/2026-07-14--multibrain--codex.md"
  }
}
```

### Constraints
1. **Async-at-Materialization:** Index upsert is triggered by the Dream/consolidation loop, never by the hot capture `store_memory` callsite.
2. **Fail-Open:** Index down/timed out MUST NOT throw or halt. The failure is logged, and the index is flagged as "stale" or "dirty" for a background repair/rebuild later.
3. **Visibility Gate:** If `visibility` is `private` or `internal`, the point payload MUST carry `visibility` accordingly, and any export/sharing script must explicitly filter these points out.

## 14. Source-of-truth and retention contract

| Data | Authority | Retention / deletion rule |
|------|-----------|---------------------------|
| episodic records | SwiftData hot store | retain until an explicit, audited retention policy migrates/deletes them |
| curated semantic notes | SecondBrain vault | durable semantic SoT; git history is the audit path |
| operational metadata | `state.db` | retain according to dedup/baseline/alert needs; never present as user memory |
| conversational state | Letta/Postgres | Librarian state; not a replacement for episodic/semantic SoTs |
| Ladybug/Qdrant/graphify | derived indexes | safe to rebuild; index acceptance never authorizes source deletion |
| CloudKit | planned replica | public/friends only when proven; not a current authority |

Materialization and index updates are asynchronous and fail-open. Cloud/vector
egress MUST select only `public` or `friends`; `private`, `internal`, missing, and
unknown visibility stay local.

