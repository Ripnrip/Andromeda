# Codex plugin alpha

This repository exposes an opt-in skills-only plugin named andromeda-vault through its local marketplace. No bundled MCP servers, hooks, credentials or automatic background jobs. The Swift CLI is a separate prerequisite; the cached plugin is not a built binary distribution.

For a trusted local checkout on a supported Codex desktop installation, open the repo and restart ChatGPT desktop if required. Select the Andromeda source in the Plugins Directory and install Andromeda Vault. Alternatively register the repository marketplace using the documented Codex command:

```console
codex plugin marketplace add Ripnrip/Andromeda --ref main
codex plugin marketplace list
```

The main ref contains this package only after merge. Build the CLI from Packages/AndromedaVault with Swift 6.1 or newer and run swift test. Follow the private-ingestion documentation before using any real data.

Example requests: "Use Andromeda Vault to plan a project handoff from these selected notes"; "Review my existing handoff without importing anything." Never sync the private ledger. Installation, invocation, CLI compilation, Windows support and inference privacy behavior require verification before alpha release. This is a local distribution candidate, not a published universal directory listing.

Reference: https://developers.openai.com/plugins/build/plugins
