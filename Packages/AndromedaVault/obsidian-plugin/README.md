# Andromeda Vault — Obsidian alpha

Independent of the Codex marketplace package. Uses Obsidian's native controls and theme; no custom palette, backend or network requests.

## Build and install

No published listing or prebuilt bundle is supplied. From this directory, with Node and npm available:

```console
npm install --no-package-lock
npm run check
npm run build
```

Copy `manifest.json` and the generated `main.js` into
`<test-vault>/.obsidian/plugins/andromeda-vault/`. In Obsidian 1.5.0 or later,
enable Andromeda Vault under **Settings → Community plugins**. Review the source
and dependencies before enabling it, and use synthetic notes for first tests.

## Vault directories

The browser only lists Markdown files below these case-sensitive paths:

| Path | Ownership and behavior |
| --- | --- |
| `Andromeda-Generated/` | Output from the reviewed public exporter. The plugin reads note names and opens files here; it does not create or update them. |
| `Andromeda-Human/` | Human-authored notes. Capture creates this folder when absent, then creates `capture-<UTC timestamp>.md` with a `# Human capture` heading. |

Nested Markdown notes are included. Files elsewhere in the vault and
non-Markdown files are ignored. The two directories are independent: private
ingestion records are not projected into either directory.

## Commands

- **Browse vault notes** opens or reveals the Andromeda Vault sidebar. The
  ribbon orbit icon opens the same view. Results are sorted by path; the filter
  matches note basenames without case sensitivity. At most 200 matching notes
  are shown, so narrow the filter if prompted.
- **Capture a human note** rejects blank input and creates a new note under
  `Andromeda-Human/`. It never intentionally overwrites an existing note or
  writes into `Andromeda-Generated/`.

Use **Refresh** after files change outside the view. The plugin has no
background jobs and does not read the private ingestion ledger, perform
semantic recall, classify or sync memories, or invoke agents. Captures live in
the selected vault and may sync if Obsidian or another tool syncs that vault.
Do not store secrets in a shared vault.

## Troubleshooting

- **The commands or ribbon icon are missing:** confirm `manifest.json` and
  `main.js` are in the same plugin directory, the plugin is enabled, and
  Obsidian satisfies the manifest's 1.5.0 minimum.
- **A note is missing from the browser:** confirm it is Markdown beneath one of
  the two exact directory names, clear the basename filter, and select
  **Refresh**. More than 200 matches require a narrower filter.
- **Capture reports a failure:** `Andromeda-Human` must be a folder rather than
  an existing file, and the vault must permit creation of a new timestamped
  note. Existing notes are left unchanged on the plugin's failure path.
- **A rebuilt plugin still behaves like the old bundle:** recopy the generated
  `main.js`, then disable and re-enable the plugin.

## Release validation

Run `npm run check` and `npm run build`, install the resulting bundle in a test
vault, and complete the manual acceptance pass below. Validate macOS and Windows
separately; mobile remains unvalidated.

Manual acceptance: enable plugin, open sidebar, filter/open a synthetic generated note, capture a human note, confirm generated note unchanged, refresh and open capture, disable/re-enable. Test on macOS and Windows separately. Mobile is not validated. Typecheck and build must be run before release. Future work: authorized memory adapter, project filter, voice capture, graph/timeline and reviewed handoffs.
