# Memory v1 Installed Acceptance — Visual Runbook & Origin Story

> A plain-language guide to **how we started**, **what we built**, and **how to run the live macOS testing pass** from scratch.
>
> Formal fail-closed contract & evidence rules: [memory-v1-acceptance.md](memory-v1-acceptance.md) · Trust-chain ADR: [2026-12-10-memory-installed-activation.md](../adr/2026-12-10-memory-installed-activation.md)

---

## How we started

On 2026-11-30, we set out to prove one concrete, un-faked property:

> **Can the real installed `AndromedaHome.app` write a real private memory to its real on-disk SwiftData store, survive a real manual restart, and read that exact same memory back — with zero shortcuts?**

When we started, the standalone acceptance harness (`scripts/MemoryV1Acceptance.swift`) and the CLI subcommand (`andromeda memory-v1`) existed, **but we deliberately kept the bridge unplugged (`notReady`)**. We refused to call it "installed acceptance" by letting the CLI open a second handle to SQLite, reading `git rev-parse HEAD` at runtime, or trusting an unsigned build.

We then built the four missing trust prerequisites on branch `manus-memory-v1-20261130`:

1. **Sealed build revision (`AppBundleInstaller`)** — `andromeda install-app --revision <hex>` writes `AndromedaBuildRevision` into `Contents/Info.plist` *before* `codesign --force --deep --sign -` and strict verification.
2. **Self-attesting running app (`MemoryV1BuildAttestation`)** — at launch, `AndromedaHome.app` verifies its own `SecCode` signature, streams a SHA-256 over its open executable descriptor (`O_NOFOLLOW`) with `(st_dev, st_ino, st_size)` continuity, and re-verifies validity afterwards so a replacement race fails closed.
3. **One pinned store UUID (`MemoryV1StoreIdentityStore`)** — `andromeda memory-v1-store provision` writes a `0600` sidecar (`anima-hot.store.identity.json`) pinned to CoreData's `NSStoreUUID`. No SwiftData schema migration, no silent creation, and `identityMismatch` if the database file is swapped.
4. **Finite authenticated local transport (`MemoryV1UnixServer` / `MemoryV1UnixClient`)** — when the app is attested and pinned, it opens `<pw_dir>/.andromeda/mv1/control.sock` (`0600`) with a fresh 256-bit `session.token` (`0600`) per launch, enforces single-in-flight admission (`busy`), and closes transport admission before releasing the store session on stop or quit.

---

## Diagram 1 — The trust chain

```mermaid
flowchart TB
    subgraph Build["1. Build & Sign (once per build)"]
        SRC["swift build -c release"] --> CLI_INST["andromeda install-cli\n-> ~/.local/bin/andromeda"]
        SRC --> APP_INST["andromeda install-app --revision &lt;hex&gt;\nSeals Info.plist -> codesign --deep --strict"]
        APP_INST --> BUNDLE["~/Applications/AndromedaHome.app"]
    end

    subgraph Pin["2. Store Pin (once per host)"]
        DB["~/.multibrain/anima-hot.store\n(CoreData SQLite + NSStoreUUID)"]
        PROV["andromeda memory-v1-store provision"] --> SIDECAR["anima-hot.store.identity.json (0600)\n{ version: 1, storeID, backingStoreUUID }"]
        DB -. reads NSStoreUUID .-> PROV
    end

    subgraph Live["3. Running App (GUI Aqua session)"]
        BUNDLE --> APP["AndromedaHome.app\n(new LaunchUUID every start)"]
        APP --> ATTEST{"SecCode + Info.plist\n+ Binary SHA-256 OK?"}
        SIDECAR --> ATTEST
        ATTEST -- "Yes" --> SOCK["~/.andromeda/mv1/\ncontrol.sock (0600) + fresh session.token (0600)"]
        ATTEST -- "No" --> NR["Stays notReady\n(no socket opened)"]
        SOCK --> AUTH["MemoryV1SwiftDataAuthority\n(uses app's already-open store)"]
        AUTH --> DB
    end

    subgraph Test["4. Acceptance Harness"]
        HARNESS["memory-v1-acceptance\n(stripped env, 5s timeout)"] -->|spawns| CLI["~/.local/bin/andromeda memory-v1"]
        CLI -->|"UID + token + pin check"| SOCK
    end
```

---

## Diagram 2 — The testing pass ceremony

```mermaid
sequenceDiagram
    autonumber
    actor Operator
    participant CLI as Installed CLI<br/>(~/.local/bin/andromeda)
    participant App as AndromedaHome.app<br/>(GUI Aqua session)
    participant DB as anima-hot.store<br/>+ .identity.json
    participant H as memory-v1-acceptance

    rect rgb(35, 45, 60)
        Note over Operator,DB: Phase 0 — Setup & Pin
        Operator->>CLI: build release + install-cli + install-app --revision $REV
        Operator->>CLI: memory-v1-store provision --store-path ~/.multibrain/anima-hot.store
        CLI->>DB: Writes 0600 sidecar pinned to NSStoreUUID
        Operator->>CLI: memory-v1-store inspect-pin --store-path ... --app-bundle ...
        CLI-->>Operator: Reports verified BINARY_SHA, REV, STORE_ID
    end

    rect rgb(30, 55, 45)
        Note over Operator,H: Phase 1 — Launch #1 (Exercise + Optional Replay)
        Operator->>App: Open AndromedaHome.app (LaunchUUID = A, Token = T1)
        App->>DB: Verifies signature + sidecar -> opens control.sock
        Operator->>H: exercise --authorize --tag $TAG --trusted-* ... > baseline.json
        H->>CLI: Spawns andromeda memory-v1 (stripped environment)
        CLI->>App: Unix socket + Token T1 + Pin
        App->>DB: Writes 1 synthetic private row tagged with LaunchUUID A + reads back
        App-->>H: PASS + Receipt (originalMemoryID, LaunchUUID A)
        Note over Operator,H: Optional: re-run exercise with same $TAG + --allow-replay -> same ID, replayVerified: true
    end

    rect rgb(60, 45, 30)
        Note over Operator,DB: Phase 2 — Manual Restart (human-driven)
        Operator->>App: Quit AndromedaHome.app (Cmd+Q)
        App-->>Operator: control.sock & session.token removed cleanly
        Operator->>App: Reopen AndromedaHome.app (LaunchUUID = B, Token = T2)
        App->>DB: Re-attests -> opens fresh control.sock
    end

    rect rgb(40, 35, 60)
        Note over Operator,H: Phase 3 — Launch #2 (Read-Only Survival Proof)
        Operator->>H: verify-existing --authorize --tag $TAG --memory-id $MEMORY_ID --baseline baseline.json --manual-restart-confirmed
        H->>CLI: Spawns andromeda memory-v1 (read-only op)
        CLI->>App: Unix socket + Token T2 + Original Receipt
        App->>DB: Looks up exact originalMemoryID (never writes or repairs)
        App-->>H: Checks row exists AND LaunchUUID B != LaunchUUID A -> PASS
    end
```

---

## Step-by-step runbook (macOS 14+ with active GUI Aqua session)

### Requirements

- **macOS 14+** (SwiftData deployment floor in `Package.swift`).
- **Active logged-in desktop (`Aqua`) session** — `AndromedaHome.app` is a regular macOS app (`NSApp.setActivationPolicy(.regular)`) and needs WindowServer; headless SSH without a GUI session will not run it.
- **Target hot store decision** — `memory-v1-store provision` refuses to create a database if `~/.multibrain/anima-hot.store` does not exist yet (`storageUnavailable`). Run this pass on a host that already owns the live hot store, or explicitly launch `AndromedaHome.app` once first if you intend to initialize a brand-new hot store on a test Mac.

### Step 0 — Build the release binaries and the standalone harness

```console
git fetch origin main
git checkout main
git pull --ff-only origin main

# Build each product separately (SwiftPM honors the last --product flag per invocation).
swift build -c release --product andromeda
swift build -c release --product AndromedaHome

mkdir -p /tmp/mv1-accept && chmod 700 /tmp/mv1-accept
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library \
  scripts/MemoryV1Acceptance.swift -o /tmp/mv1-accept/memory-v1-acceptance

/tmp/mv1-accept/memory-v1-acceptance self-test
```

### Step 1 — Install the CLI and the sealed, signed `.app` bundle

```console
REV=$(git rev-parse HEAD)

.build/release/andromeda install-cli \
  --source .build/release/andromeda \
  --destination "$HOME/.local/bin/andromeda"

"$HOME/.local/bin/andromeda" install-app \
  --source .build/release/AndromedaHome \
  --destination "$HOME/Applications/AndromedaHome.app" \
  --bundle-id com.andromeda.home \
  --revision "$REV"
```

### Step 2 — Provision the store pin (one-time per host) and inspect the pin

Ensure `AndromedaHome.app` is **not** running yet (or quit and reopen it after provisioning, because it reads the sidecar at startup):

```console
"$HOME/.local/bin/andromeda" memory-v1-store provision \
  --store-path "$HOME/.multibrain/anima-hot.store"

"$HOME/.local/bin/andromeda" memory-v1-store inspect-pin \
  --store-path "$HOME/.multibrain/anima-hot.store" \
  --app-bundle "$HOME/Applications/AndromedaHome.app"
```

Record the verified values from `inspect-pin`:

```console
STORE_ID="<storeID from inspect-pin>"
BINARY_SHA="<build.binarySHA256 from inspect-pin>"
```

### Step 3 — Launch #1 & run `exercise`

Launch the installed bundle in the logged-in desktop session:

```console
open "$HOME/Applications/AndromedaHome.app"
```

Confirm `<pw_dir>/.andromeda/mv1/control.sock` and `session.token` exist (`ls -la "$HOME/.andromeda/mv1"`), then run one authorized synthetic private exercise and retain the v2 baseline report privately:

```console
TAG=$(uuidgen | tr '[:upper:]' '[:lower:]')

/tmp/mv1-accept/memory-v1-acceptance exercise \
  --authorize \
  --executable "$HOME/.local/bin/andromeda" \
  --tag "$TAG" \
  --trusted-binary-sha256 "$BINARY_SHA" \
  --trusted-revision "$REV" \
  --trusted-store-id "$STORE_ID" \
  | tee /tmp/mv1-accept/baseline.json
```

Expected: exit `0`, `"status": "pass"`, `"reasons": ["capabilityVerified"]`, and `installed.original.originalMemoryID`.

*(Optional replay check on Launch #1)* — re-run with the same `--tag "$TAG"` and `--allow-replay`. Expected: the same `originalMemoryID` and `"replayVerified": true`.

### Step 4 — Manual restart

1. Quit `AndromedaHome.app` (`Cmd+Q`, or click the visible **Stop memory check** control first to observe clean disarm, then quit).
2. Confirm `"$HOME/.andromeda/mv1/control.sock"` and `"$HOME/.andromeda/mv1/session.token"` are removed.
3. *(Optional negative check)* — invoking the harness while the app is closed must return `notReady` (exit `2`) without launching the app or opening SQLite.
4. Reopen the app for Launch #2:

```console
open "$HOME/Applications/AndromedaHome.app"
```

### Step 5 — Launch #2 & run `verify-existing`

```console
MEMORY_ID="<installed.original.originalMemoryID from /tmp/mv1-accept/baseline.json>"

/tmp/mv1-accept/memory-v1-acceptance verify-existing \
  --authorize \
  --executable "$HOME/.local/bin/andromeda" \
  --tag "$TAG" \
  --memory-id "$MEMORY_ID" \
  --trusted-binary-sha256 "$BINARY_SHA" \
  --trusted-revision "$REV" \
  --trusted-store-id "$STORE_ID" \
  --baseline /tmp/mv1-accept/baseline.json \
  --manual-restart-confirmed
```

Pass criteria:
- Exit code `0`, `"status": "pass"`, `"reasons": ["capabilityVerified"]`
- `installed.identity.launchID` differs from `installed.original.originalLaunchID`
- `installed.original.originalMemoryID` equals `$MEMORY_ID`
- Keep `/tmp/mv1-accept/baseline.json` and the `verify-existing` report private (never commit receipts to the repository).

---

## Diagram 3 — Troubleshooting exit codes

```mermaid
flowchart LR
    OUT["Harness Result"] --> E0["Exit 0 · pass\nAll checks matched"]
    OUT --> E2["Exit 2 · notReady"]
    OUT --> E3["Exit 3 · blocked"]
    OUT --> E1["Exit 1 · fail"]

    E2 --> E2A["App not running in an Aqua GUI session"]
    E2 --> E2B["App launched before provision ran\n(fix: quit and reopen app)"]
    E2 --> E2C["inspect-cli mode\n(expected — inventory only)"]

    E3 --> E3A["Missing --authorize or invalid/relative flag"]
    E3 --> E3B["Memory check disarmed via Stop button (stopped)"]

    E1 --> E1A["restartNotObserved\nDid not quit & reopen app between steps"]
    E1 --> E1B["identityMismatch\nRebuilt app or swapped DB vs sidecar"]
    E1 --> E1C["existingMemoryMissing\nRow did not survive restart"]
    E1 --> E1D["busy / ambiguousWrite\nConcurrent call or app exited mid-write"]
```

---

## Execution log

- **2026-11-30** — Fail-closed boundary, harness, and `MemoryV1InstalledCapability` authored; connector deliberately left `notReady`.
- **2026-12-10 (`f5305cf` / `3e5eb4f`)** — Four trust prerequisites implemented (`AppBundleInstaller --revision`, `MemoryV1BuildAttestation`, `MemoryV1StoreIdentityStore`, `MemoryV1UnixServer`/`Client`) and degraded-recall HUD finding closed. macOS CI run `48636539122` passed (`CI / Build & Test (macOS)`).
- **2026-12-10 (secondary Mac dry run at `f5305cf`)** — Release build, `install-app --revision`, and `codesign --verify --deep --strict` succeeded; stopped cleanly at Step 2 (`provision` exited `1` with `storageUnavailable`) because no pre-existing `~/.multibrain/anima-hot.store` existed on that host and the app was intentionally not opened to invent one.
- **2026-12-17 (live macOS 26 desktop pass at `main` `f148ae4`)** — **PASS.** Built release `andromeda` and `AndromedaHome`, installed CLI and sealed/signed `AndromedaHome.app` (`codesign --verify --deep --strict` valid on disk), provisioned `0600` `anima-hot.store.identity.json` pinned to the existing hot store, ran `inspect-pin`, completed Launch #1 `exercise --authorize` (`capabilityVerified`), quit `AndromedaHome.app` and verified clean removal of `control.sock` and `session.token`, reopened for Launch #2, and passed `verify-existing --authorize --manual-restart-confirmed` (`capabilityVerified`, same `originalMemoryID` across distinct launch IDs). Private receipts retained off-repo. (Also surfaced Xcode 27.2's non-weak `@rpath/libswiftCompatibilitySpan.dylib` + `LC_RPATH /usr/lib/swift` load on release CLI builds, subsequently normalized automatically by `BinaryInstaller`.)
- **2026-12-27 (remaining gates source receipts)** — Privacy/egress **policy-closed**, fanout-disabled composition **closed**, and installed `infer.write` encoding **closed** under `MemoryV1RemainingGatesTests` / `MemoryV1InstalledCapabilityTests` (scratch reopen). See [memory-v1-remaining-gates.md](memory-v1-remaining-gates.md). Live CloudKit account push and cross-device replica activation remain open.
- **2026-12-27 (repeat pass attempted at `main` `43c2503`)** — **Stopped at Step 1.** Builds and harness self-test passed, but `install-cli` exited `1`: this Xcode 27.2 build also declares the toolchain's `swift-6.2/macosx` runtime directory as an `LC_RPATH`, which kept `BinaryInstaller` from normalizing the `/usr/lib/swift` load. No workaround was used, nothing was installed, and `exercise` / `verify-existing` were not run. The installer now recognises and removes that toolchain path; the repeat pass followed in the next entry.
- **2026-12-27 (repeat pass at `main` `720399b`)** — **PASS.** On macOS 26.6.2 with Xcode 27.2, both release builds and the harness self-test passed, and `install-cli` and `install-app --revision` exited `0` with no `install_name_tool` workaround. Signature checks passed and `inspect-pin` matched the existing store pin. `exercise` and `verify-existing` each ran once and returned `capabilityVerified`, with the same memory ID and a different launch ID. The app removed its socket and token on quit. An agent performed the restart with a normal application quit, on the operator's instruction; `--manual-restart-confirmed` was set on that basis. The optional replay and app-closed checks were not run. Private receipts retained off-repo.
- **Remaining separate gates** — Live CloudKit / entitlement egress push; cross-device replication activation; knowledge-sync invoke/fan-out (still 📐).
