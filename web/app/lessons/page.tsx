import Link from "next/link"
import type { Metadata } from "next"
import { ArrowRight, Download, ExternalLink } from "lucide-react"
import { LessonsShell } from "@/components/lessons-shell"
import { StatusDot } from "@/components/status-dot"
import { KIND_LABEL, LESSONS, LESSON_PACK, LESSON_DOWNLOADS, LESSON_RESOURCE_RELEASE } from "@/lib/lessons"

export const metadata: Metadata = {
  title: "Lessons — Andromeda",
  description:
    "Living engineering craft: Swift Canon, the 15-question review gate, PR templates, native UI design, App Control, case studies, and sequence diagrams. Download the shipped skill packs and resources.",
}

const LINK_FOCUS = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background"

/** Render the complete lesson catalog and the deployment's downloadable resources. */
export default function LessonsIndexPage() {
  return (
    <LessonsShell>
      <header className="max-w-2xl">
        <div className="mb-3 flex items-center gap-3">
          <span aria-hidden="true" className="h-px w-8 bg-primary/60" />
          <span className="font-mono text-xs uppercase tracking-[0.3em] text-primary">Living resource</span>
        </div>
        <h1 className="text-balance font-serif text-4xl leading-[1.02] tracking-tight sm:text-5xl md:text-6xl">
          What we actually learned
        </h1>
        <p className="mt-5 text-pretty leading-relaxed text-muted-foreground">
          Not a blog. The engineering contract — canon, the 15-question gate, PR templates,
          native UI craft, and how to drive the UI from tests and agents. Git is the source
          of truth. This page is a projection. Lessons change in the same PR as the skill.
        </p>
        <p className="mt-4 font-mono text-xs text-primary">
          Resources updated <time dateTime={LESSON_RESOURCE_RELEASE.date}>{LESSON_RESOURCE_RELEASE.label}</time>
        </p>
        <div className="mt-6 flex flex-wrap items-center gap-4">
          <a href={LESSON_DOWNLOADS.engineeringKit.href} download={LESSON_DOWNLOADS.engineeringKit.filename} className={`inline-flex min-h-11 items-center gap-2 rounded-xl bg-primary px-5 py-3 text-sm font-medium text-primary-foreground hover:bg-primary/90 ${LINK_FOCUS}`}>
            <Download aria-hidden="true" className="h-4 w-4" /> Download complete kit
          </a>
          <Link href="#pack" className={`inline-flex min-h-11 items-center gap-2 rounded-xl border border-border bg-card px-5 py-3 text-sm font-medium hover:border-primary/50 hover:text-primary ${LINK_FOCUS}`}>
            <Download aria-hidden="true" className="h-4 w-4" />
            Browse download pack
          </Link>
          <span className="font-mono text-xs text-muted-foreground">{LESSONS.length} lessons · ZIP + Markdown</span>
        </div>
      </header>

      <section aria-labelledby="catalog-heading" className="mt-14 border-t border-border/60 pt-10">
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <h2 id="catalog-heading" className="font-serif text-3xl tracking-tight">The lesson catalog</h2>
          <p className="text-xs text-muted-foreground">Artifact status, not overall product readiness.</p>
        </div>
        <ul className="mt-6 divide-y divide-border/60 overflow-hidden rounded-xl border border-border bg-card">
          {LESSONS.map((lesson) => {
            const resource = lesson.downloads[0]
            return (
              <li key={lesson.slug} className="grid gap-5 p-6 md:grid-cols-[minmax(0,1fr)_auto] md:items-center">
                <div className="min-w-0">
                  <div className="mb-3 flex flex-wrap items-center gap-x-4 gap-y-2">
                    <span className="font-mono text-[11px] uppercase tracking-wider text-muted-foreground">{KIND_LABEL[lesson.kind]}</span>
                    <StatusDot status={lesson.status} withLabel />
                  </div>
                  <h3>
                    <Link href={`/lessons/${lesson.slug}`} className={`group inline-flex items-center gap-2 rounded-sm text-lg font-medium hover:text-primary ${LINK_FOCUS}`}>
                      <span className="break-words">{lesson.title}</span>
                      <ArrowRight aria-hidden="true" className="h-4 w-4 shrink-0 text-muted-foreground group-hover:text-primary" />
                    </Link>
                  </h3>
                  <p className="mt-2 max-w-xl text-sm leading-relaxed text-muted-foreground">{lesson.summary}</p>
                </div>
                <div className="md:max-w-52">
                  {resource ? (
                    <a
                      href={resource.href}
                      download={resource.filename}
                      target={resource.filename ? undefined : "_blank"}
                      rel={resource.filename ? undefined : "noreferrer"}
                      aria-label={resource.filename ? `Download ${resource.filename}` : `Open ${lesson.title} repository (new tab)`}
                      className={`inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-xl border border-border px-4 py-3 text-sm hover:border-primary/50 hover:text-primary md:w-auto ${LINK_FOCUS}`}
                    >
                      {resource.filename ? <Download aria-hidden="true" className="h-4 w-4 shrink-0" /> : <ExternalLink aria-hidden="true" className="h-4 w-4 shrink-0" />}
                      {resource.filename ? `Download ${resource.filename.endsWith(".zip") ? "ZIP" : resource.filename.endsWith(".mmd") ? "Mermaid" : "Markdown"}` : "Open repository"}
                    </a>
                  ) : (
                    <Link href={`/lessons/${lesson.slug}`} className={`inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-xl border border-border px-4 py-3 text-sm text-muted-foreground hover:border-primary/50 hover:text-foreground md:w-auto ${LINK_FOCUS}`}>
                      Read lesson <ArrowRight aria-hidden="true" className="h-4 w-4" />
                    </Link>
                  )}
                </div>
              </li>
            )
          })}
        </ul>
      </section>

      <section id="pack" aria-labelledby="pack-heading" className="mt-14 scroll-mt-64 border-t border-border/60 pt-10 sm:scroll-mt-44 xl:scroll-mt-24">
        <p className="font-mono text-xs uppercase tracking-[0.3em] text-primary">Take the craft with you</p>
        <h2 id="pack-heading" className="mt-3 font-serif text-3xl tracking-tight">Download pack</h2>
        <p className="mt-3 max-w-2xl text-sm leading-relaxed text-muted-foreground">
          Skill ZIPs contain complete installable trees, not renamed Markdown. The dated kit adds
          the project canon, all 15 review questions, best practices, UI notes and the PR template.
          Markdown copies are for reading; the template belongs in
          <code className="break-all font-mono text-foreground"> .github/</code>. Start with the README for placement and usage.
        </p>
        <p className="mt-4 rounded-xl border border-partial/30 bg-partial/5 p-4 text-sm leading-relaxed text-muted-foreground">
          <span className="font-mono text-xs uppercase tracking-wider text-partial">Caveat</span>{" "}
          These are the resources shipped by this deployment. If git has moved on, use the source
          linked on each lesson. Downloading a skill does not mean the Skills control-plane pillar is complete.
        </p>
        <ul className="mt-6 divide-y divide-border/60 rounded-xl border border-border bg-card">
          {LESSON_PACK.map((file) => (
            <li key={file.href} className="flex flex-col gap-3 p-6 sm:flex-row sm:items-center sm:justify-between">
              <div className="min-w-0">
                <p className="break-all font-mono text-sm">{file.label}</p>
                <p className="mt-1 text-xs text-muted-foreground">
                  {file.filename?.endsWith(".zip") ? "ZIP · Complete canonical files" : file.filename?.endsWith(".mmd") ? "Mermaid · Editable diagram source" : "Markdown · Readable resource"}
                </p>
              </div>
              <a href={file.href} download={file.filename} aria-label={`Download ${file.filename}`} className={`inline-flex min-h-11 shrink-0 items-center justify-center gap-2 rounded-lg border border-border px-4 py-2 text-sm hover:border-primary/50 hover:text-primary ${LINK_FOCUS}`}>
                <Download aria-hidden="true" className="h-4 w-4" /> Download
              </a>
            </li>
          ))}
        </ul>
      </section>
    </LessonsShell>
  )
}
