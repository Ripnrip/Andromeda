# ADR: installed memory store identity, build attestation, and authenticated transport

Date: 2026-12-10
Status: implemented in source; local single-host installed acceptance PASSED 2026-12-17; egress policy / fanout-disabled / infer.write encoding source-closed 2026-12-27; live CloudKit replica activation remains separately gated

## Context

`docs/adr/2026-11-30-memory-installed-identity.md` and `docs/adr/2026-11-30-memory-hardening-composition.md` left four trust prerequisites unimplemented and gated installed activation on them:

1. Embedding an immutable build revision into the installed `.app` bundle during install/sign.
2. Attesting the running app's loaded code, signed `Info.plist`, and main executable digest without reading Git at runtime or trusting an unchecked on-disk file across a replacement race.
3. Persisting one opaque stable store UUID alongside the app-owned store with an explicit metadata compatibility/migration contract (never silently inventing a historical identity or changing the SwiftData model schema).
4. Connecting `andromeda memory-v1` to the running visible Home app over a finite, authenticated, single-user local transport that propagates cancellation, enforces single-in-flight admission, stops admission before shutdown, and classifies an unacknowledged write as `ambiguousWrite`.

## Decision

### 1. Sealed immutable build revision (`AppBundleInstaller`)

`AppBundleInstaller.Spec` accepts an optional `buildRevision` (40- or 64-character lowercase hexadecimal). Invalid revisions fail closed before staging. When present, `AppBundleInstaller` writes `AndromedaBuildRevision` into `Contents/Info.plist` before `codesign --force --deep --sign -` and strict deep verification. Because `Info.plist` is sealed into the bundle signature, modifying the revision invalidates strict signature verification. `andromeda install-app` exposes `--revision <hex>` and never reads Git.

### 2. Running-build attestation (`MemoryV1BuildAttestation`)

On macOS, `MemoryV1BuildAttestation.currentRunningBuild(expectedBundleIdentifier:)` verifies the running process through Security (`SecCodeCopySelf`, `SecCodeCheckValidity`, `SecCodeCopyStaticCode`, and `SecStaticCodeCheckValidity` with strict and nested-code checks). It reads `CFBundleIdentifier`, `AndromedaBuildRevision`, and `kSecCodeInfoMainExecutable` from Security's signing information dictionary rather than an unverified file read. It opens the executable with `O_RDONLY | O_NOFOLLOW`, verifies regular-file `fstat`, streams a bounded SHA-256 over the open file descriptor, verifies `(st_dev, st_ino, st_size)` continuity on both the descriptor and path, and re-verifies both static and dynamic code validity after hashing so a local replacement race fails closed as `notReady`.

### 3. Store identity metadata and explicit provisioning (`MemoryV1StoreIdentityStore`)

Store identity lives in a versioned, `NSStoreUUID`-pinned JSON sidecar next to the store file (`<store-filename>.identity.json`, mode `0600`, no symlinks, owner-only permissions):

```json
{
  "backingStoreUUID": "<CoreData NSStoreUUID>",
  "storeID": "<UUID>",
  "version": 1
}
```

- **Schema compatibility:** Existing SwiftData tables, records, and historical receipts are untouched. No SwiftData migration runs. `backingStoreUUID` is read through CoreData's public `NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at:)` (`NSStoreUUIDKey`) with `(st_dev, st_ino)` continuity checked before and after the read.
- **No silent creation & anti-swap verification:** `load(for:)` returns `nil` when the store or sidecar is absent; normal app launch keeps `MemoryV1AppLifecycle` in `.notReady` and starts no transport listener. If the underlying store file is swapped or recreated while leaving an old sidecar behind, `backingStoreUUID` differs and `load(for:)` fails closed with `identityMismatch`. Unknown versions fail closed with `unsupportedVersion`; symlinks, non-regular files, or group/other permissions fail closed with `storageUnavailable`.
- **Explicit one-time provisioning & pin inspection:** `provision(for:)` requires the store file to already exist as a regular owner-matched non-symlink file, reads its `NSStoreUUID`, writes the sidecar to a unique `0600` temp file with `fsync`, publishes it atomically via `link()` (refusing to overwrite an existing sidecar with `receiptMismatch`), unlinks the temp file, and `fsync`s the parent directory. Operators run `andromeda memory-v1-store provision --store-path <path>` once and `andromeda memory-v1-store inspect-pin --store-path <path> [--app-bundle <path>]` to inspect the verified pin before running acceptance.
- **Rollback:** Disabling or removing the transport leaves the store and sidecar intact. No automated deletion or historical rewrite occurs.

### 4. Finite authenticated CLI-to-Home transport (`MemoryV1UnixServer` / `MemoryV1UnixClient`)

The runtime transport uses a same-user Unix domain socket under `<pw_dir>/.andromeda/mv1` (`0700` directory, `control.sock` `0600`, `session.token` `0600`), resolved via `getpwuid(getuid())` rather than ambient `HOME` so stripped-environment callers (such as `scripts/MemoryV1Acceptance.swift`) reach the same endpoint without trusting environment variables.

- **Authentication:** Every launch mints a fresh 256-bit random token stored in `session.token` (`0600`). The server verifies `getpeereid` equals `getuid()`, checks a length-prefixed frame cap (`<= 16 KiB`), verifies protocol version 1, and constant-time compares the token before delegating to `MemoryV1AppLifecycle`. The client likewise verifies file ownership/permissions and server peer UID.
- **Lifecycle and failure semantics:** `MemoryV1AppLifecycle` registers a stop-admission hook so both app termination and the visible "Stop memory check" control close transport admission, remove the socket and token files, and join the accept/active tasks before releasing the capability and store session. Single-in-flight enforcement returns `busy`. Client disconnect cancels an in-flight request before commit without claiming to roll back an already-committed write. Once bytes of an `.exercise` request have been sent, any lost/unreadable response is classified as `ambiguousWrite`; a read-only `.verifyExisting` transport failure is `storageUnavailable`. When no attested Home app is listening, `andromeda memory-v1` returns `notReady` (exit 2) without opening a store or launching an app.

## Evidence boundary

Source implementation and unit tests for these four prerequisites do not constitute installed acceptance. Live write, manual restart, existing-read, egress, and replication acceptance still require running an installed signed `AndromedaHome.app` bundle against its provisioned store on macOS.
