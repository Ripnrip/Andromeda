# Private handoff evidence index

Run from the package directory:

```console
swift run andromeda-vault handoff <project> <private-directory> --local-private
```

The command prints a draft Markdown checklist with project-scoped relative references to private records. It does not print transcript bodies, infer decisions, order turns, or overwrite a handoff. Keep the output local and review before using it. References are opaque filenames within the ingestion root, not public Obsidian links. A fresh agent must be given authorized access to the root and inspect relevant evidence.

Ingestion now bounds individual existing record reads and checks total ledger size; these are defensive checks for trusted local single-writer use, not protection against concurrent filesystem modification. The storage format remains unchanged. Encryption, atomic append, cross-process locking and Windows ACL verification remain release gates.
