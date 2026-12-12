"use client"

import { useState, type CSSProperties } from "react"
import { Pause, Play } from "lucide-react"

type MotionState = "idle" | "active" | "alert" | "done"

type SpecimenId =
  | "live-pulse"
  | "breathing-ring"
  | "orbiting-satellite"
  | "recall-waveform"
  | "scan-sweep"
  | "hud-core"
  | "fleet-constellation"
  | "shimmer-skeleton"

interface StateMeta {
  id: MotionState
  label: string
  tint: string
  summary: string
  isAnimating: boolean
}

const MOTION_STATES: StateMeta[] = [
  {
    id: "idle",
    label: "idle",
    tint: "var(--spec)",
    summary: "At rest — quiet surface, no looping motion.",
    isAnimating: false,
  },
  {
    id: "active",
    label: "active",
    tint: "var(--primary)",
    summary: "In flight — live motion on the canonical timing curve.",
    isAnimating: true,
  },
  {
    id: "alert",
    label: "alert",
    tint: "var(--partial)",
    summary: "Attention — amber tint, held steady for legibility.",
    isAnimating: false,
  },
  {
    id: "done",
    label: "done",
    tint: "var(--signal)",
    summary: "Settled — live signal green, motion complete.",
    isAnimating: false,
  },
]

interface SpecimenMeta {
  id: SpecimenId
  name: string
  curve: string
  timing: string
  role: string
}

const SPECIMENS: SpecimenMeta[] = [
  {
    id: "live-pulse",
    name: "LivePulse",
    curve: "Motion.pulse",
    timing: "1.2s ease-in-out",
    role: "Health & liveness — the heartbeat of every status dot.",
  },
  {
    id: "breathing-ring",
    name: "BreathingRing",
    curve: "Motion.breathe",
    timing: "1.6s ease-in-out",
    role: "The core at rest — a slow expanding halo.",
  },
  {
    id: "orbiting-satellite",
    name: "OrbitingSatellite",
    curve: "Motion.orbit",
    timing: "7.0s linear",
    role: "A node circling the core — background work in flight.",
  },
  {
    id: "recall-waveform",
    name: "RecallWaveform",
    curve: "Motion.wave",
    timing: "0.5s · 0.1s stagger",
    role: "Staggered bars for streaming inference or memory recall.",
  },
  {
    id: "scan-sweep",
    name: "ScanSweep",
    curve: "Motion.sweep",
    timing: "2.0s linear",
    role: "A comet-tail arc for scans, syncs, and provider resolution.",
  },
  {
    id: "hud-core",
    name: "HUDCore",
    curve: "breathe + orbit",
    timing: "1.6s + 7.0s",
    role: "The signature — breathe, orbit, and glow stacked into one token.",
  },
  {
    id: "fleet-constellation",
    name: "FleetConstellation",
    curve: "Motion.pulse",
    timing: "1.2s · 0.06s stagger",
    role: "Fleet members coming online, phase-offset across a 4×4 grid.",
  },
  {
    id: "shimmer-skeleton",
    name: "ShimmerSkeleton",
    curve: "linear sweep",
    timing: "1.4s linear",
    role: "Loading placeholders — a teal sheen crossing redacted rows.",
  },
]

const TIMING_TOKENS = [
  { name: "Motion.pulse", durationSec: 1.2, easing: "ease-in-out", linear: false, usage: "LivePulse, FleetConstellation" },
  { name: "Motion.breathe", durationSec: 1.6, easing: "ease-in-out", linear: false, usage: "BreathingRing, HUDCore" },
  { name: "Motion.orbit", durationSec: 7.0, easing: "linear", linear: true, usage: "OrbitingSatellite, HUDCore" },
  { name: "Motion.sweep", durationSec: 2.0, easing: "linear", linear: true, usage: "ScanSweep" },
  { name: "Motion.wave", durationSec: 0.5, easing: "ease-in-out", linear: false, usage: "RecallWaveform" },
]

const SPEEDS = [0.5, 1, 2] as const
type Speed = (typeof SPEEDS)[number]

function stateMetaFor(state: MotionState): StateMeta {
  return MOTION_STATES.find((s) => s.id === state) ?? MOTION_STATES[1]
}

export function MotionSpecimens() {
  const [motionState, setMotionState] = useState<MotionState>("active")
  const [frozen, setFrozen] = useState(false)
  const [speed, setSpeed] = useState<Speed>(1)
  const [selectedId, setSelectedId] = useState<SpecimenId>("hud-core")

  const currentMeta = stateMetaFor(motionState)
  const selectedSpecimen = SPECIMENS.find((s) => s.id === selectedId) ?? SPECIMENS[0]
  const isAnimating = currentMeta.isAnimating && !frozen

  return (
    <div className="flex flex-col gap-6">
      {/* Control bar */}
      <div className="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-border bg-card px-4 py-3">
        <div className="flex flex-wrap items-center gap-3">
          <span className="font-mono text-[10px] uppercase tracking-[0.22em] text-muted-foreground">
            MotionState
          </span>
          <div
            role="radiogroup"
            aria-label="Motion state"
            className="inline-flex items-center gap-1 rounded-lg border border-border bg-background p-1"
          >
            {MOTION_STATES.map((s) => {
              const active = motionState === s.id
              return (
                <button
                  key={s.id}
                  type="button"
                  role="radio"
                  aria-checked={active}
                  onClick={() => setMotionState(s.id)}
                  className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 font-mono text-xs transition-colors ${
                    active
                      ? "bg-secondary text-foreground"
                      : "text-muted-foreground hover:text-foreground"
                  }`}
                >
                  <span
                    className="size-1.5 rounded-full"
                    style={{ backgroundColor: s.tint }}
                  />
                  {s.label}
                </button>
              )
            })}
          </div>
          <span className="hidden text-xs text-muted-foreground md:inline">
            {currentMeta.summary}
          </span>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <div
            role="group"
            aria-label="Playback speed"
            className="inline-flex items-center gap-0.5 rounded-lg border border-border bg-background p-1"
          >
            {SPEEDS.map((val) => (
              <button
                key={val}
                type="button"
                onClick={() => setSpeed(val)}
                aria-pressed={speed === val}
                className={`rounded-md px-2 py-1 font-mono text-[11px] transition-colors ${
                  speed === val
                    ? "bg-secondary text-foreground"
                    : "text-muted-foreground hover:text-foreground"
                }`}
              >
                {val}x
              </button>
            ))}
          </div>

          <button
            type="button"
            onClick={() => setFrozen((prev) => !prev)}
            aria-pressed={frozen}
            className={`inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 font-mono text-xs transition-colors ${
              frozen
                ? "border-partial/50 bg-partial/10 text-foreground"
                : "border-border bg-background text-muted-foreground hover:border-primary/40 hover:text-foreground"
            }`}
          >
            {frozen ? <Play className="size-3.5" /> : <Pause className="size-3.5" />}
            {frozen ? "Frozen" : "Running"}
          </button>
        </div>
      </div>

      {/* Eight core primitives grid */}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {SPECIMENS.map((spec) => {
          const isSelected = spec.id === selectedId
          return (
            <button
              key={spec.id}
              type="button"
              onClick={() => setSelectedId(spec.id)}
              aria-pressed={isSelected}
              className={`group flex flex-col overflow-hidden rounded-xl border bg-card text-left transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring ${
                isSelected
                  ? "border-primary/70"
                  : "border-border hover:border-primary/40"
              }`}
            >
              <div
                className="relative flex h-36 w-full items-center justify-center overflow-hidden border-b border-border/60 bg-background"
                style={{
                  backgroundImage: `radial-gradient(circle at center, color-mix(in oklch, ${currentMeta.tint} 14%, transparent) 0%, transparent 72%)`,
                }}
              >
                <SpecimenVisual
                  id={spec.id}
                  tint={currentMeta.tint}
                  animating={isAnimating}
                  speed={speed}
                />
                <span className="absolute top-2.5 right-2.5 rounded-md border border-border/70 bg-card/80 px-1.5 py-0.5 font-mono text-[10px] text-muted-foreground backdrop-blur-xs">
                  {spec.timing}
                </span>
              </div>

              <div className="flex flex-1 flex-col gap-1.5 p-3.5">
                <div className="flex items-center justify-between gap-2">
                  <span className="font-mono text-xs font-medium text-foreground">
                    {spec.name}
                  </span>
                  <span className="font-mono text-[10px] text-primary">
                    {spec.curve}
                  </span>
                </div>
                <p className="text-xs leading-relaxed text-muted-foreground">
                  {spec.role}
                </p>
              </div>
            </button>
          )
        })}
      </div>

      {/* AndromedaStateMatrix inspector */}
      <div className="rounded-xl border border-border bg-card p-5">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <div>
            <p className="font-mono text-[10px] uppercase tracking-[0.22em] text-primary">
              AndromedaStateMatrix
            </p>
            <h3 className="mt-1 font-serif text-2xl tracking-tight text-foreground">
              {selectedSpecimen.name}{" "}
              <span className="font-serif italic text-muted-foreground">
                across all four states
              </span>
            </h3>
          </div>
          <span className="font-mono text-[11px] text-muted-foreground">
            Click any specimen above to inspect its state matrix
          </span>
        </div>

        <div className="mt-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
          {MOTION_STATES.map((s) => {
            const tileAnimating = s.isAnimating && !frozen
            return (
              <div key={s.id} className="flex flex-col items-center gap-2">
                <div
                  className="flex h-28 w-full items-center justify-center rounded-xl bg-background"
                  style={{
                    border: `1px solid color-mix(in oklch, ${s.tint} 34%, transparent)`,
                    backgroundImage: `radial-gradient(circle at center, color-mix(in oklch, ${s.tint} 12%, transparent) 0%, transparent 72%)`,
                  }}
                >
                  <SpecimenVisual
                    id={selectedSpecimen.id}
                    tint={s.tint}
                    animating={tileAnimating}
                    speed={speed}
                  />
                </div>
                <div className="flex items-center gap-1.5">
                  <span
                    className="size-1.5 rounded-full"
                    style={{ backgroundColor: s.tint }}
                  />
                  <span
                    className="font-mono text-[11px]"
                    style={{ color: s.tint }}
                  >
                    {s.label}
                  </span>
                </div>
              </div>
            )
          })}
        </div>
      </div>

      {/* Canonical timing tokens */}
      <div className="rounded-xl border border-border bg-card p-5">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <div>
            <p className="font-mono text-[10px] uppercase tracking-[0.22em] text-muted-foreground">
              Canonical timing tokens
            </p>
            <p className="mt-1 text-xs text-muted-foreground">
              Every specimen composes from five curves in{" "}
              <code className="font-mono text-foreground">AndromedaTheme.swift</code>.
              Reduced motion and <code className="font-mono text-foreground">andromedaFrozen()</code>{" "}
              pin looping frames deterministically.
            </p>
          </div>
        </div>

        <div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
          {TIMING_TOKENS.map((token) => {
            const dur = `${(token.durationSec / speed).toFixed(2)}s`
            return (
              <div
                key={token.name}
                className="flex flex-col gap-2.5 rounded-lg border border-border/80 bg-background p-3"
              >
                <div className="flex items-center justify-between gap-2">
                  <code className="font-mono text-xs text-primary">{token.name}</code>
                  <span className="font-mono text-[10px] text-muted-foreground">
                    {token.durationSec}s
                  </span>
                </div>
                <div className="relative h-1.5 w-full overflow-hidden rounded-full bg-secondary">
                  <div
                    className="andromeda-motion-anim absolute top-0 h-full w-3 rounded-full bg-primary"
                    style={{
                      animation: isAnimating
                        ? `${token.linear ? "andromeda-timing-linear" : "andromeda-timing-dot"} ${dur} ${token.easing} infinite`
                        : "none",
                      left: isAnimating ? undefined : "calc(50% - 0.375rem)",
                    }}
                  />
                </div>
                <div className="flex items-center justify-between gap-1 font-mono text-[10px] text-muted-foreground">
                  <span>{token.easing}</span>
                  <span className="truncate">{token.usage.split(",")[0]}</span>
                </div>
              </div>
            )
          })}
        </div>
      </div>
    </div>
  )
}

function SpecimenVisual({
  id,
  tint,
  animating,
  speed,
}: {
  id: SpecimenId
  tint: string
  animating: boolean
  speed: Speed
}) {
  const dur = (sec: number) => `${(sec / speed).toFixed(2)}s`
  const tintStyle = { "--specimen-tint": tint } as CSSProperties

  switch (id) {
    case "live-pulse":
      return (
        <div
          className="andromeda-motion-anim size-4 rounded-full"
          style={{
            ...tintStyle,
            backgroundColor: tint,
            boxShadow: `0 0 10px ${tint}`,
            animation: animating
              ? `andromeda-live-pulse ${dur(1.2)} ease-in-out infinite`
              : "none",
          }}
        />
      )

    case "breathing-ring":
      return (
        <div
          className="andromeda-motion-anim size-12 rounded-full"
          style={{
            border: `1.5px solid ${tint}`,
            animation: animating
              ? `andromeda-breathe-ring ${dur(1.6)} ease-in-out infinite`
              : "none",
            opacity: animating ? undefined : 0.7,
          }}
        />
      )

    case "orbiting-satellite":
      return (
        <div className="relative flex size-16 items-center justify-center">
          <div
            className="size-3 rounded-full"
            style={{
              backgroundColor: tint,
              boxShadow: `0 0 12px ${tint}`,
            }}
          />
          <div
            className="andromeda-motion-anim absolute inset-0 flex items-start justify-center"
            style={{
              animation: animating
                ? `andromeda-orbit-spin ${dur(7)} linear infinite`
                : "none",
              transform: animating ? undefined : "rotate(45deg)",
            }}
          >
            <div
              className="size-1.5 rounded-full"
              style={{
                backgroundColor: "var(--glow)",
                boxShadow: "0 0 8px var(--glow)",
              }}
            />
          </div>
        </div>
      )

    case "recall-waveform":
      return (
        <div className="flex h-7 items-center gap-1">
          {[0, 1, 2, 3, 4].map((i) => (
            <span
              key={i}
              className="andromeda-motion-anim h-7 w-1 rounded-full"
              style={{
                backgroundColor: tint,
                animation: animating
                  ? `andromeda-wave-bar ${dur(0.5)} ease-in-out ${(i * 0.1) / speed}s infinite`
                  : "none",
                transform: animating
                  ? undefined
                  : `scaleY(${[0.45, 0.78, 1, 0.68, 0.4][i]})`,
              }}
            />
          ))}
        </div>
      )

    case "scan-sweep":
      return (
        <div
          className="andromeda-motion-anim size-11 rounded-full"
          style={{
            background: `conic-gradient(from 0deg, transparent 0deg 255deg, ${tint} 325deg, var(--glow) 360deg)`,
            WebkitMask: "radial-gradient(farthest-side, transparent calc(100% - 4px), #000 calc(100% - 3.5px))",
            mask: "radial-gradient(farthest-side, transparent calc(100% - 4px), #000 calc(100% - 3.5px))",
            animation: animating
              ? `andromeda-orbit-spin ${dur(2)} linear infinite`
              : "none",
            transform: animating ? undefined : "rotate(35deg)",
          }}
        />
      )

    case "hud-core":
      return (
        <div className="relative flex size-16 items-center justify-center">
          <div
            className="andromeda-motion-anim absolute size-12 rounded-full"
            style={{
              border: `1.5px solid ${tint}`,
              animation: animating
                ? `andromeda-breathe-ring ${dur(1.6)} ease-in-out infinite`
                : "none",
              opacity: animating ? undefined : 0.65,
            }}
          />
          <div
            className="andromeda-motion-anim absolute inset-0 flex items-start justify-center"
            style={{
              animation: animating
                ? `andromeda-orbit-spin ${dur(7)} linear infinite`
                : "none",
              transform: animating ? undefined : "rotate(40deg)",
            }}
          >
            <div
              className="size-1.5 rounded-full"
              style={{
                backgroundColor: "var(--glow)",
                boxShadow: "0 0 8px var(--glow)",
              }}
            />
          </div>
          <div
            className="size-3.5 rounded-full"
            style={{
              backgroundColor: tint,
              boxShadow: `0 0 14px ${tint}`,
            }}
          />
        </div>
      )

    case "fleet-constellation":
      return (
        <div className="grid grid-cols-4 gap-2">
          {Array.from({ length: 16 }, (_, i) => (
            <span
              key={i}
              className="andromeda-motion-anim size-2 rounded-[2px]"
              style={{
                backgroundColor: tint,
                animation: animating
                  ? `andromeda-constellation-cell ${dur(1.2)} ease-in-out ${(i * 0.06) / speed}s infinite`
                  : "none",
                opacity: animating ? undefined : 0.28 + ((i % 4) * 0.18),
              }}
            />
          ))}
        </div>
      )

    case "shimmer-skeleton":
      return (
        <div className="flex w-32 flex-col gap-2">
          {[124, 124, 74].map((w, idx) => (
            <div
              key={idx}
              className="relative h-2.5 overflow-hidden rounded"
              style={{
                width: `${w}px`,
                backgroundColor: `color-mix(in oklch, ${tint} 16%, transparent)`,
              }}
            >
              <div
                className="andromeda-motion-anim absolute inset-y-0 left-0 w-14"
                style={{
                  background: `linear-gradient(90deg, transparent, color-mix(in oklch, var(--glow) 55%, transparent), transparent)`,
                  animation: animating
                    ? `andromeda-shimmer-sweep ${dur(1.4)} linear infinite`
                    : "none",
                  transform: animating ? undefined : "translateX(55%)",
                }}
              />
            </div>
          ))}
        </div>
      )
  }
}
