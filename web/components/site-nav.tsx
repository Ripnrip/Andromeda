import { SoundLink } from "./sound-link"
import { Wordmark } from "./wordmark"
import { SoundToggle } from "./sound-toggle"
import { ThemeToggle } from "./theme-toggle"

const LINKS = [
  { href: "/lessons", label: "Lessons" },
  { href: "/#pillars", label: "Six pillars" },
  { href: "/#curtain", label: "Curtain" },
  { href: "/#status", label: "Status" },
  { href: "/#story", label: "Our story" },
  { href: "/#roadmap", label: "Roadmap" },
]

const FOCUS = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background"

/** Keep product navigation available at every width, including lesson detail routes. */
export function SiteNav({ activeSection }: { activeSection?: "lessons" } = {}) {
  return (
    <header className="sticky top-0 z-50 border-b border-border/60 bg-background/95 backdrop-blur-xl">
      <nav aria-label="Primary" className="mx-auto max-w-6xl px-6">
        <div className="flex min-h-16 flex-wrap items-center justify-between gap-3 py-3">
          <SoundLink href="/" aria-label="Andromeda home" className={`inline-flex min-h-11 shrink-0 items-center gap-2.5 rounded-lg ${FOCUS}`}>
            <Wordmark size="sm" />
            <span className="hidden rounded-full border border-partial/40 bg-partial/10 px-2 py-0.5 font-mono text-[10px] uppercase tracking-wider text-partial sm:inline xl:hidden">
              Coming soon
            </span>
          </SoundLink>
          <div className="hidden items-center gap-0.5 xl:flex">
            {LINKS.map((link) => (
              <SoundLink key={link.href} href={link.href} aria-current={activeSection === "lessons" && link.href === "/lessons" ? "page" : undefined} className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm hover:bg-secondary hover:text-foreground ${activeSection === "lessons" && link.href === "/lessons" ? "bg-secondary text-foreground" : "text-muted-foreground"} ${FOCUS}`}>
                {link.label}
              </SoundLink>
            ))}
          </div>
          <div className="flex shrink-0 items-center gap-2 [&_button]:min-h-11 [&_button]:min-w-11 [&_button]:focus-visible:outline-none [&_button]:focus-visible:ring-2 [&_button]:focus-visible:ring-ring motion-reduce:[&_svg]:transition-none">
            <SoundToggle />
            <ThemeToggle />
            <SoundLink href="/#waitlist" className={`hidden min-h-11 items-center rounded-xl bg-primary px-4 py-3 text-sm font-medium text-primary-foreground sm:inline-flex ${FOCUS}`}>
              Request access
            </SoundLink>
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-1 border-t border-border/60 py-2 xl:hidden">
          {LINKS.map((link) => (
            <SoundLink key={link.href} href={link.href} aria-current={activeSection === "lessons" && link.href === "/lessons" ? "page" : undefined} className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm hover:bg-secondary hover:text-foreground ${activeSection === "lessons" && link.href === "/lessons" ? "bg-secondary text-foreground" : "text-muted-foreground"} ${FOCUS}`}>
              {link.label}
            </SoundLink>
          ))}
          <SoundLink href="/#waitlist" className={`inline-flex min-h-11 items-center rounded-lg px-3 py-2 text-sm font-medium text-primary sm:hidden ${FOCUS}`}>
            Request access
          </SoundLink>
        </div>
      </nav>
    </header>
  )
}
