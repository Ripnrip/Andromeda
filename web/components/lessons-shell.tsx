import Link from "next/link"
import { SiteNav } from "./site-nav"
import { SiteFooter } from "./site-footer"
import { LESSONS, LESSON_RESOURCE_RELEASE } from "@/lib/lessons"

const FOCUS = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background"

/** Share a compact lesson rail and a readable, overflow-safe article column. */
export function LessonsShell({ children, active }: { children: React.ReactNode; active?: string }) {
  return (
    <div className="min-h-screen">
      <a href="#lesson-content" className={`sr-only rounded-lg bg-card px-4 py-3 text-foreground focus:not-sr-only focus:fixed focus:left-6 focus:top-3 focus:z-[60] ${FOCUS}`}>
        Skip to lesson content
      </a>
      <SiteNav activeSection="lessons" />
      <div className="mx-auto grid max-w-6xl gap-8 px-6 py-8 lg:grid-cols-[200px_minmax(0,1fr)] lg:gap-10 lg:py-12">
        <aside className="min-w-0 lg:sticky lg:top-44 lg:max-h-[calc(100dvh-12rem)] lg:overflow-y-auto lg:self-start xl:top-24 xl:max-h-[calc(100dvh-8rem)]">
          <p className="font-mono text-[10px] uppercase tracking-[0.28em] text-primary">Lessons</p>
          <p className="mt-2 font-mono text-[10px] text-muted-foreground">Updated <time dateTime={LESSON_RESOURCE_RELEASE.date}>{LESSON_RESOURCE_RELEASE.date}</time></p>
          <nav className="mt-3" aria-label="Lesson resources">
            <div className="flex flex-wrap gap-1 lg:flex-col">
              <Link href="/lessons" aria-current={!active ? "page" : undefined} className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm ${!active ? "bg-secondary text-foreground" : "text-muted-foreground hover:bg-secondary hover:text-foreground"} ${FOCUS}`}>
                Catalog
              </Link>
              <Link href="/lessons#pack" className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm text-muted-foreground hover:bg-secondary hover:text-foreground ${FOCUS}`}>
                Download pack
              </Link>
            </div>
            <details className="group mt-3 border-t border-border/60 pt-3 lg:hidden">
              <summary className={`flex min-h-11 cursor-pointer list-none items-center justify-between gap-3 rounded-lg px-3 py-2 text-sm text-muted-foreground hover:bg-secondary hover:text-foreground ${FOCUS}`}>
                Browse all lessons <span aria-hidden="true" className="font-mono group-open:hidden">+</span><span aria-hidden="true" className="hidden font-mono group-open:inline">−</span>
              </summary>
              <div className="mt-2 flex flex-col gap-1">
                {LESSONS.map((lesson) => (
                  <Link key={lesson.slug} href={`/lessons/${lesson.slug}`} aria-current={active === lesson.slug ? "page" : undefined} className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm ${active === lesson.slug ? "bg-secondary text-foreground" : "text-muted-foreground hover:bg-secondary hover:text-foreground"} ${FOCUS}`}>
                    {lesson.title}
                  </Link>
                ))}
              </div>
            </details>
            <div className="mt-4 hidden flex-col gap-1 border-t border-border/60 pt-4 lg:flex">
              {LESSONS.map((lesson) => (
                <Link key={lesson.slug} href={`/lessons/${lesson.slug}`} aria-current={active === lesson.slug ? "page" : undefined} className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm ${active === lesson.slug ? "bg-secondary text-foreground" : "text-muted-foreground hover:bg-secondary hover:text-foreground"} ${FOCUS}`}>
                  {lesson.title}
                </Link>
              ))}
            </div>
          </nav>
        </aside>
        <main id="lesson-content" tabIndex={-1} className="min-w-0 scroll-mt-64 rounded-sm focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring sm:scroll-mt-44 xl:scroll-mt-24">
          {children}
        </main>
      </div>
      <SiteFooter />
    </div>
  )
}
