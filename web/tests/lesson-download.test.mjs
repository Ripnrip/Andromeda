import assert from "node:assert/strict"
import { readFile, readdir } from "node:fs/promises"
import path from "node:path"
import { createRequire } from "node:module"
import { fileURLToPath } from "node:url"
import vm from "node:vm"
import test from "node:test"

const require = createRequire(import.meta.url)
const ts = require("typescript")
const web = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..")
const root = path.resolve(web, "..")
const bundleRoot = path.join(web, "app/api/lessons/download/bundles")
const source = await readFile(path.join(web, "app/api/lessons/download/route.ts"), "utf8")
const compiled = ts.transpileModule(`${source}\nexport { ARTIFACTS }\n`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
}).outputText
const fixtures = {
  "swift-canon": { file: "swift-canon.zip", type: "application/zip" },
  "swift-review-gate": { file: "swift-review-gate.zip", type: "application/zip" },
  "PR template": { file: "PULL_REQUEST_TEMPLATE.md", type: "text/markdown; charset=utf-8" },
  "app-control": { file: "app-control.md", type: "text/markdown; charset=utf-8" },
}

/** Independently specifies the public export; encoded members must equal this complete projection. */
function publicProjection(bytes) {
  return Buffer.from(bytes.toString("utf8")
    .replace(/~\/Developer\/([A-Za-z0-9._-]+)/g, "<local-checkout>/$1")
    .replace(/~\/[A-Za-z0-9._-]+\/[A-Za-z0-9._/-]*proof[A-Za-z0-9._/-]*/g, "<local-proof-output>/"))
}

/** Executes the shipped handler with only its filesystem boundary substituted for failure proof. */
function handler(reader) {
  const exports = {}
  const events = []
  vm.runInNewContext(compiled, {
    exports, Error, Uint8Array, URL, console: {
      info: (message) => events.push(message), warn: (message) => events.push(message), error: (message) => events.push(message),
    },
    process: { cwd: () => "/isolated-web-app" },
    require: (name) => name === "node:fs/promises" ? { readFile: reader } : require(name),
  }, { filename: "lesson-download-route.cjs" })
  return { ...exports, events }
}

/** Builds encoded requests rather than interpolating potentially malformed query values. */
function request(name) {
  const url = new URL("http://localhost/api/lessons/download")
  if (name !== null) url.searchParams.set("artifact", name)
  return new Request(url)
}

// Enumerating the actual route map makes an added artifact fail until a byte/MIME fixture exists.
test("every fixed artifact serves identical bytes, correct headers and bounded local paths", async (t) => {
  const actual = handler(() => { throw new Error("unexpected read") }).ARTIFACTS
  assert.deepEqual(Object.keys(actual).sort(), Object.keys(fixtures).sort())
  for (const name of Object.keys(actual)) {
    await t.test(name, async () => {
      const fixture = fixtures[name]
      const bytes = await readFile(path.join(bundleRoot, fixture.file))
      const reads = []
      const route = handler(async (file) => { reads.push(file); return bytes })
      const response = await route.GET(request(name))
      assert.equal(response.status, 200)
      assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes)
      assert.equal(response.headers.get("content-type"), fixture.type)
      assert.equal(response.headers.get("content-disposition"), `attachment; filename="${fixture.file}"`)
      assert.equal(response.headers.get("content-length"), String(bytes.length))
      assert.equal(response.headers.get("cache-control"), "public, max-age=3600")
      assert.equal(response.headers.get("x-content-type-options"), "nosniff")
      assert.deepEqual(reads, [path.join("/isolated-web-app/app/api/lessons/download/bundles", fixture.file)])
      assert.match(route.events.join("\n"), /lessons\.download\.served/)
      assert.ok(!route.events.join("\n").includes(fixture.file))
    })
  }
})

// Prototype and traversal cases must reject BEFORE filesystem access, not merely error during it.
for (const name of [null, "", "unknown", "constructor", "__proto__", "toString", "hasOwnProperty", "../../private", "%2e%2e%2fprivate"]) {
  test(`rejects ${name === null ? "missing query" : JSON.stringify(name)} without filesystem access`, async () => {
    let reads = 0
    const route = handler(() => { reads++; throw new Error("must not read") })
    const response = await route.GET(request(name))
    assert.equal(response.status, 404)
    assert.deepEqual(await response.json(), { error: "unknown artifact", available: Object.keys(fixtures).reverse().sort((a, b) => Object.keys(route.ARTIFACTS).indexOf(a) - Object.keys(route.ARTIFACTS).indexOf(b)) })
    assert.equal(reads, 0)
    assert.match(route.events.join("\n"), /lessons\.download\.rejected/)
    if (name) assert.ok(!route.events.join("\n").includes(name))
  })
}

// Missing deploy assets preserve the prior 404 contract; other I/O failures remain observable 500s.
for (const code of ["ENOENT", "EACCES", "EIO"]) {
  test(`handles ${code} without leaking paths or error text`, async () => {
    const route = handler(async () => { throw Object.assign(new Error("private fixture detail"), { code }) })
    const response = await route.GET(request("swift-canon"))
    assert.equal(response.status, code === "ENOENT" ? 404 : 500)
    assert.deepEqual(await response.json(), { error: code === "ENOENT" ? "artifact not present in this build" : "download unavailable" })
    assert.match(route.events.join("\n"), code === "ENOENT" ? /lessons\.download\.missing/ : /lessons\.download\.failed/)
    assert.ok(!route.events.join("\n").includes("private fixture detail"))
    assert.ok(!route.events.join("\n").includes(code))
  })
}

test("opaque filesystem failures are handled rather than thrown", async () => {
  const route = handler(async () => { throw null })
  assert.equal((await route.GET(request("PR template"))).status, 500)
})

/** Lists regular Markdown sources exactly as the Swift bundle builder does. */
async function markdownFiles(directory) {
  const result = []
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    if (entry.name.startsWith(".")) continue
    const file = path.join(directory, entry.name)
    if (entry.isDirectory()) result.push(...await markdownFiles(file))
    else if (entry.isFile() && entry.name.endsWith(".md")) result.push(file)
  }
  return result.sort()
}

// ZIP framing is decoded, not trusted from filename or PK magic; every member equals current source.
for (const skill of ["swift-canon", "swift-review-gate"]) {
  test(`${skill} ZIP is canonical, deterministic and identical in API/static locations`, async () => {
    const archive = await readFile(path.join(bundleRoot, `${skill}.zip`))
    assert.deepEqual(archive, await readFile(path.join(web, "public/lessons/pack", `${skill}.zip`)))
    const actualNames = []
    let offset = 0
    while (archive.readUInt32LE(offset) === 0x04034b50) {
      assert.equal(archive.readUInt16LE(offset + 6), 0x0800)
      assert.equal(archive.readUInt16LE(offset + 8), 0)
      assert.equal(archive.readUInt16LE(offset + 10), 0)
      assert.equal(archive.readUInt16LE(offset + 12), 0x0021)
      const length = archive.readUInt32LE(offset + 18)
      const nameLength = archive.readUInt16LE(offset + 26)
      const extraLength = archive.readUInt16LE(offset + 28)
      const name = archive.subarray(offset + 30, offset + 30 + nameLength).toString("utf8")
      assert.ok(!name.startsWith("/"))
      assert.ok(!name.split("/").includes(".."))
      const bodyOffset = offset + 30 + nameLength + extraLength
      const member = archive.subarray(bodyOffset, bodyOffset + length)
      assert.deepEqual(member, publicProjection(await readFile(path.join(root, name))))
      assert.doesNotMatch(member.toString("utf8"), /~\/Developer\/|~\/[A-Za-z0-9._-]+\/[^\s`]*proof/)
      actualNames.push(name)
      offset = bodyOffset + length
    }
    assert.equal(archive.readUInt32LE(offset), 0x02014b50)
    const expectedNames = (await markdownFiles(path.join(root, ".claude/skills", skill))).map((file) => path.relative(root, file))
    assert.deepEqual(actualNames, expectedNames)
  })
}

test("downloadable Markdown and PR format mirror their canonical public sources", async () => {
  const pack = path.join(web, "public/lessons/pack")
  assert.deepEqual(await readFile(path.join(bundleRoot, "PULL_REQUEST_TEMPLATE.md")), await readFile(path.join(root, ".github/PULL_REQUEST_TEMPLATE.md")))
  assert.deepEqual(await readFile(path.join(pack, "PULL_REQUEST_TEMPLATE.md")), await readFile(path.join(root, ".github/PULL_REQUEST_TEMPLATE.md")))
  assert.deepEqual(await readFile(path.join(bundleRoot, "app-control.md")), await readFile(path.join(pack, "app-control.md")))
  for (const skill of ["swift-canon", "swift-review-gate"]) {
    assert.deepEqual(await readFile(path.join(pack, `${skill}.md`)), publicProjection(await readFile(path.join(root, ".claude/skills", skill, "SKILL.md"))))
  }
})

// Positive controls prevent an export from silently dropping useful install paths or reference bytes.
test("public projection replaces workspace/proof examples and preserves generic skill installation", () => {
  const fixture = Buffer.from("~/Developer/SampleProject and ~/sample-assets/sample-proof/ and ~/.agents/skills/swift-canon")
  assert.equal(publicProjection(fixture).toString("utf8"), "<local-checkout>/SampleProject and <local-proof-output>/ and ~/.agents/skills/swift-canon")
})

test("deployment tracing includes every allowlisted bundle and no parent-directory runtime archive exists", async () => {
  const configuration = (await import(path.join(web, "next.config.mjs"))).default
  assert.deepEqual(configuration.outputFileTracingIncludes["/api/lessons/download"], ["./app/api/lessons/download/bundles/**/*"])
  assert.ok(!source.includes("child_process"))
  assert.ok(!source.includes("execFile"))
  assert.ok(!source.includes("REPO_ROOT"))
})

/** Independently decodes stored ZIP members and rejects unsafe, duplicate or unordered names. */
function storedMembers(archive) {
  const members = new Map()
  let offset = 0
  while (offset + 30 <= archive.length && archive.readUInt32LE(offset) === 0x04034b50) {
    assert.equal(archive.readUInt16LE(offset + 6), 0x0800)
    assert.equal(archive.readUInt16LE(offset + 8), 0)
    assert.equal(archive.readUInt16LE(offset + 10), 0)
    assert.equal(archive.readUInt16LE(offset + 12), 0x0021)
    const size = archive.readUInt32LE(offset + 18)
    assert.equal(archive.readUInt32LE(offset + 22), size)
    const nameLength = archive.readUInt16LE(offset + 26)
    const extraLength = archive.readUInt16LE(offset + 28)
    const bodyOffset = offset + 30 + nameLength + extraLength
    assert.ok(bodyOffset + size <= archive.length)
    const name = archive.subarray(offset + 30, offset + 30 + nameLength).toString("utf8")
    assert.ok(!name.startsWith("/") && !name.split("/").includes(".."))
    assert.ok(!members.has(name), `duplicate member: ${name}`)
    members.set(name, archive.subarray(bodyOffset, bodyOffset + size))
    offset = bodyOffset + size
  }
  assert.ok(offset + 4 <= archive.length)
  assert.equal(archive.readUInt32LE(offset), 0x02014b50)
  assert.deepEqual([...members.keys()], [...members.keys()].sort())
  return members
}

// The overlay is a complete static export, not a new arbitrary-file API capability.
test("project overlay preserves every reference and its public-safe source bytes", async () => {
  const pack = path.join(web, "public/lessons/pack")
  const members = storedMembers(await readFile(path.join(pack, "swift-skill.zip")))
  const expected = (await markdownFiles(path.join(root, ".claude/skills/swift-skill"))).map((file) => path.relative(root, file))
  assert.deepEqual([...members.keys()], expected)
  for (const [name, bytes] of members) assert.deepEqual(bytes, publicProjection(await readFile(path.join(root, name))))
  assert.deepEqual(await readFile(path.join(pack, "swift-skill.md")), publicProjection(await readFile(path.join(root, ".claude/skills/swift-skill/SKILL.md"))))
  assert.ok(!Object.hasOwn(handler(() => { throw new Error("unexpected read") }).ARTIFACTS, "swift-skill"))
})

// Complete member equality, dated bodies and full question text are the release contracts.
test("dated engineering kit is complete and Q1–Q15 stays synchronized with all review owners and the website", async () => {
  const pack = path.join(web, "public/lessons/pack")
  const members = storedMembers(await readFile(path.join(pack, "swift-engineering-kit-2026-11-30.zip")))
  const expected = new Map()
  for (const skill of ["swift-canon", "swift-review-gate", "swift-skill"]) {
    for (const file of await markdownFiles(path.join(root, ".claude/skills", skill))) {
      expected.set(path.relative(root, file), publicProjection(await readFile(file)))
    }
  }
  expected.set(".github/PULL_REQUEST_TEMPLATE.md", await readFile(path.join(root, ".github/PULL_REQUEST_TEMPLATE.md")))
  for (const name of ["README.md", "best-practices.md", "app-control.md", "swift-ui-design-resource.md", "sequence-diagram.mmd"]) {
    expected.set(name, publicProjection(await readFile(path.join(pack, name))))
  }
  assert.deepEqual([...members.keys()], [...expected.keys(), "RESOURCE-RELEASE.md"].sort())
  for (const [name, bytes] of expected) {
    assert.deepEqual(members.get(name), bytes)
    assert.match(bytes.toString("utf8"), /Updated: 2026-11-30/, `missing release metadata: ${name}`)
  }
  assert.match(members.get("RESOURCE-RELEASE.md").toString("utf8"), /Updated: 2026-11-30/)
  assert.deepEqual(await readFile(path.join(pack, "best-practices.md")), publicProjection(await readFile(path.join(root, ".claude/skills/swift-canon/references/best-practices.md"))))
  const owners = [".claude/skills/swift-review-gate/SKILL.md", ".claude/skills/swift-canon/references/review-canon.md", ".github/PULL_REQUEST_TEMPLATE.md"]
  const questions = []
  for (const owner of owners) {
    const text = (await readFile(path.join(root, owner))).toString("utf8")
    const entries = [...text.matchAll(/\*\*Q(\d{1,2})\.[^\n]+/g)].map((match) => [Number(match[1]), match[0]]).sort((a, b) => a[0] - b[0])
    assert.deepEqual(entries.map(([number]) => number), Array.from({ length: 15 }, (_, index) => index + 1))
    questions.push(entries)
  }
  assert.deepEqual(questions[1], questions[0])
  assert.deepEqual(questions[2], questions[0])
  const template = (await readFile(path.join(root, owners[2]))).toString("utf8")
  assert.equal((template.match(/^  - Answer:/gm) ?? []).length, 15)
  const blocking = template.split("### Six blocking questions")[1].split("### Nine judgment questions")[0]
  assert.deepEqual([...blocking.matchAll(/\*\*Q(\d+)\./g)].map((match) => Number(match[1])), [1, 2, 6, 8, 9, 14])
  // Execute the shipped pure metadata module; compare its intentional plain-text projection.
  const metadata = ts.transpileModule(await readFile(path.join(web, "lib/lessons.ts"), "utf8"), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  }).outputText
  const exported = {}
  vm.runInNewContext(metadata, { exports: exported }, { filename: "lesson-metadata.cjs" })
  const websiteQuestions = Array.from(exported.GATE_QUESTIONS, (question) => [Number(question.id.slice(1)), `**${question.id}. ${question.title}${question.title.endsWith("?") ? "" : "."}** ${question.body}`])
  assert.deepEqual(websiteQuestions, questions[0].map(([number, text]) => [number, text.replaceAll("`", "")]))
  assert.deepEqual(Array.from(exported.GATE_QUESTIONS).filter((question) => question.blocker).map((question) => Number(question.id.slice(1))), [1, 2, 6, 8, 9, 14])
  assert.equal(exported.LESSON_RESOURCE_RELEASE.date, "2026-11-30")
  const references = (await markdownFiles(path.join(root, ".claude/skills/swift-canon/references"))).map((file) => path.basename(file)).sort()
  assert.deepEqual(Array.from(exported.CANON_REFERENCES, (reference) => reference.file).sort(), references)
  const exhibits = (await readFile(path.join(root, ".claude/skills/swift-canon/references/anti-patterns.md"))).toString("utf8")
  assert.deepEqual(Array.from(exported.EXHIBITS, (exhibit) => exhibit.id), [...exhibits.matchAll(/^## Exhibit (\d+)(?: —|:)/gm)].map((match) => match[1]))
})
