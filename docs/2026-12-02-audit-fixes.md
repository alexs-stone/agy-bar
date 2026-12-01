# Agy Bar Audit Repairs

Date: 2026-12-02 (Asia/Shanghai).

Scope: the 12 findings from the pre-release audit, including the existing local
worktree changes. Baseline Git HEAD was
`611087b7bbbb5e34316b8ff79db2d0b60b8aacaf`; HEAD alone does not represent that
worktree. Existing changes were preserved. No commit, push, or release was made.

## Finding Map

| # | Repair | Primary implementation |
| --- | --- | --- |
| 1 | Distinguish missing, loaded, and failed storage. Failed reads or writes lock account mutations, show a warning, preserve the original file and browser profiles, and attempt a recovery copy. No startup save or orphan-profile pruning. | `Sources/AccountStore.swift`, `Sources/MenuBarViews.swift` |
| 2 | Compile tests and app with an explicit macOS 14.0 target. Verify Mach-O minimum, architecture, plist, and signature; verify the extracted release archive in CI. | `build.sh`, `.github/workflows/release.yml` |
| 3 | Separate successful data, explicitly confirmed empty data, and failed reads. Failures preserve prior values, record stale-source warnings, and do not advance the all-source success timestamp. | `Sources/WebSyncEngine.swift`, `Sources/SyncSourceReader.swift`, `Sources/MenuBarViews.swift` |
| 4 | Require an email read from the current session, reject absent or mismatched identity, and validate again before account updates. Never substitute the stored email for live evidence. | `Sources/WebSyncEngine.swift`, `Sources/MenuBarViews.swift` |
| 5 | Accept zero and single-digit Flow balances without crossing the reset-date field. | `Sources/Parsers.swift` |
| 6 | Store ISO currency codes, keep CNY and JPY distinct, convert eligible buckets individually to USD before totals/runway, and exclude unsupported rates with a visible warning. | `Sources/Models.swift`, `Sources/Parsers.swift`, `Sources/SkinViews.swift` |
| 7 | Consume expiring grants on one shared timeline so overlapping grants cannot each consume the same days. Calculate unused credit from the resulting allocation. | `Sources/Parsers.swift` |
| 8 | Invalidate account requests before deletion; reject stale completions and wait for browser termination before removing the profile. | `Sources/MenuBarViews.swift`, `Sources/WebSyncEngine.swift` |
| 9 | Isolate sync generations, callbacks, status, and browser ownership. A replacement waits for the old task and profile cleanup to finish. | `Sources/WebSyncEngine.swift` |
| 10 | Use live Colab CU in the selected-account summary only when the verified canonical emails match and the snapshot is valid. Otherwise use that account's own saved CU. | `Sources/Parsers.swift`, `Sources/SkinViews.swift` |
| 11 | Add generic GCP credit classification. Preserve promotional/startup grant names and omit unverified monthly, stacking, and service-scope assertions. | `Sources/Models.swift`, `Sources/Parsers.swift`, `Sources/Localization.swift`, `Sources/SkinViews.swift` |
| 12 | Guard prayer updates, rollback, cache writes, and local counters by event and request revision. Preserve retry idempotency, reject stale GET/POST results, and queue a follow-up reset read when needed. | `Sources/MenuBarViews.swift`, `Sources/GlobalResetTracker.swift` |

## Review Follow-ups

- Browser startup cancellation now waits for actual process termination, including
  the failure path before a CDP session exists.
- Unbound billing discovery continues past empty candidates to a funded one.
  Explicitly bound billing accounts never borrow another account's credits.
- Trial-upgrade metadata belongs to the selected billing ID, not a rejected
  candidate. Ambiguous discovery does not establish a new billing binding.
- Recoverable Benefits/Flow failures do not discard successfully read GCP data.
  Identity failures and cancellation still abort the entire sync.
- Coalesced reset refreshes retain the request to refresh local CLI quotas when
  a new reset is first observed.
- The cancellation test fixture publishes its PID atomically to avoid a race in
  the test itself. It only launches its own temporary, non-network test process.

## Verification

- Parser runner: all 20 existing suites and 122 audit regression assertions pass.
- State runner: damaged/future-version stores, external edits, migration,
  source status, identity, billing selection, sync replacement/deletion, browser
  cancellation, and prayer/reset response ordering are covered.
- State tests passed five consecutive debug runs and five consecutive optimized
  runs after the final race fixes.
- Build contract: 23 isolated checks and 6 real Mach-O checks pass, including
  rejection of incorrect minimum versions, architectures, and signing failures.
- Intel/macOS 14 source type-check passed. This is not an Intel runtime test.
- Final `bash build.sh` completed successfully. The local app is arm64 with
  Mach-O minimum macOS 14.0, matching `LSMinimumSystemVersion=14.0`, and its
  ad-hoc signature passes deep/strict verification. `git diff --check` passed.
- Native light-mode render smoke covered three skins in Chinese and English;
  inspected warnings, unknown-currency displays, and selected-account Colab CU.
  It uses temporary fixture storage, offline services, and a memory-only cache.

Repeat the normal checks from the repository root:

```sh
bash Tests/BuildTests.sh
bash build.sh
./build.sh --verify-binary build/AgyBar.app/Contents/MacOS/AgyBar
codesign --verify --deep --strict build/AgyBar.app
git diff --check
```

`build.sh` runs both Swift test runners before compiling the app. It defaults to
the host architecture; `BUILD_ARCH=arm64` or `BUILD_ARCH=x86_64` is explicit.
The output is single-architecture, not universal.

## Compatibility and Remaining Validation

- No real Google login, cloud sync, user-account deletion, or prayer POST was
  performed. A live browser smoke test remains necessary before declaring a
  stable release; provider page markup can change independently of these tests.
- macOS 14 compatibility was checked through deployment targets and binary
  metadata, not by launching on a real macOS 14 machine.
- The local app uses ad-hoc signing. Developer ID signing, notarization,
  Gatekeeper installation, and the hosted GitHub Actions run were not tested.
- FX values are static planning estimates, not live exchange rates. Old records
  containing only the ambiguous yen/yuan symbol cannot be recovered reliably:
  the original amount is preserved but excluded from USD totals until its
  currency can be verified on a successful sync.
- On storage failure, preserve `accounts.json` and the recovery/last-good files.
  Repair or restore a validated copy and restart before making further account
  changes. The app intentionally does not auto-restore an uncertain backup.
