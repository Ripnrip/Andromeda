export type MotionState = "idle" | "active" | "alert" | "done"

export type SpecimenCategory = "core" | "extended" | "transitions"

export type SpecimenId =
  | "live-pulse"
  | "breathing-ring"
  | "orbiting-satellite"
  | "recall-waveform"
  | "scan-sweep"
  | "hud-core"
  | "fleet-constellation"
  | "shimmer-skeleton"
  | "data-stream"
  | "signal-bars"
  | "typing-caret"
  | "spinner-arc"
  | "progress-fill"
  | "radar-ping"
  | "heartbeat"
  | "dot-loader"
  | "cross-fade"
  | "slide-swap"
  | "scale-pop"
  | "matched-geometry"
  | "phase-cycle"
  | "expand-collapse"
  | "blur-fade"
  | "word-rotate"

export interface StateMeta {
  id: MotionState
  label: string
  tint: string
  summary: string
  isAnimating: boolean
}

export const MOTION_STATES: StateMeta[] = [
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

export interface SpecimenMeta {
  id: SpecimenId
  name: string
  category: SpecimenCategory
  sourceFile: string
  curve: string
  timing: string
  role: string
}

export const SPECIMEN_CATEGORIES: { id: "all" | SpecimenCategory; label: string }[] = [
  { id: "all", label: "All" },
  { id: "core", label: "Core" },
  { id: "extended", label: "Extended" },
  { id: "transitions", label: "Transitions" },
]

export const SPECIMENS: SpecimenMeta[] = [
  // CoreAnimations.swift
  {
    id: "live-pulse",
    name: "LivePulse",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.pulse",
    timing: "1.2s ease-in-out",
    role: "Health & liveness — the heartbeat of every status dot.",
  },
  {
    id: "breathing-ring",
    name: "BreathingRing",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.breathe",
    timing: "1.6s ease-in-out",
    role: "The core at rest — a slow expanding halo.",
  },
  {
    id: "orbiting-satellite",
    name: "OrbitingSatellite",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.orbit",
    timing: "7.0s linear",
    role: "A node circling the core — background work in flight.",
  },
  {
    id: "recall-waveform",
    name: "RecallWaveform",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.wave",
    timing: "0.5s · 0.1s stagger",
    role: "Staggered bars for streaming inference or memory recall.",
  },
  {
    id: "scan-sweep",
    name: "ScanSweep",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.sweep",
    timing: "2.0s linear",
    role: "A comet-tail arc for scans, syncs, and provider resolution.",
  },
  {
    id: "hud-core",
    name: "HUDCore",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "breathe + orbit",
    timing: "1.6s + 7.0s",
    role: "The signature — breathe, orbit, and glow stacked into one token.",
  },
  {
    id: "fleet-constellation",
    name: "FleetConstellation",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "Motion.pulse",
    timing: "1.2s · 0.06s stagger",
    role: "Fleet members coming online, phase-offset across a 4×4 grid.",
  },
  {
    id: "shimmer-skeleton",
    name: "ShimmerSkeleton",
    category: "core",
    sourceFile: "CoreAnimations.swift",
    curve: "linear sweep",
    timing: "1.4s linear",
    role: "Loading placeholders — a teal sheen crossing redacted rows.",
  },

  // ExtendedAnimations.swift
  {
    id: "data-stream",
    name: "DataStream",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "1.8s · 0.45s stagger",
    role: "Packets traveling a bus — write-ahead log, outbox drain, sync in flight.",
  },
  {
    id: "signal-bars",
    name: "SignalBars",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "0.7s · 0.11s stagger",
    role: "Throughput — four ascending bars rising in sequence.",
  },
  {
    id: "typing-caret",
    name: "TypingCaret",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "0.55s ease-in-out",
    role: "A capability ID being written, paired with a blinking block caret.",
  },
  {
    id: "spinner-arc",
    name: "SpinnerArc",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "0.85s linear",
    role: "Indeterminate work — one trimmed arc rotating on a dim track.",
  },
  {
    id: "progress-fill",
    name: "ProgressFill",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "Motion.spring",
    timing: "0.5s spring",
    role: "Determinate work — a glowing capsule value you can trust, not a spinner.",
  },
  {
    id: "radar-ping",
    name: "RadarPing",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "2.1s · 0.7s stagger",
    role: "Discovery — concentric rings leaving a node for fleet probe or mDNS sweep.",
  },
  {
    id: "heartbeat",
    name: "Heartbeat",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "1.9s ease-in-out",
    role: "The ECG trace — process liveness drawn along an explicit spike path.",
  },
  {
    id: "dot-loader",
    name: "DotLoader",
    category: "extended",
    sourceFile: "ExtendedAnimations.swift",
    curve: "andromedaLoop",
    timing: "0.45s · 0.13s stagger",
    role: "Three dots, phase-offset — the smallest thinking tell.",
  },

  // TransitionAnimations.swift
  {
    id: "cross-fade",
    name: "CrossFade",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "andromedaLoop",
    timing: "0.8s ease-in-out",
    role: "The default swap — old fades out, new fades in, zero movement.",
  },
  {
    id: "slide-swap",
    name: "SlideSwap",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "Motion.spring",
    timing: "0.6s spring",
    role: "Sequential content — outgoing capability chip leaves as incoming arrives.",
  },
  {
    id: "scale-pop",
    name: "ScalePop",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "Motion.spring",
    timing: "0.7s spring",
    role: "Arrival with weight — springs in from small and settles past 1.0.",
  },
  {
    id: "matched-geometry",
    name: "MatchedGeometrySwap",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "Motion.spring",
    timing: "0.65s spring",
    role: "One element moving between two containers — identity preserved.",
  },
  {
    id: "phase-cycle",
    name: "PhaseCycle",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "PhaseAnimator",
    timing: "0.9s · 3 phases",
    role: "A multi-step loop that a single boolean cannot express.",
  },
  {
    id: "expand-collapse",
    name: "ExpandCollapse",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "Motion.spring",
    timing: "0.5s spring",
    role: "A disclosure that grows the surface rather than swapping screens.",
  },
  {
    id: "blur-fade",
    name: "BlurFade",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "andromedaLoop",
    timing: "1.0s ease-out",
    role: "Content resolving into focus — the way recalled memory arrives.",
  },
  {
    id: "word-rotate",
    name: "WordRotate",
    category: "transitions",
    sourceFile: "TransitionAnimations.swift",
    curve: "andromedaLoop",
    timing: "2.4s ease-in-out",
    role: "A rotating claim — one word swaps along a clipped vertical rail.",
  },
]

export const TIMING_TOKENS = [
  { name: "Motion.pulse", durationSec: 1.2, easing: "ease-in-out", linear: false, usage: "LivePulse, FleetConstellation" },
  { name: "Motion.breathe", durationSec: 1.6, easing: "ease-in-out", linear: false, usage: "BreathingRing, HUDCore" },
  { name: "Motion.orbit", durationSec: 7.0, easing: "linear", linear: true, usage: "OrbitingSatellite, HUDCore" },
  { name: "Motion.sweep", durationSec: 2.0, easing: "linear", linear: true, usage: "ScanSweep" },
  { name: "Motion.wave", durationSec: 0.5, easing: "ease-in-out", linear: false, usage: "RecallWaveform" },
]

export const SPEEDS = [0.5, 1, 2] as const
export type Speed = (typeof SPEEDS)[number]

export function stateMetaFor(state: MotionState): StateMeta {
  return MOTION_STATES.find((s) => s.id === state) ?? MOTION_STATES[1]
}
