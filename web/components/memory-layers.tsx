import { INTEGRITY_NOTE, MEMORY_LAYERS, MEMORY_RECORD_KINDS } from "@/lib/memory"
import { SectionHeading } from "./pillars-section"
import { StatusDot } from "./status-dot"
import { ShieldCheck, Sparkles } from "lucide-react"

export function MemoryLayers() {
  return (
    <section id="memory" className="relative border-t border-border/60 py-20">
      <div className="mx-auto max-w-6xl px-6">
        <SectionHeading
          eyebrow="Active build track · pillar 01"
          title="A closer look at Memory"
          desc="Anima is the first pillar under active construction, not the boundary of Andromeda. Shipped record kinds live in AndromedaMemory today; higher-level synthesis and awareness layers stay honestly marked as partial or specified."
        />

        <div className="mt-8 flex flex-wrap items-center gap-2 rounded-2xl border border-border bg-card/40 px-5 py-4">
          <span className="font-mono text-[11px] uppercase tracking-wider text-muted-foreground">
            Shipped MemoryKind enum:
          </span>
          {MEMORY_RECORD_KINDS.map((kind) => (
            <code
              key={kind}
              className="rounded-md bg-secondary px-2 py-1 font-mono text-xs text-secondary-foreground"
            >
              {kind}
            </code>
          ))}
        </div>

        <div className="mt-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {MEMORY_LAYERS.map((l) => (
            <article
              key={l.n}
              className={`group relative flex flex-col rounded-2xl border bg-card/60 p-5 transition-all hover:bg-card ${
                l.differentiator ? "border-primary/40" : "border-border hover:border-primary/30"
              }`}
            >
              <div className="mb-3 flex items-center justify-between">
                <span className="font-mono text-xs text-muted-foreground">{l.n}</span>
                <StatusDot status={l.status} withLabel />
              </div>
              <div className="flex items-center gap-1.5">
                <h3 className="text-lg font-semibold">{l.name}</h3>
                {l.differentiator && <Sparkles className="h-3.5 w-3.5 text-primary" aria-label="Differentiator" />}
              </div>
              <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{l.intent}</p>
            </article>
          ))}
        </div>

        <div className="mt-6 flex items-start gap-3 rounded-2xl border border-border bg-card/50 p-5">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-primary" aria-hidden="true" />
          <div className="text-sm leading-relaxed text-muted-foreground">
            <span className="font-mono text-xs uppercase tracking-wider text-foreground">
              {INTEGRITY_NOTE.heading}
            </span>
            <p className="mt-1">{INTEGRITY_NOTE.body}</p>
          </div>
        </div>
      </div>
    </section>
  )
}
