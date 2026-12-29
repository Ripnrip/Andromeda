# Memory sync probe

Test-only macOS app for the first real iCloud upload. It uses its own bundle ID, iCloud container and store, takes no store path, and only ever writes made-up memories tagged with a run ID.

| Command | Network | What it checks |
| --- | --- | --- |
| `offline <run>` | none | Seeds six memories and lists what the upload code would send, against a fake database |
| `idle <run>` | iCloud, reads only | Opens a filled store with sync off, waits 30 seconds, and expects no new iCloud zone |
| `upload <run>` | iCloud | Uploads, reads each record back, and expects only the shareable memories with the four agreed fields |
| `bulk <run>` | iCloud | Uploads 1,001 memories, then expects a repeat sync to send none |
| `interrupt <run>` | iCloud | Starts a 200-memory upload and kills itself after the first group arrives (ends with signal 9) |
| `resume <run>` | iCloud | Reopens that store and expects only the rest to be sent |
| `cleanup <run> <run> <run> <run>` | iCloud | Copies that run's records to `legacy/` in its folder, then deletes them and nothing else. The three extra run IDs confirm the deletion |

Each command prints JSON and exits non-zero if a check fails. Run `offline` before `idle`, and both before `upload`. `bulk` and `interrupt` fill their own store, so give each a new run ID.

A container can't be deleted or renamed after it is created, so check the identifier in `project.yml` before the first signed build.

## First signed build

`xcodebuild -allowProvisioningUpdates` registers the app ID but not the container. With the team set in the local project, open the project once in Xcode, which creates the container, then build from the command line as usual. Don't commit the team ID.
