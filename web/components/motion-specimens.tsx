"use client"

import { useState } from "react"
import { Pause, Play } from "lucide-react"
import {
  MOTION_STATES,
  SPECIMEN_CATEGORIES,
  SPECIMENS,
  SPEEDS,
  TIMING_TOKENS,
  stateMetaFor,
  type MotionState,
  type SpecimenCategory,
  type SpecimenId,
  type Speed,
} from "@/components/motion-specimen-data"
import { SpecimenVisual } from "@/components/motion-specimen-visuals"

export function MotionSpecimens() {
  const [category, setCategory] = useState<"all" | SpecimenCategory>("all")
  const [motionState, setMotionState] = useState<MotionState>("active")
  const [frozen, setFrozen] = useState(false)
  const [speed, setSpeed] = useState<Speed>(1)
  const [selectedId, setSelectedId] = useState<SpecimenId>("hud-core")

  const currentMeta = stateMetaFor(motionState)
  const selectedSpecimen = SPECIMENS.find((s) => s.id === selectedId) ?? SPECIMENS[0]
  const visibleSpecimens =
    category === "all" ? SPECIMENS : SPECIMENS.filter((s) => s.category === category)
  const isAnimating = currentMeta.isAnimating && !frozen

  return (
    <div className="flex flex-col gap-6">
      {/* Control bar */}
      <div className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div
            role="tablist"
            aria-label="Specimen category"
            className="inline-flex flex-wrap items-center gap-1 rounded-lg border border-border bg-background p-1"
          >
            {SPECIMEN_CATEGORIES.map((tab) => {
              const count =
                tab.id === "all"
                  ? SPECIMENS.length
                  : SPECIMENS.filter((s) => s.category === tab.id).length
              const active = category === tab.id
              return (
                <button
                  key={tab.id}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => setCategory(tab.id)}
                  className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 font-mono text-xs transition-colors ${
                    active
                      ? "bg-secondary text-foreground"
                      : "text-muted-foreground hover:text-foreground"
                  }`}
                >
                  <span>{tab.label}</span>
                  <span className="text-[10px] text-muted-foreground">{count}</span>
                </button>
              )
            })}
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

        <div className="flex flex-wrap items-center gap-3 border-t border-border/60 pt-3">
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
          <span className="text-xs text-muted-foreground">{currentMeta.summary}</span>
        </div>
      </div>

      {/* Specimens grid */}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {visibleSpecimens.map((spec) => {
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
                <span className="absolute top-2.5 left-2.5 rounded-md border border-border/70 bg-card/80 px-1.5 py-0.5 font-mono text-[9px] uppercase tracking-wider text-muted-foreground backdrop-blur-xs">
                  {spec.category}
                </span>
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
            {selectedSpecimen.sourceFile} · click any specimen above to inspect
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
