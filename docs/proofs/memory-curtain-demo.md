# Memory curtain demo — remember → relaunch → recall

> Short **visual** operator demo for the Andromida complexity curtain.
> Not installed acceptance. Formal trust-chain evidence stays in
> [memory-v1-acceptance.md](memory-v1-acceptance.md) and the
> [testing pass runbook](memory-v1-testing-pass.md).

## Story in one line

An operator types a curtain verb on the HUD glass, quits the app, opens a new
launch, recalls the same fact with another curtain verb, and never sees a store
brand, provider name, or file path.

## What this proves (and what it does not)

| Proves | Does not prove |
| --- | --- |
| Client surface uses stable verbs (`memory_retain` / `memory_recall`) | Sealed Home trust chain / Unix transport acceptance |
| Durable hot-store continuity across a real quit + reopen | Live CloudKit push or cross-device replica |
| Optional census board via `memory_health` after `memory-chain prove` | That the CLI prove store is the same durable HUD store |

`andromeda memory-chain prove` runs an **ephemeral** agent-to-agent curtain leg
and writes `~/.andromeda/proofs/memory-chain.json` for HUD census. It is the
curtain punchline board, not the durability receipt. Durability is the HUD
retain → quit → recall path.

## Prerequisites

- macOS with an active desktop (Aqua) session
- Built / installed `AndromedaHUD` that shares the app-owned memory session
  (same composition as day-to-day dogfood)
- Optional: installed `andromeda` CLI for the census beat

Do not paste real hostnames, usernames, channel IDs, or private narrative into
public PR bodies. Keep demo narrative synthetic.

## Demo script

Use a unique token so recalls cannot collide with older dogfood rows.

Suggested narrative:

```text
memory_retain demo token blue-seven-curtain-27
```

### Beat 1 — Session A remembers

1. Launch `AndromedaHUD`.
2. On the glass, submit exactly:

   ```text
   memory_retain demo token blue-seven-curtain-27
   ```

3. Confirm a **stored** / success outcome on glass.
4. Confirm the glass shows **no** store brand, provider name, or absolute store path.

**Screenshot A** — glass after retain (verb + success visible).

### Beat 2 — Quit (new session boundary)

1. Quit `AndromedaHUD` completely (not just hide the window).
2. Confirm the process is gone before continuing.

**Screenshot B** (optional) — Dock / Activity Monitor showing HUD not running.

### Beat 3 — Session B recalls

1. Launch `AndromedaHUD` again (new launch ID / session).
2. Submit:

   ```text
   memory_recall blue-seven-curtain-27
   ```

   Bare text also defaults to recall; prefer the explicit verb for the demo.

3. Confirm the hit returns with the original narrative.
4. Confirm again: curtain verbs only — no backend brands on glass.

**Screenshot C** — glass after recall with the hit visible.

### Beat 4 — Curtain census board (optional)

1. In a terminal:

   ```console
   andromeda memory-chain prove
   andromeda memory-chain status
   ```

2. Expect the `agent-to-agent` leg as `pass` (writer/reader ids default to
   `agent-a` / `agent-b`).
3. Back on HUD glass, submit:

   ```text
   memory_health
   ```

4. Confirm the chain panel censuses the proof document (pass counts / leg ids),
   still without exposing the operator-internal proof path as a client capability.

**Screenshot D** — HUD `memory_health` panel with `agent-to-agent` pass.
**Screenshot E** (optional) — terminal `memory-chain status` output.

## Screenshot checklist

Capture locally; keep private or redact before attaching to a public PR.

| # | Capture | Pass when |
| --- | --- | --- |
| A | HUD after `memory_retain …` | Stored outcome; only curtain vocabulary |
| B | Quit boundary | HUD process fully exited |
| C | HUD after `memory_recall …` | Same demo token narrative in hits |
| D | HUD `memory_health` | `agent-to-agent` (or census summary) shows pass |
| E | CLI `memory-chain status` | Leg status lines match the HUD census |

## Fail closed

Stop the demo and open a ticket if any of these happen:

- Retain succeeds but relaunch recall misses the demo token
- Glass or health panel shows a provider / store brand (`SwiftData`, vendor
  names, raw store paths) as client vocabulary
- `memory-chain prove` writes a pass while HUD recall of the durable demo token fails
  — treat those as **different** stores; do not equate them
- `memory_health` invents green when `~/.andromeda/proofs/memory-chain.json` is absent
  (absence must stay honest yellow / not-recorded)

## Related

- Curtain ADR: [ADR-0017](../adr/ADR-0017-andromida-complexity-curtain.md)
- Client verb semantics: [2026-11-30-memory-client-semantics.md](../adr/2026-11-30-memory-client-semantics.md)
- Proof census format: [ADR-0020](../adr/ADR-0020-memory-chain-proof-state.md)
- Installed acceptance (formal): [memory-v1-acceptance.md](memory-v1-acceptance.md)
- Remaining gates: [memory-v1-remaining-gates.md](memory-v1-remaining-gates.md)
