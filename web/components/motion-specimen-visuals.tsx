"use client"

import type { CSSProperties } from "react"
import { ChevronRight, Sparkles } from "lucide-react"
import type { SpecimenId, Speed } from "@/components/motion-specimen-data"

export function SpecimenVisual({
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
  const delay = (sec: number) => `${(sec / speed).toFixed(2)}s`
  const tintStyle = { "--specimen-tint": tint } as CSSProperties

  switch (id) {
    // ── CoreAnimations.swift ─────────────────────────────────────────────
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
                  ? `andromeda-wave-bar ${dur(0.5)} ease-in-out ${delay(i * 0.1)} infinite`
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
            WebkitMask:
              "radial-gradient(farthest-side, transparent calc(100% - 4px), #000 calc(100% - 3.5px))",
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
                  ? `andromeda-constellation-cell ${dur(1.2)} ease-in-out ${delay(i * 0.06)} infinite`
                  : "none",
                opacity: animating ? undefined : 0.28 + (i % 4) * 0.18,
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
                  background:
                    "linear-gradient(90deg, transparent, color-mix(in oklch, var(--glow) 55%, transparent), transparent)",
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

    // ── ExtendedAnimations.swift ─────────────────────────────────────────
    case "data-stream":
      return (
        <div className="relative flex h-5 w-36 items-center">
          <div
            className="h-0.5 w-full rounded-full"
            style={{ backgroundColor: `color-mix(in oklch, ${tint} 22%, transparent)` }}
          />
          {[0, 1, 2, 3].map((i) => (
            <span
              key={i}
              className="andromeda-motion-anim absolute left-0 size-1.5 rounded-full"
              style={{
                backgroundColor: tint,
                boxShadow: `0 0 8px ${tint}`,
                animation: animating
                  ? `andromeda-data-packet ${dur(1.8)} linear ${delay(i * 0.45)} infinite`
                  : "none",
                transform: animating ? undefined : `translateX(${18 + i * 32}px)`,
                opacity: animating ? undefined : 0.4 + i * 0.18,
              }}
            />
          ))}
        </div>
      )

    case "signal-bars":
      return (
        <div className="flex h-10 items-end gap-1.5">
          {[14, 22, 30, 38].map((h, i) => (
            <span
              key={h}
              className="andromeda-motion-anim w-1.5 origin-bottom rounded-full"
              style={{
                height: `${h}px`,
                backgroundColor: tint,
                animation: animating
                  ? `andromeda-signal-bar ${dur(0.7)} ease-in-out ${delay(i * 0.11)} infinite`
                  : "none",
                transform: animating ? undefined : `scaleY(${[0.55, 0.72, 0.88, 1][i]})`,
              }}
            />
          ))}
        </div>
      )

    case "typing-caret":
      return (
        <div className="flex items-center gap-0.5 font-mono text-sm">
          <span style={{ color: tint }}>infer.generate</span>
          <span
            className="andromeda-motion-anim inline-block h-4 w-0.5"
            style={{
              backgroundColor: tint,
              animation: animating
                ? `andromeda-caret-blink ${dur(0.55)} ease-in-out infinite`
                : "none",
            }}
          />
        </div>
      )

    case "spinner-arc":
      return (
        <div className="relative flex size-9 items-center justify-center">
          <div
            className="absolute inset-0 rounded-full"
            style={{ border: `3px solid color-mix(in oklch, ${tint} 18%, transparent)` }}
          />
          <div
            className="andromeda-motion-anim absolute inset-0 rounded-full"
            style={{
              background: `conic-gradient(from 0deg, ${tint} 0deg 100deg, transparent 100deg 360deg)`,
              WebkitMask:
                "radial-gradient(farthest-side, transparent calc(100% - 3px), #000 calc(100% - 2.5px))",
              mask: "radial-gradient(farthest-side, transparent calc(100% - 3px), #000 calc(100% - 2.5px))",
              animation: animating
                ? `andromeda-orbit-spin ${dur(0.85)} linear infinite`
                : "none",
              transform: animating ? undefined : "rotate(30deg)",
            }}
          />
        </div>
      )

    case "progress-fill":
      return (
        <div className="flex w-32 flex-col gap-2">
          <div
            className="h-1.5 w-full overflow-hidden rounded-full"
            style={{ backgroundColor: `color-mix(in oklch, ${tint} 16%, transparent)` }}
          >
            <div
              className="andromeda-motion-anim h-full rounded-full"
              style={{
                background: `linear-gradient(90deg, ${tint}, var(--glow))`,
                boxShadow: `0 0 8px color-mix(in oklch, ${tint} 65%, transparent)`,
                animation: animating
                  ? `andromeda-progress-breathe ${dur(2.2)} cubic-bezier(0.34, 1.35, 0.64, 1) infinite`
                  : "none",
                width: animating ? undefined : "62%",
              }}
            />
          </div>
          <span className="font-mono text-[10px] text-muted-foreground">62%</span>
        </div>
      )

    case "radar-ping":
      return (
        <div className="relative flex size-16 items-center justify-center">
          {[0, 1, 2].map((i) => (
            <span
              key={i}
              className="andromeda-motion-anim absolute size-5 rounded-full"
              style={{
                border: `1.2px solid ${tint}`,
                animation: animating
                  ? `andromeda-radar-ping ${dur(2.1)} ease-out ${delay(i * 0.7)} infinite`
                  : "none",
                transform: animating ? undefined : `scale(${0.9 + i * 0.65})`,
                opacity: animating ? undefined : 0.6 - i * 0.2,
              }}
            />
          ))}
          <span
            className="relative size-2.5 rounded-full"
            style={{
              backgroundColor: tint,
              boxShadow: `0 0 10px ${tint}`,
            }}
          />
        </div>
      )

    case "heartbeat":
      return (
        <svg
          width="116"
          height="44"
          viewBox="0 0 116 44"
          fill="none"
          aria-hidden="true"
          className="overflow-visible"
        >
          <path
            d="M 0 22 L 30 22 L 38 8 L 48 37 L 56 14 L 64 22 L 116 22"
            stroke={`color-mix(in oklch, ${tint} 20%, transparent)`}
            strokeWidth="1.8"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
          <path
            d="M 0 22 L 30 22 L 38 8 L 48 37 L 56 14 L 64 22 L 116 22"
            stroke={tint}
            strokeWidth="1.8"
            strokeLinecap="round"
            strokeLinejoin="round"
            strokeDasharray="180"
            className="andromeda-motion-anim"
            style={{
              filter: `drop-shadow(0 0 4px ${tint})`,
              animation: animating
                ? `andromeda-ecg-draw ${dur(1.9)} ease-in-out infinite`
                : "none",
              strokeDashoffset: animating ? undefined : 0,
            }}
          />
        </svg>
      )

    case "dot-loader":
      return (
        <div className="flex h-6 items-center gap-2">
          {[0, 1, 2].map((i) => (
            <span
              key={i}
              className="andromeda-motion-anim size-2.5 rounded-full"
              style={{
                backgroundColor: tint,
                animation: animating
                  ? `andromeda-dot-hop ${dur(0.45)} ease-in-out ${delay(i * 0.13)} infinite`
                  : "none",
                transform: animating ? undefined : `translateY(${[0, -4, 0][i]}px)`,
                opacity: animating ? undefined : [0.5, 1, 0.5][i],
              }}
            />
          ))}
        </div>
      )

    // ── TransitionAnimations.swift ───────────────────────────────────────
    case "cross-fade":
      return (
        <div className="relative flex h-6 w-28 items-center justify-center font-mono text-sm">
          <span
            className="andromeda-motion-anim absolute text-muted-foreground"
            style={{
              animation: animating
                ? `andromeda-crossfade-a ${dur(2.8)} ease-in-out infinite`
                : "none",
              opacity: animating ? undefined : 0,
            }}
          >
            resolving
          </span>
          <span
            className="andromeda-motion-anim absolute"
            style={{
              color: tint,
              animation: animating
                ? `andromeda-crossfade-b ${dur(2.8)} ease-in-out infinite`
                : "none",
              opacity: animating ? undefined : 1,
            }}
          >
            routed
          </span>
        </div>
      )

    case "slide-swap":
      return (
        <div className="relative flex h-8 w-36 items-center justify-center overflow-hidden">
          <span
            className="andromeda-motion-anim absolute rounded-full px-3 py-1 font-mono text-xs"
            style={{
              color: tint,
              backgroundColor: `color-mix(in oklch, ${tint} 14%, transparent)`,
              animation: animating
                ? `andromeda-slide-a ${dur(2.8)} cubic-bezier(0.34, 1.35, 0.64, 1) infinite`
                : "none",
              opacity: animating ? undefined : 1,
            }}
          >
            infer.generate
          </span>
          <span
            className="andromeda-motion-anim absolute rounded-full px-3 py-1 font-mono text-xs"
            style={{
              color: tint,
              backgroundColor: `color-mix(in oklch, ${tint} 14%, transparent)`,
              animation: animating
                ? `andromeda-slide-b ${dur(2.8)} cubic-bezier(0.34, 1.35, 0.64, 1) infinite`
                : "none",
              opacity: animating ? undefined : 0,
            }}
          >
            write.too
          </span>
        </div>
      )

    case "scale-pop":
      return (
        <div
          className="andromeda-motion-anim flex items-center justify-center"
          style={{
            color: tint,
            animation: animating
              ? `andromeda-scale-pop ${dur(2.2)} cubic-bezier(0.34, 1.56, 0.64, 1) infinite`
              : "none",
          }}
        >
          <Sparkles className="size-7" />
        </div>
      )

    case "matched-geometry":
      return (
        <div className="relative flex items-center gap-5">
          {[0, 1].map((slot) => (
            <div
              key={slot}
              className="size-13 rounded-xl"
              style={{
                border: `1px dashed color-mix(in oklch, ${tint} 32%, transparent)`,
              }}
            />
          ))}
          <div
            className="andromeda-motion-anim absolute left-2 size-9 rounded-lg"
            style={{
              backgroundColor: tint,
              boxShadow: `0 0 12px color-mix(in oklch, ${tint} 60%, transparent)`,
              animation: animating
                ? `andromeda-matched-swap ${dur(2.6)} cubic-bezier(0.34, 1.35, 0.64, 1) infinite`
                : "none",
              transform: animating ? undefined : "translateX(72px)",
            }}
          />
        </div>
      )

    case "phase-cycle":
      return (
        <div
          className="andromeda-motion-anim size-11"
          style={{
            ...tintStyle,
            backgroundColor: tint,
            borderRadius: "10px",
            boxShadow: `0 0 14px color-mix(in oklch, ${tint} 50%, transparent)`,
            animation: animating
              ? `andromeda-phase-cycle ${dur(2.7)} ease-in-out infinite`
              : "none",
          }}
        />
      )

    case "expand-collapse":
      return (
        <div
          className="w-32 rounded-xl px-3 py-2 text-left"
          style={{
            backgroundColor: `color-mix(in oklch, ${tint} 9%, transparent)`,
            border: `1px solid color-mix(in oklch, ${tint} 24%, transparent)`,
          }}
        >
          <div className="flex items-center gap-1.5 font-mono text-[11px]" style={{ color: tint }}>
            <ChevronRight
              className="andromeda-motion-anim size-3"
              style={{
                animation: animating
                  ? `andromeda-chevron-open ${dur(3.2)} cubic-bezier(0.34, 1.35, 0.64, 1) infinite`
                  : "none",
                transform: animating ? undefined : "rotate(90deg)",
              }}
            />
            <span>outbox</span>
          </div>
          <div
            className="andromeda-motion-anim overflow-hidden font-mono text-[9.5px] leading-4 text-muted-foreground"
            style={{
              animation: animating
                ? `andromeda-disclosure-body ${dur(3.2)} ease-in-out infinite`
                : "none",
              maxHeight: animating ? undefined : "60px",
              marginTop: animating ? undefined : "6px",
            }}
          >
            <div>append 0x4f</div>
            <div>flush 12</div>
            <div>ack</div>
          </div>
        </div>
      )

    case "blur-fade":
      return (
        <span
          className="andromeda-motion-anim font-mono text-base font-medium"
          style={{
            color: tint,
            animation: animating
              ? `andromeda-blur-fade ${dur(2.4)} ease-out infinite`
              : "none",
          }}
        >
          recalled
        </span>
      )

    case "word-rotate":
      return (
        <div className="flex items-center gap-1.5 font-mono text-xs">
          <span className="text-muted-foreground">memory ·</span>
          <div className="h-5 overflow-hidden">
            <div
              className="andromeda-motion-anim flex flex-col"
              style={{
                color: tint,
                animation: animating
                  ? `andromeda-word-rail ${dur(3.2)} ease-in-out infinite`
                  : "none",
              }}
            >
              {["episodic", "semantic", "soul"].map((word) => (
                <span key={word} className="flex h-5 items-center font-medium">
                  {word}
                </span>
              ))}
            </div>
          </div>
        </div>
      )
  }
}
