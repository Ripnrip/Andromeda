# Memory ingress: one authenticated endpoint authority

Date: 2026-11-30  
Status: Accepted implementation contract; compiler, behavioral and installed acceptance pending.

## Context

A bearer credential shared by several clients identifies one authority. It does not identify the individual client presenting it. A caller-provided `agent_id`, project, session or source label cannot establish private ownership. Separate raw memory HTTP handlers and a dashboard list previously bypassed the MCP authentication door.

The runtime is also allowed to raise a write's privacy classification after ingress. Ownership must therefore be attached before classification, including when the caller initially requests public or project visibility.

## Decision

`MCPConfiguration.memoryPrincipal` is an optional, trusted, initializer-injected `MemoryCapabilityPrincipal`. It contains a bounded opaque `authorityID`, an authorized typed project ID and a stable typed private session ID. It is not decoded from MCP arguments, derived from a credential, or discovered from an environment. This change does not create or modify any credential, environment variable, configuration file, installed service or persisted configuration format.

The bearer authenticates the configured endpoint authority. **All holders of the same credential share that authority and its private scope. There is no per-agent isolation within that credential.** Independent authorities require separately authenticated endpoints with distinct configured ownership sessions and authority labels. Trusted composition must not reuse a legacy caller-derived session as proof of ownership.

A missing principal returns `memory_authority_unavailable` before any memory runtime operation. Existing non-memory MCP tools remain usable. The existing command-line composition does not yet supply this new trusted prerequisite; it therefore leaves memory unavailable until an explicit configuration integration is reviewed. No fallback principal is synthesized.

`agent_id` is retained only as an optional compatibility assertion. When present, it must equal the configured authority label. A mismatch is denied, not treated as delegation or as a second agent. Raw `scope`, `source` and `metadata` tool arguments are rejected. Persisted actor attribution always comes from the configured principal.

Every write receives the configured project and private session, even when its initial privacy is public/project. A private or internal recall ceiling includes that session; explicit public/project recall is limited to the authorized project. Missing or unknown ingress privacy and recall ceiling become private. The policy module owns credential/cloak forcing and the additive `PrivacyLevel.internal` case; HTTP does not duplicate that recognizer or rewrite runtime models.

## Retired alternate surfaces

The production router returns fixed HTTP 410 responses for `POST /v1/memory/remember`, `POST /v1/memory/recall` and `GET /v1/memories`, without reading the request body or calling memory. Adding a bearer to these retired paths does not re-enable them. The composition root no longer mounts the legacy dashboard, whose registration also exposed a caller-scoped list route. Its standalone implementation is not a supported production authority boundary.

The optional legacy `memory.ingress` adapter is not mounted by the composition root because its handler contract accepts caller-selected identity without a trusted-principal seam. A finite warning reports the missing prerequisite. The memory-aware tool router reserves the `memory.`/`memory_` namespaces so fallback providers cannot reintroduce this bypass. A future authenticated dashboard or ingress adapter requires its own reviewed principal binding; clients must not work around the curtain through direct stores.

## Supported dispatch and existing-field encoding

These are actual MCP dispatcher names, not merely parser aliases:

| MCP name | Dispatch-selected `write_kind` | Existing compatibility tag | Advertisement |
| --- | --- | --- | --- |
| `memory.store` | `episodic` | none added | listed |
| `memory.journal` | `journal` | `journal` | listed |
| `memory.session_dump` | `sessionDump` | `session-dump` | listed |
| `infer.write` | `inferAliasDeprecated` | `infer-write` | accepted, not listed |
| `memory.recall` | not a write | none | listed |

The raw write-kind vocabulary matches the existing curtain contract. `MemoryKind` remains the separate semantic kind such as note or decision. No typed-kind column, canonical event field or model schema is added. Existing metadata carries `write_kind`, `provenance` and `capability`; the last two contain the exact supported ingress name. `source.label` also records that name, while `source.actor` is the trusted authority. Caller metadata cannot override these values. `infer.write` remains a deprecated episodic write, never inference. `MemoryCapabilityToolRouter` dispatches this hidden alias explicitly rather than relying on the advertised catalog to route it.

## Compatibility and migration

This is an intentional ingress compatibility break, not a silent data migration:

1. Existing source calls to `MCPConfiguration(bearerToken:tools:)` and `MemoryMCPToolServer(runtime:)` still compile, but memory calls fail closed until trusted principal injection is provided. No secret/configuration file is automatically changed.
2. Clients using raw HTTP memory or the unbound legacy ingress must migrate to the authenticated MCP capabilities after trusted principal integration. Unrelated MCP tools keep their existing contracts.
3. `memory.store` retains its existing `mcp.memory.store:<authority>:<caller-key>` idempotency prefix. The identity component now comes from trusted configuration. Replaying an old key with changed scope/provenance fails the runtime's full-intent validation rather than appending a second memory. Newly implemented journal/session/deprecated-alias writes use explicit independent namespaces (`mcp.memory.journal`, `mcp.memory.sessionDump`, `mcp.memory.inferAliasDeprecated`). A provided caller key is bounded; omission generates a fresh key and is not a replay guarantee.
4. Historical events, metadata and ownership are not rewritten or automatically reassigned. Old caller-selected private sessions cannot be adopted as trusted merely because their labels match. Any required legacy ownership adjudication is a separate, explicitly authorized, non-destructive migration with retained original IDs and backups. Until then, historical records outside trusted scope remain unavailable through this authority.
5. New writes encode write-kind in existing metadata. Old events missing those keys remain untouched and must not be represented as possessing verified kind provenance. A legacy key collision can require explicit caller/operator disposition, not automatic re-store, repair or journal rewrite.
6. The policy module's additive internal privacy decoding and owner checks must land together with this contract. Older decoders must not reinterpret internal as shared. HTTP tests that require internal semantics are integration prerequisites, not seed-only passes.

Rollback must not restore unauthenticated memory routes or an agent-derived private scope. If trusted principal configuration is unavailable, keep memory disabled while retaining non-memory tools. No database or remote cleanup is part of this decision.

## Finite failures, cancellation and budgets

`MemoryCapabilityFailure` is a closed, payload-free error vocabulary. Runtime errors are classified without using associated descriptions, keys, paths or provider details. MCP malformed-envelope errors disclose only finite schema evidence; unknown tool/method names are not reflected in diagnostic prose. Legal JSON-RPC IDs are still echoed for protocol correlation, distinct from diagnostic messages. The server's retry loop and production control adapters emit finite failure codes, never arbitrary backend descriptions.

Authentication precedes a 4 MiB body collection budget. Dispatch admits at most 32 batch entries. Memory writes bound content, tags, caller keys and attribution; recall limits are integral and in `1...100`. Memory response encoding has a 4 MiB wire budget. This last guard bounds transport, not historical store loading or the runtime's existing internal scan; those are not claimed newly bounded by this HTTP change. Cancellation is checked before dispatch/write work and before control drains; no post-success cancellation check relabels an acknowledged canonical append.

## Verification boundary

Authored tests use actor-owned injected storage or newly created scratch retry files. They cover route retirement, bearer gating, missing authority, forged attribution, distinct configured scopes, real MCP alias dispatch, canonical metadata, same-key replay/conflict, legacy conflict admission, default-private/internal ceilings, cancellation, resource admission and synthetic diagnostic markers. HTTP and server fixtures do not establish installed identity, real-store access, restart recovery, egress acceptance or service deployment. No build or test execution is claimed by this ADR.
