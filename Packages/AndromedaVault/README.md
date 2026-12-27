# Andromeda Vault — portable alpha

Part of RFC #133. Dependency-free Swift package, separate from the macOS runtime. This is an additive projection, not a new memory authority. Input is a deliberately selected, independently reviewed JSON array of records with canonical UUID, project, visibility, narrative, provenance and relationships (UUID array). Missing fields fail decoding. Only exact public visibility and selected project are accepted. Do not relabel private records to bypass policy; upstream classification and explicit review are required. No automatic secret detection is provided. Run only against a user-controlled local directory, with no concurrent writers or untrusted filesystem access.

From this package directory:

```console
swift test
swift run andromeda-vault export examples/records.json sample /path/to/vault --reviewed-public-only
```

Open the destination as an Obsidian vault. Existing generated notes are never intentionally overwritten; changed notes report conflicts. Relationships only link to selected public records in the current batch. Writes are additive, not transactional across a batch, and a failed run can leave partial output. Human notes belong outside Andromeda-Generated. Do not sync or share a vault without reviewing all its contents. Export does not implement revocation or deletion.

The accompanying skill works as a manual Codex workflow. Native Obsidian UI, authenticated runtime adapter, handoff automation, packaging and cross-platform validation remain future work. No live store is accessed by this alpha.
