"use client"

import { useState } from "react"
import { playUiSound } from "@/lib/ui-sound"

/** Demonstrate the expandable activity surface without claiming a live fleet connection. */
export function DynamicIsland() {
  const [expanded, setExpanded] = useState(false)

  /** Expand or collapse the specimen, honoring the visitor's sound preference. */
  const toggle = () => {
    playUiSound(expanded ? "toggle-off" : "pop")
    setExpanded((value) => !value)
  }

  return (
    <div className="flex w-full flex-col items-center gap-4">
      <button
        type="button"
        onClick={toggle}
        aria-expanded={expanded}
        aria-label={expanded ? "Collapse activity demo" : "Expand activity demo"}
        className={`w-full max-w-[380px] border border-border bg-popover text-left text-foreground transition-colors hover:border-primary/50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background motion-reduce:transition-none ${expanded ? "rounded-2xl p-6" : "flex min-h-11 items-center gap-3 rounded-full px-4 py-3"}`}
      >
        {expanded ? <IslandExpanded /> : <IslandIdle />}
      </button>
      <p className="text-center text-sm leading-relaxed text-muted-foreground">
        Activity demo · no live telemetry. {expanded ? "Click to collapse." : "Click to explore."}
      </p>
    </div>
  )
}

/** Render the idle specimen with an explicit demo label rather than a health assertion. */
function IslandIdle() {
  return (
    <>
      <span className="font-serif text-lg italic">Andromeda</span>
      <span className="ml-auto inline-flex items-center gap-2 font-mono text-xs uppercase tracking-wider text-spec">
        <span aria-hidden="true" className="h-1.5 w-1.5 rounded-full bg-spec" /> Demo
      </span>
    </>
  )
}

/** Illustrate memory capture using stable capability IDs and clearly simulated values. */
function IslandExpanded() {
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="font-mono text-sm text-primary">memory.store</span>
        <span className="font-mono text-[11px] uppercase tracking-wider text-spec">Example only</span>
      </div>
      <p className="text-sm leading-relaxed text-muted-foreground">Session capture behind the capability curtain.</p>
      <div aria-hidden="true" className="h-1 overflow-hidden rounded-full bg-secondary">
        <div className="h-full w-[62%] rounded-full bg-primary" />
      </div>
      <div className="flex flex-wrap items-center gap-2">
        <Chip>visibility: private</Chip>
        <Chip>fleet: not connected</Chip>
      </div>
    </div>
  )
}

/** Keep specimen metadata on shared semantic surfaces. */
function Chip({ children }: { children: React.ReactNode }) {
  return (
    <span className="rounded-full border border-border bg-card px-3 py-1.5 font-mono text-[11px] text-muted-foreground">
      {children}
    </span>
  )
}
