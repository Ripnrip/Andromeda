# Swift OpenAPI / Generated Server Code

Updated: 2026-11-30

Use contract-first generation cleanly. Generated code is an asset, not a place to freelance. Keep generator/runtime/transport versions at the project's supported pins; a newer Swift compiler does not by itself authorize regenerating everything with newer dependencies.

## Core rules

- Never hand-edit generated files, including isolation, Sendable or formatting “fixes.”
- Keep the OpenAPI document, generation config and generator/runtime/transport versions reproducible.
- Put custom behavior in adapters, handlers, middleware or wrappers around generated types.
- Respect repository policy on plugin-generated versus committed output; do not commit build-directory output as source by accident.

## Typical flow

1. Define/update the OpenAPI document and compatibility policy.
2. Generate through the pinned Swift OpenAPI Generator plugin/tool.
3. Commit generated surfaces only when repo policy versions them.
4. Implement handwritten server/client adapters.
5. Review the spec and generated diff together; verify focused wire fixtures and affected operations.

Treat response schemas, nullability, operation IDs, headers and error envelopes as public contracts. Separate intentional contract migrations from compiler/package repairs; describe breaking changes, versioning and rollout explicitly.

## Boundaries

- **Generated models/routes:** mechanical contract surface.
- **Handwritten adapters:** business rules, storage, auth, orchestration and mapping to domain types.
- **Framework glue:** transport registration, middleware, dependency composition and lifecycle.

Use explicit wire-to-domain conversion rather than making every domain model depend on generated namespaces. Do not assume OpenAPI generation automatically validates every semantic input rule; check authorization, ranges, limits and invariants in the appropriate layer.

## Hummingbird/server notes

Keep registration thin and translate generated request/response types at the edge. Match transport integration to the pinned runtime and Hummingbird versions; do not transplant an API example from a different framework release. Preserve cancellation and streaming/backpressure contracts rather than buffering an entire request/response unboundedly.

If generation emits concurrency errors, inspect source spec/config, supported generator/runtime versions and adapter isolation first. Record a reproducible upstream issue or supported configuration remedy instead of forking generated output by hand. See [concurrency.md](concurrency.md), [hummingbird.md](hummingbird.md) and [spm.md](spm.md).

## Review questions

- Was generated code regenerated rather than edited by hand?
- Are the spec, generation config and resolved versions the real source of truth?
- Are handwritten adapters visibly separated from generated types?
- Are compatibility, unknown enum behavior, optionality and error responses deliberate?
- Were affected wire fixtures/operations checked, with cancellation and size limits where relevant?
- Does this contract change belong in the PR, or was it smuggled into a runtime fix?
- Does the public contract expose stable capabilities rather than private backend/operational detail?
