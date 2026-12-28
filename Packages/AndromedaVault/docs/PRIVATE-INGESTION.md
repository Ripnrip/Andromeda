# Private local ingestion (experimental)

Create a dedicated existing local directory outside any synced Obsidian vault, shared folder or Git repository. Run:

```console
swift run andromeda-vault ingest conversations.json <conversation-id> <project> <private-directory> --local-private
```

This reads an explicitly selected active conversation branch and stores plaintext private JSON records. The CLI prints counts, never transcript content. The source file is unchanged. Repeated imports deduplicate by project, conversation and source node ID; a changed source node causes a conflict before new records are written. Use only a trusted local filesystem and one process at a time. POSIX permissions are requested but are not a Windows ACL guarantee. This is not encrypted storage, a secret scrubber, a transaction, an Anima runtime integration or a sync mechanism. Partial writes and malformed records require manual recovery; no automatic deletion or repair. Do not place this directory in a cloud-synced or public location. No automatic projection of private records to Obsidian is provided.

Next: hardened atomic append, locking, bounded reads, ACL validation, explicit local projection policy and evidence-linked handoffs. Synthetic tests only until authorized platform validation.
