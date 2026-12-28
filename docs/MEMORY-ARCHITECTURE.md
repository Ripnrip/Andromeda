# Memory Architecture

Agents learn things all day, and most of it disappears when the session ends. Anima,
Andromeda's memory layer, captures that work once and makes it recallable later through two
calls: `memory.store` and `memory.recall`.

## How a memory moves

```mermaid
flowchart LR
    Client[Agent, app or CLI] -->|memory.store| Hot[Local hot store]
    Hot -. async .-> Notes[Markdown notes]
    Hot -. async .-> Vectors[Qdrant vectors]
    Hot --> Recall[memory.recall]
    Notes -. fallback .-> Recall
    Vectors -. partial .-> Recall
    Recall --> Client
```

1. **Store first.** The record is committed locally before `memory.store` returns.
2. **Project later.** Markdown and vector copies are made in the background, with retries.
   They can be rebuilt, so losing one loses no memory.
3. **Recall honestly.** Recall reads the hot store first and falls back to the notes. A
   degraded result says so instead of looking complete.

## Where the code lives

| Module | Job |
|--------|-----|
| `Sources/AndromedaMemory` | Runtime store: SQLite plus a JSONL event journal |
| `Sources/AndromedaProjections` | Markdown and Qdrant projections with a durable retry queue |
| `Packages/MemoryKit` | SwiftData hot store, capture, retrieval and visibility filtering for the apps |
| `Packages/Anima` | Notes materialization and index clients built on MemoryKit |

The runtime store and the MemoryKit store are separate today.

## Privacy

| Visibility | Local stores and notes | Sync, vector upload and export |
|------------|------------------------|--------------------------------|
| `private` (default) | Yes | No |
| `internal` (forced by secret or cloak markers) | Yes | No |
| `friends` | Yes | Trusted targets only, never a public share |
| `public` | Yes | Yes |

A missing or unknown value is treated as `private`.

## Status

- **Shipped:** store and recall over HTTP and authenticated MCP, both local stores, the
  Markdown and Qdrant projections, the retry queue.
- **Partial:** semantic recall, because Qdrant uses hash-based embeddings today; graph
  serving; the installed-app acceptance pass, which is documented in
  [Memory v1 acceptance](proofs/memory-v1-acceptance.md),
  [remaining gates](proofs/memory-v1-remaining-gates.md), their
  [runbook](proofs/memory-v1-testing-pass.md), and the short
  [curtain demo](proofs/memory-curtain-demo.md).
- **Not built:** live CloudKit / cross-device replica activation, knowledge-sync invoke, vision memory, and reflection beyond nightly (egress policy + fanout-disabled + `infer.write` encoding are source-closed — see [proofs/memory-v1-remaining-gates.md](proofs/memory-v1-remaining-gates.md))
  consolidation.

Field-level schemas are in [Data contracts](DATA-CONTRACTS.md). The reasons behind the design
are in the [decision records](adr/).
