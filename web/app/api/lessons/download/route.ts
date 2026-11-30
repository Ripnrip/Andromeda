import { readFile } from "node:fs/promises"
import path from "node:path"
import { NextResponse } from "next/server"

export const runtime = "nodejs"

// Fixed build artifacts are traced into the deployment; no repository-parent reads
// or runtime archive subprocesses are needed by this public download endpoint.
const BUNDLES = path.join(process.cwd(), "app/api/lessons/download/bundles")
const ARTIFACTS = {
  "swift-review-gate": {
    file: "swift-review-gate.zip",
    type: "application/zip",
    filename: "swift-review-gate.zip",
  },
  "swift-canon": {
    file: "swift-canon.zip",
    type: "application/zip",
    filename: "swift-canon.zip",
  },
  "PR template": {
    file: "PULL_REQUEST_TEMPLATE.md",
    type: "text/markdown; charset=utf-8",
    filename: "PULL_REQUEST_TEMPLATE.md",
  },
  "app-control": {
    file: "app-control.md",
    type: "text/markdown; charset=utf-8",
    filename: "app-control.md",
  },
} as const

type ArtifactName = keyof typeof ARTIFACTS

type DownloadEvent = "rejected" | "served" | "missing" | "failed"
const EVENTS = {
  rejected: { glyph: "🚫", name: "lessons.download.rejected", summary: "Unknown artifact rejected." },
  served: { glyph: "📦", name: "lessons.download.served", summary: "Published artifact served." },
  missing: { glyph: "⚠️", name: "lessons.download.missing", summary: "Published artifact is missing from this build." },
  failed: { glyph: "❌", name: "lessons.download.failed", summary: "Published artifact could not be read." },
} satisfies Record<DownloadEvent, { glyph: string; name: string; summary: string }>

/** Emits only fixed decision metadata, never request values, paths or error objects. */
function record(event: DownloadEvent) {
  const metadata = EVENTS[event]
  const message = `${metadata.glyph} ${metadata.name}: ${metadata.summary}`
  if (event === "failed") console.error(message)
  else if (event === "missing") console.warn(message)
  else console.info(message)
}

/** Checks own membership so prototype keys cannot select an arbitrary artifact. */
function isArtifactName(name: string): name is ArtifactName {
  return Object.hasOwn(ARTIFACTS, name)
}

/** Serves one fixed deploy-local bundle, preserving bytes and safe response metadata. */
export async function GET(request: Request) {
  const name = new URL(request.url).searchParams.get("artifact") ?? ""
  if (!isArtifactName(name)) {
    record("rejected")
    return NextResponse.json(
      { error: "unknown artifact", available: Object.keys(ARTIFACTS) },
      { status: 404 },
    )
  }

  const artifact = ARTIFACTS[name]
  try {
    const bytes = await readFile(path.join(BUNDLES, artifact.file))
    record("served")
    return new NextResponse(new Uint8Array(bytes), {
      status: 200,
      headers: {
        "Content-Type": artifact.type,
        "Content-Disposition": `attachment; filename="${artifact.filename}"`,
        "Content-Length": String(bytes.byteLength),
        "Cache-Control": "public, max-age=3600",
        "X-Content-Type-Options": "nosniff",
      },
    })
  } catch (error) {
    const missing = error instanceof Error && "code" in error && error.code === "ENOENT"
    record(missing ? "missing" : "failed")
    return NextResponse.json(
      { error: missing ? "artifact not present in this build" : "download unavailable" },
      { status: missing ? 404 : 500 },
    )
  }
}
