# Windows 0.9 handoff 018

On December 28, 2026, two Windows PCs completed a manual round trip. A laptop
recalled a decision from the home PC and returned a separate reply. Both PCs
ended with exactly one copy of each note in the intended project.

The pilot tested whether a decision could travel without copying the project
itself. It covered manual transfer only. Automatic sync, asset transfer and
folder mapping remain untested by this exercise.

## Recorded results

| Check | Observation |
| --- | --- |
| Laptop intake | The package digest matched and all six files passed verification. |
| Recall | The laptop recovered the decision, rejected alternative, rationale and next step. |
| Laptop replay | Retrying both imports created zero duplicates. |
| Home return | The 675-byte reply matched its published SHA-256, project ID and original note. The first import added one reply. The second reported `ALREADY PRESENT`. |
| Isolation | Both PCs recorded zero links to either note in the parent and two siblings. Home Memories and search agreed. |
| Preservation | The home original and project map stayed unchanged. Project files and sync settings were untouched. |

## Repeat with synthetic data

Use two disposable Windows profiles and a fresh marker for each run. Keep
automatic sync off. Reuse the same payloads when testing retries within a run.

1. Create a parent with three children. Give each child a distinct ID and
   verify that both PCs agree on the IDs. Record the project map and settings.
2. On the home PC, save a marked note in one child. For example, choose a
   reference over a full asset copy to test isolation first. Set the next
   step to returning an acknowledgment. Record the original ID and content.
3. Transfer only the note to the laptop. Verify its digest before import.
   Confirm that the laptop can explain the choice, alternative, reason and
   next step. Create a separate reply tied to the same child and original.
4. Replay both payloads on the laptop. Verify exactly one original and one
   reply. Transfer only the reply back. Check its digest, target and original
   ID before import. Stop on any mismatch.
5. Import the reply twice at home. Expect one insertion followed by a no-op.
   Compare the original, project map and settings with the baseline.
6. On each PC, check the marker in Memories and search with each project
   selected separately. Expect two records in the target and zero records
   or shared links in the parent and siblings. The global view aggregates
   projects and cannot establish isolation.

Record counts and replay outcomes. Keep catalogs, receipts, local paths and
project identifiers private.
