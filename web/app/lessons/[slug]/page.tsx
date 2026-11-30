import Link from "next/link"
import { notFound } from "next/navigation"
import type { Metadata } from "next"
import { Download, ExternalLink } from "lucide-react"
import { LessonsShell } from "@/components/lessons-shell"
import { StatusDot } from "@/components/status-dot"
import {
  CANON_REFERENCES,
  EXHIBITS,
  GATE_QUESTIONS,
  KIND_LABEL,
  LESSONS,
  NAMING_SPLIT,
  lessonBySlug,
} from "@/lib/lessons"

const LINK_FOCUS = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background"

/** Pre-render every known lesson without dropping the latest-main catalog entries. */
export function generateStaticParams() {
  return LESSONS.map((l) => ({ slug: l.slug }))
}

type LessonParams = { slug: string }

/** Project the catalog title and summary into route metadata. */
export async function generateMetadata({
  params,
}: {
  params: Promise<LessonParams>
}): Promise<Metadata> {
  const { slug } = await params
  const lesson = lessonBySlug(slug)
  if (!lesson) return { title: "Lessons — Andromeda" }
  return {
    title: `${lesson.title} — Andromeda Lessons`,
    description: lesson.summary,
  }
}

/** Render a catalogued lesson with honest artifact status and explicit resource actions. */
export default async function LessonPage({ params }: { params: Promise<LessonParams> }) {
  const { slug } = await params
  const lesson = lessonBySlug(slug)
  if (!lesson) notFound()

  return (
    <LessonsShell active={lesson.slug}>
      <header>
        <Link
          href="/lessons"
          className={`mb-6 inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm text-muted-foreground hover:bg-secondary hover:text-foreground ${LINK_FOCUS}`}
        >
          ← All lessons
        </Link>
        <div className="flex items-center gap-3">
          <span aria-hidden="true" className="h-px w-8 shrink-0 bg-primary/60" />
          <p className="font-mono text-xs uppercase tracking-[0.3em] text-primary">{lesson.eyebrow}</p>
        </div>
        <h1 className="mt-4 break-words text-balance font-serif text-4xl leading-[1.1] tracking-tight sm:text-5xl md:text-6xl">{lesson.title}</h1>
        <div className="mt-5 flex flex-wrap items-center gap-x-4 gap-y-2">
          <StatusDot status={lesson.status} withLabel />
          <span className="font-mono text-xs uppercase tracking-wider text-muted-foreground">{KIND_LABEL[lesson.kind]}</span>
        </div>
        <p className="mt-5 max-w-2xl text-pretty leading-relaxed text-muted-foreground">{lesson.summary}</p>
        <div className="mt-6 flex flex-col gap-3 sm:flex-row sm:flex-wrap">
          {lesson.downloads.filter((resource) => resource.filename).map((resource) => (
            <a key={resource.href} href={resource.href} download={resource.filename} aria-label={`Download ${resource.filename}`} className={`inline-flex min-h-11 min-w-0 items-center justify-center gap-2 rounded-xl border border-border bg-card px-5 py-3 text-sm hover:border-primary/50 hover:text-primary sm:justify-start ${LINK_FOCUS}`}>
              <Download aria-hidden="true" className="h-4 w-4 shrink-0" />
              <span className="break-all font-mono text-xs">{resource.label}</span>
            </a>
          ))}
          {lesson.github && (
            <a href={lesson.github} target="_blank" rel="noreferrer" aria-label={`View ${lesson.title} source on GitHub (new tab)`} className={`inline-flex min-h-11 items-center justify-center gap-2 rounded-xl border border-border px-5 py-3 text-sm text-muted-foreground hover:border-primary/50 hover:text-foreground ${LINK_FOCUS}`}>
              <ExternalLink aria-hidden="true" className="h-4 w-4" />
              {lesson.kind === "case-study" ? "Open repository" : "View source"}
            </a>
          )}
        </div>
        {lesson.downloads.some((resource) => resource.filename?.endsWith(".zip")) && (
          <p className="mt-3 text-xs leading-relaxed text-muted-foreground">ZIP · Installable skill tree. The pack also includes a readable Markdown copy.</p>
        )}
      </header>
      <div className="mt-14 border-t border-border/60 pt-10">{renderBody(lesson.slug)}</div>
      <footer className="mt-14 border-t border-border/60 pt-6">
        <Link href="/lessons#pack" className={`inline-flex min-h-11 items-center gap-2 rounded-lg px-3 py-2 text-sm text-muted-foreground hover:bg-secondary hover:text-foreground ${LINK_FOCUS}`}>
          <Download aria-hidden="true" className="h-4 w-4" /> Browse all pack resources
        </Link>
      </footer>
    </LessonsShell>
  )
}

/** Select the detailed body for each current catalog entry. */
function renderBody(slug: string) {
  switch (slug) {
    case "review-gate":
      return <GateBody />
    case "swift-canon":
      return <CanonBody />
    case "anti-patterns":
      return <AntiBody />
    case "pr-template":
      return <TemplateBody />
    case "andromedaui":
      return <UiBody />
    case "app-control":
      return <AppControlBody />
    case "swift-ui-design":
      return (
        <p className="max-w-2xl text-sm leading-relaxed text-muted-foreground">
          Full resource is the downloadable markdown (and the git path above). Keep native craft and
          App Control / review-gate links in one place so design agents do not invent a parallel
          standard.
        </p>
      )
    case "claude-mem-for-all":
      return <CaseStudyBody />
    case "diagrams":
      return <DiagramsBody />
    default:
      return null
  }
}

/** Group all fifteen questions, preserving the six explicit merge blockers. */
function GateBody() {
  const groups = [...new Set(GATE_QUESTIONS.map((q) => q.group))]
  return (
    <div className="space-y-10">
      <p className="max-w-2xl text-sm leading-relaxed text-muted-foreground">
        Answer all 15 questions with evidence or a specific N/A. Merge blockers are Q1, Q2, Q6,
        Q8, Q9, Q14; the other nine require explicit judgment. This is review policy, not a claim
        that the shipped pre-commit hook enforces the entire gate. Required CI, substantive
        comments and milestone proofs must be cleared before merge.
      </p>
      {groups.map((group) => (
        <section key={group}>
          <h2 className="font-serif text-2xl tracking-tight">{group}</h2>
          <ol className="mt-4 space-y-3">
            {GATE_QUESTIONS.filter((q) => q.group === group).map((q) => (
              <li
                key={q.id}
                className="rounded-2xl border border-border bg-card/50 p-4"
              >
                <div className="flex flex-wrap items-center gap-2">
                  <span className="font-mono text-xs text-primary">{q.id}</span>
                  <h3 className="font-medium">{q.title}</h3>
                  {q.blocker && (
                    <span className="rounded-full border border-partial/40 bg-partial/10 px-2 py-0.5 font-mono text-[10px] uppercase tracking-wider text-partial">
                      merge blocker
                    </span>
                  )}
                  <span className="font-mono text-[10px] uppercase tracking-wider text-muted-foreground">
                    {q.tier}
                  </span>
                </div>
                <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{q.body}</p>
              </li>
            ))}
          </ol>
        </section>
      ))}
    </div>
  )
}

/** List the references shipped alongside the Swift Canon skill. */
function CanonBody() {
  return (
    <div className="space-y-6">
      <p className="max-w-2xl text-sm leading-relaxed text-muted-foreground">
        Compiler truth first. Native over ornamental. Generated code stays generated. Tests match
        the change. No merge with unresolved substantive review comments — including findings that
        live only in a review <em>body</em>, not a thread.
      </p>
      <ul className="divide-y divide-border/60 rounded-2xl border border-border bg-card/40">
        {CANON_REFERENCES.map((r) => (
          <li key={r.file} className="flex flex-col gap-1 px-6 py-3 sm:flex-row sm:items-baseline sm:justify-between sm:gap-4">
            <code className="break-all font-mono text-xs text-foreground">{r.file}</code>
            <span className="text-xs text-muted-foreground">{r.use}</span>
          </li>
        ))}
      </ul>
    </div>
  )
}

/** Keep the numbered anti-pattern exhibits and their caveats visible. */
function AntiBody() {
  return (
    <ol className="space-y-2">
      {EXHIBITS.map((e) => (
        <li key={e.id} className="rounded-xl border border-border bg-card/40 px-4 py-3">
          <p className="text-sm">
            <span className="font-mono text-xs text-primary">Exhibit {e.id}</span>{" "}
            <span className="font-medium">{e.title}</span>
          </p>
          {e.note && <p className="mt-1 text-xs text-muted-foreground">{e.note}</p>}
        </li>
      ))}
    </ol>
  )
}

/** Describe the current repository template rather than the stale PR's intended version. */
function TemplateBody() {
  return (
    <div className="max-w-2xl space-y-4 text-sm leading-relaxed text-muted-foreground">
      <p>
        The repository template requires a Mermaid sequence/flow diagram for behavioral changes,
        visual evidence for UI changes, and explicit answers to all 15 questions: six merge blockers
        (Q1, Q2, Q6, Q8, Q9, Q14) and nine judgment questions. Keep every section; use N/A with a
        specific reason when it does not apply.
        A checked box is not a substitute for the proof it asks for.
      </p>
      <p>Required sections, in order: What changed / Why / Sequence & flow / Visual evidence / Test plan / Review gate / Secrets & data posture / Blast radius & rollback / Self-evaluation.</p>
    </div>
  )
}

/** Preserve the native component library's existing craft and accessibility requirements. */
function UiBody() {
  return (
    <div className="max-w-2xl space-y-4 text-sm leading-relaxed text-muted-foreground">
      <p>
        <code className="text-foreground">Packages/AndromedaUI</code> already has Control Plane
        views, preview parity, snapshots, and a11y tests. New components ship with:
      </p>
      <ul className="list-disc space-y-2 pl-5">
        <li>Caller-supplied stable accessibility identifiers — wrappers must not swallow them.</li>
        <li>No networking or business logic inside primitives (GlassCard, tabs, buttons).</li>
        <li>Preview states that double as screenshot subjects (loading / empty / error / long / Dynamic Type / dark).</li>
        <li>Rows keyed by stable data ids, never array index alone.</li>
        <li>Decorative motion is screenshot-only unless the user can interact with it.</li>
      </ul>
    </div>
  )
}

/** Distinguish product control from the debug/test drivability adapter. */
function AppControlBody() {
  return (
    <div className="space-y-8">
      <div className="grid gap-3 sm:grid-cols-2">
        {NAMING_SPLIT.map((n) => (
          <article key={n.name} className="rounded-2xl border border-border bg-card/40 p-4">
            <h3 className="font-medium">{n.name}</h3>
            <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{n.meaning}</p>
          </article>
        ))}
      </div>
      <ol className="max-w-2xl list-decimal space-y-3 pl-5 text-sm leading-relaxed text-muted-foreground">
        <li>
          <strong className="text-foreground">Do not add a second HTTP host.</strong> App Control
          is new routes on the existing AndromedaHTTP router, env-gated (
          <code className="text-foreground">ANDROMEDA_APP_CONTROL=1</code>), loopback or the same
          bearer as /mcp.
        </li>
        <li>
          Identifiers: <code className="text-foreground">andromeda.&lt;pane&gt;.&lt;control&gt;</code>.
          Identifier ≠ accessibility label.
        </li>
        <li>
          Typed <code className="text-foreground">ControlAction</code> enum — unknown action is a
          loud 422, never a silent 200. Dispatcher calls the same methods the buttons call.
        </li>
        <li>
          Screenshots via ImageRenderer / off-screen AppKit — never{" "}
          <code className="text-foreground">screencapture</code>.
        </li>
        <li>
          CLI / MCP / OSA are translators after Gate 1 (curl proves human click ≡ POST /action).
          OSA waits for a real Andromeda.app bundle.
        </li>
      </ol>
    </div>
  )
}

// Renders the /lessons/claude-mem-for-all case-study body: fork story, provenance
// model, BIN-283/253-254 mechanics, proof numbers, and honesty notes.
function CaseStudyBody() {
  return (
    <div className="max-w-2xl space-y-6 text-sm leading-relaxed text-muted-foreground">
      <p>
        Every coding agent ships its own memory, so the learning dies with the tool that wrote it.
        This fork of <code className="text-foreground">claude-mem</code> inverts that: one SQLite
        store, and any writer — Claude Code, Codex, Cursor, Antigravity, Hermes, pi, or a plain
        shell script — deposits its checkpoint note through the same idempotent bridge, the{" "}
        <code className="text-foreground">claude-mem-for-all</code> CLI (
        <code className="text-foreground">tools/claude-mem-for-all.swift</code>).
      </p>
      <p>
        The store&rsquo;s provenance is the point. Every deposit is tagged{" "}
        <code className="text-foreground">platform_source</code> (
        <code className="text-foreground">pi</code>, <code className="text-foreground">hermes</code>,
        &hellip;) — a learning stays attributed to the agent that produced it instead of collapsing
        into <code className="text-foreground">claude</code> just because it landed in the same
        database.
      </p>
      <div className="grid gap-3 sm:grid-cols-2">
        <article className="rounded-2xl border border-border bg-card/40 p-4">
          <h3 className="font-medium">Swift hook launcher (BIN-283)</h3>
          <p className="mt-2 text-sm leading-relaxed text-muted-foreground">
            Darwin dispatch for plugin hooks with a node fallback — no more anonymous interpreter
            processes per hook.
          </p>
        </article>
        <article className="rounded-2xl border border-border bg-card/40 p-4">
          <h3 className="font-medium">Dual-hook Codex SessionStart (BIN-253/254)</h3>
          <p className="mt-2 text-sm leading-relaxed text-muted-foreground">
            Worker bootstrap and memory injection are separate hooks, each observable on its own.
          </p>
        </article>
        <article className="rounded-2xl border border-border bg-card/40 p-4">
          <h3 className="font-medium">Why Swift</h3>
          <p className="mt-2 text-sm leading-relaxed text-muted-foreground">
            One static binary instead of an interpreter herd. The repo&rsquo;s own{" "}
            <code className="text-foreground">docs/why-swift.md</code> names the cases where
            Python, bash, or curl would be the right call.
          </p>
        </article>
        <article className="rounded-2xl border border-border bg-card/40 p-4">
          <h3 className="font-medium">Upstream, not a hard fork</h3>
          <p className="mt-2 text-sm leading-relaxed text-muted-foreground">
            Synced with upstream <code className="text-foreground">main</code> through the
            v13.24.1 line; upstream features merged intact.
          </p>
        </article>
      </div>
      <p>
        <strong className="text-foreground">Proof, not vibes.</strong> 533/533 tests green, and
        1,540 observations with proven non-virgin recall — memory written by one agent, actually
        read back by a different one. A store nobody re-reads is a write-only log, and a write-only
        log is not memory.
      </p>
      <p>
        Honesty: the numbers are the fork&rsquo;s own, from its README and test suite — not
        independently re-run for this page. The repo is the pack: architecture, data-flow, and
        integration-matrix diagrams plus per-agent recipes live in the repo, not in this summary.
      </p>
    </div>
  )
}

/** Show the editable behavioral diagram without forcing the whole page to scroll sideways. */
function DiagramsBody() {
  return (
    <div className="max-w-2xl space-y-4 text-sm leading-relaxed text-muted-foreground">
      <p>
        Review-canon §3: every behavioral PR carries a mermaid <code className="text-foreground">sequenceDiagram</code>,{" "}
        <code className="text-foreground">flowchart</code>, or{" "}
        <code className="text-foreground">stateDiagram</code> of what the PR does, rendered with{" "}
        <code className="text-foreground">mmdc</code> for review. Pure docs/config may mark n/a.
      </p>
      <pre tabIndex={0} aria-label="Editable Mermaid sequence diagram" className={`overflow-x-auto rounded-xl border border-border bg-card p-6 font-mono text-xs leading-relaxed text-foreground ${LINK_FOCUS}`}>
        {`sequenceDiagram
    participant Human
    participant UI as Headed UI
    participant Plane as App Control
    participant Model as AppModel
    Human->>UI: click
    UI->>Model: same method
    Plane->>Model: POST /action
    Model-->>Plane: state
    Plane-->>Human: GET /state + screenshot`}
      </pre>
    </div>
  )
}
