import type { Status } from "./pillars"

/** Date of the canonical resource release, not a runtime health or readiness claim. */
export const LESSON_RESOURCE_RELEASE = { date: "2026-11-30", label: "30 November 2026" } as const

export type LessonKind = "canon" | "gate" | "template" | "ui" | "diagram" | "case-study"

export type LessonDownload = {
  label: string
  href: string
  filename?: string
}

export type Lesson = {
  slug: string
  title: string
  eyebrow: string
  summary: string
  kind: LessonKind
  status: Status
  github?: string
  downloads: LessonDownload[]
}

export const KIND_LABEL: Record<LessonKind, string> = {
  canon: "Canon",
  gate: "Review gate",
  template: "Template",
  ui: "UI",
  diagram: "Diagram",
  "case-study": "Case study",
}

// One download contract for the catalog, lesson actions, and shipped pack.
export const LESSON_DOWNLOADS = {
  reviewGate: { label: "swift-review-gate.zip", href: "/api/lessons/download?artifact=swift-review-gate", filename: "swift-review-gate.zip" },
  swiftCanon: { label: "swift-canon.zip", href: "/api/lessons/download?artifact=swift-canon", filename: "swift-canon.zip" },
  antiPatterns: { label: "anti-patterns.md", href: "/lessons/pack/anti-patterns.md", filename: "anti-patterns.md" },
  prTemplate: { label: "PULL_REQUEST_TEMPLATE.md", href: "/api/lessons/download?artifact=PR%20template", filename: "PULL_REQUEST_TEMPLATE.md" },
  appControl: { label: "app-control.md", href: "/api/lessons/download?artifact=app-control", filename: "app-control.md" },
  uiDesign: { label: "swift-ui-design-resource.md", href: "/lessons/pack/swift-ui-design-resource.md", filename: "swift-ui-design-resource.md" },
  diagrams: { label: "sequence-diagram.mmd", href: "/lessons/pack/sequence-diagram.mmd", filename: "sequence-diagram.mmd" },
  engineeringKit: { label: "Swift engineering kit · 2026-11-30", href: "/lessons/pack/swift-engineering-kit-2026-11-30.zip", filename: "swift-engineering-kit-2026-11-30.zip" },
  projectCanon: { label: "swift-skill.zip", href: "/lessons/pack/swift-skill.zip", filename: "swift-skill.zip" },
  bestPractices: { label: "best-practices.md", href: "/lessons/pack/best-practices.md", filename: "best-practices.md" },
} satisfies Record<string, LessonDownload>

export const LESSON_PACK: LessonDownload[] = [
  ...Object.values(LESSON_DOWNLOADS),
  { label: "swift-review-gate.md", href: "/lessons/pack/swift-review-gate.md", filename: "swift-review-gate.md" },
  { label: "swift-canon.md", href: "/lessons/pack/swift-canon.md", filename: "swift-canon.md" },
  { label: "README.md", href: "/lessons/pack/README.md", filename: "README.md" },
]

export const LESSONS: Lesson[] = [
  {
    slug: "review-gate",
    title: "15-question review gate",
    eyebrow: "Merge contract",
    summary:
      "The Swift review questionnaire. Six questions are merge blockers. The other nine need an explicit answer or justified N/A. Use it while you work, then again on the PR.",
    kind: "gate",
    status: "shipped",
    github: "https://github.com/Ripnrip/Andromeda/tree/main/.claude/skills/swift-review-gate",
    downloads: [
      LESSON_DOWNLOADS.reviewGate,
    ],
  },
  {
    slug: "swift-canon",
    title: "Swift Canon",
    eyebrow: "Implementation law",
    summary:
      "Project-agnostic Swift 6 craft: concurrency, enums, logging, SwiftUI, snapshots, TCA, Hummingbird, review discipline. References live next to the skill.",
    kind: "canon",
    status: "shipped",
    github: "https://github.com/Ripnrip/Andromeda/tree/main/.claude/skills/swift-canon",
    downloads: [
      LESSON_DOWNLOADS.swiftCanon,
    ],
  },
  {
    slug: "anti-patterns",
    title: "Anti-patterns",
    eyebrow: "Normative exhibits",
    summary:
      "Real code that shipped or nearly shipped. Each exhibit is the failing shape, why it fails review, and the replacement. Numbers continue as scars land.",
    kind: "canon",
    status: "shipped",
    github:
      "https://github.com/Ripnrip/Andromeda/blob/main/.claude/skills/swift-canon/references/anti-patterns.md",
    downloads: [
      LESSON_DOWNLOADS.antiPatterns,
    ],
  },
  {
    slug: "pr-template",
    title: "PR template",
    eyebrow: "What every PR opens with",
    summary:
      "Sequence/flow diagrams and relevant visual evidence belong on the PR. All 15 review questions are included: six merge blockers and nine explicit judgment answers.",
    kind: "template",
    status: "shipped",
    github: "https://github.com/Ripnrip/Andromeda/blob/main/.github/PULL_REQUEST_TEMPLATE.md",
    downloads: [
      LESSON_DOWNLOADS.prTemplate,
    ],
  },
  {
    slug: "andromedaui",
    title: "AndromedaUI",
    eyebrow: "Component library",
    summary:
      "Instrumentable primitives on shared design tokens. Caller-supplied identifiers, no networking inside GlassCard. Previews and snapshots exist — App Control is the headed-drive half.",
    kind: "ui",
    status: "partial",
    github: "https://github.com/Ripnrip/Andromeda/tree/main/Packages/AndromedaUI",
    downloads: [],
  },
  {
    slug: "app-control",
    title: "App Control",
    eyebrow: "Drivable UI",
    summary:
      "Not the product Control Plane. HUD loopback plane: identifiers, GET /state, POST /action, GET /screenshot, triple lock. Same methods the buttons call. Env-gated — never a second public host.",
    kind: "ui",
    status: "partial",
    github: "https://github.com/Ripnrip/Andromeda/blob/main/docs/APP-CONTROL-HUD.md",
    downloads: [
      LESSON_DOWNLOADS.appControl,
    ],
  },
  {
    slug: "swift-ui-design",
    title: "Swift & Apple UI design",
    eyebrow: "Native craft standard",
    summary:
      "Unified design resource for native surfaces: drivable UI, Inject hot reload, previews, SF Symbols/typography, Swift canon, and the 15-question gate — without AI slop.",
    kind: "canon",
    status: "shipped",
    github: "https://github.com/Ripnrip/Andromeda/blob/main/docs/SWIFT-UI-DESIGN-RESOURCE.md",
    downloads: [
      LESSON_DOWNLOADS.uiDesign,
    ],
  },
  {
    slug: "claude-mem-for-all",
    title: "claude-mem-for-all",
    eyebrow: "Cross-agent memory",
    summary:
      "Persistent context for every coding agent — Claude Code, Codex, Cursor, Gemini, OpenClaw, Copilot — from one hook core. Swift Darwin dispatch moat, plugin discovery with SemVer, project-identity resolution. 533/533 tests, proven non-virgin recall (1,540 observations). The repo is the pack.",
    kind: "case-study",
    status: "shipped",
    github: "https://github.com/Ripnrip/claude-mem-for-all",
    downloads: [
      {
        label: "github.com/Ripnrip/claude-mem-for-all",
        href: "https://github.com/Ripnrip/claude-mem-for-all",
      },
    ],
  },
  {
    slug: "diagrams",
    title: "Sequence diagrams",
    eyebrow: "Behavioral proof",
    summary:
      "Every behavioral PR carries a mermaid sequence/flow/state diagram of what it does, rendered to an image for review. Snapshots prove look. Diagrams prove drive.",
    kind: "diagram",
    status: "shipped",
    downloads: [
      LESSON_DOWNLOADS.diagrams,
    ],
  },
]

/** Look up only catalogued lesson slugs; unknown routes remain not found. */
export function lessonBySlug(slug: string): Lesson | undefined {
  return LESSONS.find((l) => l.slug === slug)
}

/** Plain-text projection of the canonical questions; these tiers describe review policy, not hook enforcement. */
export const GATE_QUESTIONS: {
  id: string
  title: string
  body: string
  blocker: boolean
  tier: "blocker" | "judgment"
  group: string
}[] = [
  {
    id: "Q1",
    group: "Type & expression",
    title: "Enums over magic strings",
    blocker: true,
    tier: "blocker",
    body: "Model closed sets as enums with exhaustive switches; use CaseIterable where tests should enumerate cases. Keep genuinely open input explicit at a typed boundary.",
  },
  {
    id: "Q2",
    group: "Type & expression",
    title: "Codable on the wire",
    blocker: true,
    tier: "blocker",
    body: "Encode production frames and valid fixtures from typed DTOs; preserve required explicit null members and test presence separately from absence. Use sorted output or a specified canonical writer only when ordering or exact bytes are contractual. Deliberately malformed raw fixtures and independent byte-oracle fixtures remain valid.",
  },
  {
    id: "Q3",
    group: "Type & expression",
    title: "Smallest clear expression",
    blocker: false,
    tier: "judgment",
    body: "Make functions versus properties honest about cost; choose switch, guard let, if let, and for case let for their actual intent. Surface I/O failures as typed errors or Result, not silent zero values.",
  },
  {
    id: "Q4",
    group: "Type & expression",
    title: "Protocol vs enum — the right tool",
    blocker: false,
    tier: "judgment",
    body: "Use protocols where implementations genuinely vary or tests need an effect boundary; model finite variation with enums rather than a protocol hierarchy.",
  },
  {
    id: "Q5",
    group: "Type & expression",
    title: "Functional Swift where it fits",
    blocker: false,
    tier: "judgment",
    body: "Use map/compactMap/flatMap/reduce for pure collection transforms; keep streaming or side-effecting loops when collecting would allocate, delay results, or hide effects.",
  },
  {
    id: "Q6",
    group: "Concurrency & streams",
    title: "Actors / Sendable",
    blocker: true,
    tier: "blocker",
    body: "Isolate shared mutable state with actors or a justified synchronization invariant; require compiler-checked Sendable across isolation boundaries where needed. Justify every @unchecked Sendable in writing.",
  },
  {
    id: "Q7",
    group: "Concurrency & streams",
    title: "Smallest honest lifetime model",
    blocker: false,
    tier: "judgment",
    body: "Choose value, one-shot async function, or AsyncSequence to match the real lifetime; support cancellation and termination for streams. Use Combine only at real publisher boundaries.",
  },
  {
    id: "Q8",
    group: "Observability & security",
    title: "Emoji telemetry at every decision point",
    blocker: true,
    tier: "blocker",
    body: "Emit privacy-safe typed events with consistent glyphs through one event surface for meaningful decisions; bridge to os.Logger and external observability where required. Glyphs supplement structured metadata, not replace it.",
  },
  {
    id: "Q9",
    group: "Observability & security",
    title: "Secrets & data posture",
    blocker: true,
    tier: "blocker",
    body: "Use typed environment allowlists rather than ambient inheritance; authorize before privileged side effects; keep PII and secrets out of logs and mirrors. Use the approved secret boundary, and report an unavailable broker rather than claiming it shipped.",
  },
  {
    id: "Q10",
    group: "UI",
    title: "Xcode Previews",
    blocker: false,
    tier: "judgment",
    body: "Cover new or changed UI states: loading, empty, error, long content, Dynamic Type, and dark mode where applicable; use preview-parity checks where the repository has them.",
  },
  {
    id: "Q11",
    group: "UI",
    title: "Snapshot tests",
    blocker: false,
    tier: "judgment",
    body: "Prove relevant rendering regressions with deterministic snapshots and inspect non-void evidence. Record committed baselines in the required CI environment; do not run snapshots for pure docs or nonvisual changes.",
  },
  {
    id: "Q12",
    group: "UI",
    title: "Interaction feedback",
    blocker: false,
    tier: "judgment",
    body: "Provide intentional, platform-appropriate haptics for meaningful interactions, accessibility labels, and honest live states; respect Reduce Motion and available input methods.",
  },
  {
    id: "Q13",
    group: "Quality",
    title: "Performance",
    blocker: false,
    tier: "judgment",
    body: "Keep hot paths allocation-conscious, use deltas/cursors rather than unnecessary full copies, avoid synchronous I/O on UI/main or timeline execution, and check for accidental quadratic work.",
  },
  {
    id: "Q14",
    group: "Quality",
    title: "Contract-scoped exhaustive proof",
    blocker: true,
    tier: "blocker",
    body: "Enumerate affected contracts and prove relevant cases with the smallest focused check once; use CaseIterable and typed fixture builders where applicable. Behavioral changes need a rendered sequence/flow diagram; UI changes need a gallery; changed critical E2E paths need actual execution receipts. Record commands, results, and gaps without claiming unrelated suites passed.",
  },
  {
    id: "Q15",
    group: "Quality",
    title: "Better shape?",
    blocker: false,
    tier: "judgment",
    body: "Ask whether a simpler API with fewer types or less indirection still satisfies Q1–Q14; explain the chosen shape and trade-offs in the PR.",
  },
]

export const EXHIBITS: { id: string; title: string; note?: string }[] = [
  { id: "1", title: "Hand-rolled dynamic JSON where the protocol is closed" },
  { id: "2", title: "Ad-hoc child-process plumbing around Process" },
  { id: "3", title: "Awaiting exit before draining child pipes" },
  { id: "4", title: "Per-byte AsyncBytes iteration for bulk pipe reads" },
  { id: "5", title: "Hand-rolled encode(to:) to keep one key null" },
  { id: "6", title: "Enum labels built by rawValue concatenation" },
  { id: "7", title: "A .task-gated “settled” state that renders void" },
  { id: "8", title: "Lazy containers for fixed, small collections" },
  { id: "9", title: "@_nonSendable(_assumed) types crossing isolation" },
  { id: "10", title: "A tolerant record lane re-shipping committed files as fresh" },
  { id: "12", title: "Snapshot fixtures with unpinned randomness or reveal states", note: "Historical number retained; pin data and settled state before the relevant render." },
  { id: "11", title: "The Go-shaped actor — porting another language’s structure" },
  {
    id: "13",
    title: "Assuming default JSONEncoder output is canonical wire bytes",
    note: "PR #75 is historical evidence about unspecified ordering. Pin an actual byte contract; bounded repeats are for a demonstrated stability gap, not a blanket suite rule.",
  },
  {
    id: "14",
    title: "xcodegen regen wipes hand-edited entitlements",
    note: "Author generated files in project.yml. sim-green ≠ device-green for entitlement-class bugs.",
  },
]

export const CANON_REFERENCES = [
  { file: "best-practices.md", use: "Dated checklist and stable-release context" },
  { file: "anti-patterns.md", use: "Read before writing" },
  { file: "functional-swift.md", use: "Pure core, effect shell" },
  { file: "concurrency.md", use: "Sendable, actors, streams" },
  { file: "enum-design.md", use: "Exhaustive switch discipline" },
  { file: "logging.md", use: "os.Logger + emoji events" },
  { file: "typography.md", use: "SF Pro, native hierarchy" },
  { file: "tca.md", use: "Complex state" },
  { file: "swiftui-state.md", use: "@Observable clients" },
  { file: "swiftui-views.md", use: "Compose views" },
  { file: "previews.md", use: "State matrix before full builds" },
  { file: "testing.md", use: "Unit + snapshot + TestStore" },
  { file: "review-canon.md", use: "PR / scope / merge law" },
  { file: "dependency-injection.md", use: "Protocol boundaries" },
  { file: "accessibility.md", use: "VoiceOver, Dynamic Type" },
  { file: "animations.md", use: "Motion, transitions" },
  { file: "motion-haptics.md", use: "Haptics + Reduce Motion" },
  { file: "macos-patterns.md", use: "MenuBarExtra, HUD windows" },
  { file: "hummingbird.md", use: "Server routes" },
  { file: "openapi-server.md", use: "Generated boundaries" },
  { file: "animated-components.md", use: "Reuse settled, accessible motion components" },
  { file: "cli-and-process.md", use: "Owned subprocesses, deadlines and bounded cleanup" },
  { file: "combine.md", use: "Legacy publisher boundaries and cancellation" },
  { file: "eventkit-productivity.md", use: "Authorized calendar and reminder lifecycles" },
  { file: "latest-apis.md", use: "Compiler, SDK and runtime availability" },
  { file: "liquid-glass.md", use: "Scoped system and custom material guidance" },
  { file: "modern-swift.md", use: "Language mode and isolation opt-ins" },
  { file: "opentelemetry.md", use: "Privacy-safe bounded telemetry export" },
  { file: "platform-extensions.md", use: "App Intents, widgets, tips and extensions" },
  { file: "spm.md", use: "Package boundaries and version-scoped builds" },
]

export const NAMING_SPLIT = [
  {
    name: "Product Control Plane",
    meaning: "The six-pillar Andromeda window / capability curtain. Real product surface.",
  },
  {
    name: "App Control",
    meaning:
      "Debug/test drivability: identifiers + /state /action /screenshot. Env-gated, loopback, not a second product server.",
  },
]
