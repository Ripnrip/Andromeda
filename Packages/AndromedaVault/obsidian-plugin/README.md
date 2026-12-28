# Andromeda Vault — Obsidian alpha

Independent of the Codex marketplace package. Uses Obsidian's native controls and theme; no custom palette, backend or network requests.

Build from this directory with Node/npm: npm install, npm run check, npm run build. Copy manifest.json and generated main.js into a test vault's .obsidian/plugins/andromeda-vault directory, then enable the plugin in Obsidian's community plugins settings. Review source and dependencies before enabling. No published listing or prebuilt bundle is supplied. Use synthetic notes for first tests.

Commands: Browse vault notes (filters names under Andromeda-Generated and Andromeda-Human); Capture a human note (creates a new Markdown note, never updates generated notes). Refresh browser manually after changes. The plugin does not read the private ingestion ledger, perform semantic recall, classify or sync memories, or invoke agents. Human capture lives in the selected vault and may sync if Obsidian or another tool syncs it. Do not store secrets in a shared vault.

Manual acceptance: enable plugin, open sidebar, filter/open a synthetic generated note, capture a human note, confirm generated note unchanged, refresh and open capture, disable/re-enable. Test on macOS and Windows separately. Mobile is not validated. Typecheck and build must be run before release. Future work: authorized memory adapter, project filter, voice capture, graph/timeline and reviewed handoffs.

## Branding
The sidebar uses the exact canonical web/public/andromeda-icon.png from the repository, embedded into main.js at build time. No remote image request or duplicated artwork. The native ribbon keeps its monochrome orbit navigation glyph until a canonical small vector mark is available. Build from a complete repository checkout.
