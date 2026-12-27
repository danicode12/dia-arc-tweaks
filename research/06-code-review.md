# Independent code review (security and correctness)

Date: 2026-12-27. Scope: `bin/arclook`, `src/patcher/*.c`, `src/addon/core/*`, `tweaks/SidebarDoubleClick`, `src/addon/dev/*`, `tests/run.sh`, `tests/fixtures/TestTweaks.m`, `scripts/dev.sh`, checked against `docs/DESIGN.md`, `docs/PRINCIPLES.md` and `README.md`.

How it was done: everything read in full. `bin/arclook`, `scripts/dev.sh` and `tests/run.sh` were not run (only `zsh -n`, all three parse). The two C tools were compiled into a scratch folder and run on toy binaries. zsh trap behaviour was checked with toy scripts that copy the structure of `take_lock`. The existing dev copies under `build/dev` were inspected read-only with `codesign -d` and `otool`. Nothing under `/Applications` or `~/Library` was touched, and Dia was not launched.

Confidence labels: **experiment** (reproduced in scratch), **reading** (follows directly from the code), **suspected** (depends on Dia or macOS behaviour I could not observe).

## Summary

The core design holds up: the saved genuine copy is never at risk on any path I traced, the installed app is never left missing (the swap is atomic and fails closed), and command substitutions are written so `set -e` does catch failures inside `build_patched`. I found no way for an outside party to get code into the patched Dia.

There is one serious defect: **the lock and the cleanup traps do not work at all** (D1). The rest are medium and low: `restore` will replace anything at `ARCLOOK_APP`, a dev build can be installed over the real app, the self-test switch is live in the installed add-on, the crash guard can miscount, and several tests pass for the wrong reason.

---

## Real defects, most severe first

### D1. The lock is released the moment it is taken; exit and signal traps never run (high)

- **Where:** `bin/arclook:12` and `:51-58`.
- **What:** In zsh, `trap ... EXIT` set inside a function runs when *that function* returns, not when the script exits. And `emulate -L zsh` on line 12 turns on `LOCAL_TRAPS`, so the `INT TERM HUP` trap set in the same function is also dropped when `take_lock` returns. So `take_lock` makes the lock, then removes it on return.
- **Experiment:** a toy script with the same `emulate -L zsh` line and the same `take_lock` body prints "EXIT TRAP FIRED" before the next line, the lock folder is gone immediately after `take_lock`, `trap` lists no traps, and `kill -TERM $$` ends the script with 143 (default action), not 130.
- **Consequences:**
  1. No mutual exclusion. Two `arclook apply` runs (or apply plus restore) share `stage.noindex/Dia.app`. Run B can be in `rm -rf "$out"; cp -Rc` (line 86-87) while run A performs the swap on line 167, which installs a half-copied, unsigned bundle into `/Applications`. Recoverable with `restore` because the saved copy is untouched, but this is exactly what the lock exists to prevent.
  2. `build.*` and `trial.*` are not cleaned on failure or Ctrl-C (only at the start of the next run).
  3. `trap - EXIT` on line 226 does nothing.
  4. The test "a second run is refused while one is in progress" (`tests/run.sh:66`) passes anyway, because it creates the lock folder by hand. It tests `mkdir`, not the lock.
- **Fix:** set the traps at top level, not in a function, and guard them with a flag. Verified in scratch that this fires exactly once in the parent, and not in the `$(build_patched ...)` subshell:
  ```zsh
  LOCK_HELD=0
  cleanup() { (( LOCK_HELD )) || return 0; /bin/rm -rf "${ARCLOOK_HOME:?}"/build.*(N) "$ARCLOOK_HOME"/trial.*(N); /bin/rmdir "$LOCK" 2>/dev/null; }
  trap cleanup EXIT
  trap 'exit 130' INT TERM HUP
  # take_lock: mkdir "$LOCK" || die ...; LOCK_HELD=1
  ```
  For purge, set `LOCK_HELD=0` before `rm -rf "$ARCLOOK_HOME"`. Once the lock really holds, stale locks become possible: write `$$` into the lock folder and treat the lock as stale when `kill -0` on that pid fails. Add a test that starts a real `apply` in the background and checks that a second one is refused.

### D2. `restore` replaces and deletes whatever is at `ARCLOOK_APP`, with no check on what it is (medium)

- **Where:** `bin/arclook:209-222`, `:164-168`.
- **What:** `apply` refuses a target that is neither genuine nor patched. `restore` has no such check: if the target is not genuine, it swaps the saved copy in and `rm -rf`s what was there.
- **Scenarios:**
  - `ARCLOOK_APP=~/Documents arclook restore` (typo or stale export) swaps Dia into that path and deletes the folder's contents. **reading**
  - Default path: the installed Dia is a newer version that fails verification for any reason (Sparkle mid-install, a damaged update). `restore` silently downgrades to the older saved version and deletes the newer one. A Chromium profile opened by an older build can be damaged. **reading**
- The same weakness, smaller, is in `apply`: `is_patched` (line 45) is only "a file named ArcLook.dylib exists". It is not a security problem (someone who can create that file can replace the app), but it lets `apply` overwrite a bundle whose version differs from the saved copy.
- **Fix:** in `restore`, require the target to be absent, or to be patched *and* have the same `CFBundleIdentifier` and `CFBundleVersion` as the saved copy; otherwise refuse and say why (offer `--force`). In `apply`'s patched arm, compare `CFBundleVersion` of the installed app and the saved copy and refuse on mismatch. Before the swap, re-check that the target is still what was examined at the start (compare its CDHash before and after the build).

### D3. A development build can be installed over the real Dia with one environment variable (medium)

- **Where:** `bin/arclook:66-69`, `:95`; `src/addon/dev/inspector.m`; `Core.m:102-110`.
- **What:** `ARCLOOK_DEV=1 arclook apply` with the default `ARCLOOK_APP` compiles the inspector, the probe and any file named in `ARCLOOK_EXTRA_SOURCES` into the add-on installed in `/Applications/Dia.app`. Nothing refuses this and `status` does not show it. The inspector, once `ARCLOOK_DEV_DIR` is set in Dia's environment (e.g. `launchctl setenv`), gives any process running as the user a file-driven channel that writes PNGs of every Dia window (no Screen Recording permission needed, as its own header says), dumps text fields, and sends arbitrary action selectors. The inspector's constructor is also not gated on the bundle id. `ARCLOOK_TWEAKS` then overrides the user's switches.
- **Scenario:** `export ARCLOOK_DEV=1` left in a shell from a dev session, then `bin/arclook apply`. **reading**
- **Contradicts:** PRINCIPLES Development 1 ("only on copies under `build/`"), README ("never in a normal build").
- **Fix:** refuse `ARCLOOK_DEV` and `ARCLOOK_EXTRA_SOURCES` unless `${ARCLOOK_APP:A}` is under `$ROOT/build/`. Print "DEVELOPMENT BUILD" in `apply` and `status` (the self-test line can carry a `dev=1` field).

### D4. `ARCLOOK_SELFTEST` is honoured by the installed add-on (medium-low)

- **Where:** `Core.m:193-194`, `:173-185`.
- **What:** In every build, if `ARCLOOK_SELFTEST` is set in Dia's environment, Dia exits at launch and the named path is overwritten (atomic write replaces any file the user can write) with the report. It runs before the `paused` check, so `arclook pause` does not stop it.
- **Scenario:** `launchctl setenv ARCLOOK_SELFTEST ~/.zshrc`, or the variable left exported in a shell that starts Dia: Dia cannot be opened and the file is replaced. Only reachable by something already running as the user, so this is a foot-gun and denial of service, not privilege gain. **reading**
- **Fix:** accept the self-test only when the path does not yet exist (open with `O_CREAT|O_EXCL|O_NOFOLLOW`, mode 0600) and its parent folder's name starts with `trial.`. Use `_exit(0)` rather than `exit(0)` so static destructors and `atexit` handlers of the already-initialised Dia frameworks do not run.

### D5. The crash guard can miscount, and its two halves disagree about where state lives (medium-low)

- **Where:** `Core.m:131-166`; `bin/arclook:254-256`, `:295`.
- **What and scenarios:**
  1. **Second main instance within 30 s** (`open -n`, or running the binary directly): it finds the first instance's `launching` record and counts a strike although nothing crashed. A second such launch gives safe mode. The first instance's 30 s timer then deletes `strikes.plist`, so the outcome depends on timing. **reading**
  2. **Stale `launching`:** a tweak crashes once; the user switches every tweak off (or pauses). Launches then return before the guard (line 202), so `launching` is never cleared. Switching a tweak on weeks later starts with one strike. `arclook resume` clears it, `arclook on` does not. **reading**
  3. **"In a row" is not what is counted.** A normal quit inside 30 s removes `launching` but keeps the count. Crash, quick normal quit, crash gives safe mode. Only a 30 s healthy run resets the count. **reading**
  4. **Quick quits depend on `NSApplicationWillTerminateNotification`** (line 163). Whether Dia posts it on its own quit path is unverified and untested. If it does not, every quit inside 30 s is a strike, and so are force-quit, logout and the tests' own `kill`. **suspected**
  5. The add-on hardcodes `~/Library/Application Support/ArcLook/state` and the `dev.arclook` domain; the script uses `$ARCLOOK_HOME/state` and `$ARCLOOK_DOMAIN`. With either variable overridden, `resume`, `status`, `on`, `off` and `pause` act on files the add-on never reads. (The tests work around this by deleting the file by hand, `tests/run.sh:111`.) **reading**
  6. `status` reports "Safe mode: ON" from `count >= 2` without comparing `identity` (line 256), so it can report safe mode after a Dia update has already cleared it. **reading**
- **Fix:** write the pid into `launching` and ignore the record when that pid is alive; clear a stale `launching` on the no-tweaks and paused paths; reset the count on a clean quit if "in a row" is meant; have `status` ask the add-on's own logic or compare identity; document that `ARCLOOK_HOME`/`ARCLOOK_DOMAIN` are for tests only, or pass them through.

### D6. `add_load_command`: 32-bit overflow in the bounds check, out-of-bounds read (low)

- **Where:** `src/patcher/add_load_command.c:55-56` (also `:53` is fine only because `sizeof` promotes to 64-bit).
- **What:** `offset + lc->cmdsize` is `uint32_t + uint32_t`. A `cmdsize` of `0xFFFFFFF8` wraps and passes. The section loop (line 65-70) or the dylib-name read (line 77-78) then reads far outside the 1 MiB buffer.
- **Experiment:** toy executable with the `__TEXT` segment's `cmdsize` set to `0xFFFFFFF8` and `nsects` to `0x02000000`: the tool dies with SIGBUS (exit 138) instead of "malformed load command size".
- **Impact:** read-only crash, and the input is a bundle that just verified as the vendor's, so not practically exploitable. It breaks the file header's promise to refuse what it does not understand.
- **Fix:** `if (lc->cmdsize > header.sizeofcmds - offset) die(...)`.
- **Otherwise sound:** refuses fat, 32-bit, non-executable, symlink, duplicate and no-room inputs; checks the padding is zero; no byte outside the padding moves. `first_content` uses section offsets only; also taking the minimum non-zero `fileoff` of segments with `filesize > 0` would cover a segment with content but no sections. Writing in place is acceptable because the target is always a fresh clone; the two `pwrite`s are not atomic, but a torn write only ever leaves a stage copy that is rebuilt from scratch. A hard-linked input would be modified through the other name (confirmed on a toy), which `cp -Rc` never produces.

### D7. "Is Dia running" depends on the exact spelling of `ARCLOOK_APP` (low; default path unaffected)

- **Where:** `bin/arclook:46`.
- **What:** the pattern is `^${ARCLOOK_APP}/Contents/MacOS/`, used as a regular expression. `ARCLOOK_APP=/Applications/Dia.app/` (trailing slash), a symlinked or relative path, or a path with `(`, `+`, `[` never matches a running Dia, so `apply`/`restore` proceed while it is open. It also looks only at the main executable: helper processes and Sparkle's installer (which replaces the app right after quit) are not seen. **reading**; the Sparkle race is **suspected** (apply could swap an old patched build over a freshly installed update).
- **Fix:** `ARCLOOK_APP=${ARCLOOK_APP:A}` once at the top; match with a fixed string (`pgrep -f` on an escaped path, or compare `ps -axo comm=` exactly); also refuse while any process whose path starts with `$ARCLOOK_APP/` exists.

### D8. `ARCLOOK_HOME` pointed at the wrong folder destroys things (low; needs a wrong variable)

- **Where:** `bin/arclook:52-56`, `:227`.
- **What:** every locked command runs `chmod 700` on it and deletes `build.*` and `trial.*` inside it. `build.*` matches `build.gradle`, `build.xml`, `build.sh` (**experiment** on the glob). `restore --purge` runs `rm -rf` on the whole folder.
- **Fix:** create a marker file when arclook first creates the folder and refuse to use a non-empty folder without it; on purge delete only the names arclook creates, then `rmdir`.

### D9. Failures at or after the swap are handled safely but badly (low)

- **Different volume:** `renamex_np(RENAME_SWAP)` fails with EXDEV when `ARCLOOK_APP` and `ARCLOOK_HOME` are on different volumes (`cp -c` just falls back to a full copy). The app is untouched, but the user gets `atomic_swap: Cross-device link` after the whole build and trial. Check up front with `stat -f %d` on both parents and say so. **reading**
- **Old bundle cannot be deleted:** if the installed app has root-owned contents (installed by an admin or MDM, or a Sparkle update that needed elevation), the swap succeeds and `rm -rf "$new"` (line 168) fails. `set -e` ends the script before `lsregister` and before "Installed" is printed, and `stage.noindex/Dia.app` can never be removed, so every later `apply` fails at line 86. **suspected**
- **Silent exits:** `codesign` on lines 98 and 131-132 has stderr sent to `/dev/null`; if it fails, `set -e` exits with no message at all. Capture stderr and `die` with it.

### D10. Tests that pass for the wrong reason (low, but they back "tested" claims)

- `tests/run.sh:66` lock test: see D1.
- `:52-53` reproducibility: the third `apply` is unchecked. If it fails, the previous build is still installed and the hashes match.
- `:140-142` "a normal build contains no dev or test code": the `apply` is unchecked. If it fails, the dylib is missing, `strings` prints nothing, and the check passes.
- `:61-64`: the unchecked `apply` on line 61 feeds two `refuse` checks; `refuse` accepts any failure, so they pass if apply is simply broken.
- Every `refuse` check accepts any non-zero exit. Match on the expected message.
- `:108` and the tamper checks on `:127-136` treat "Dia did not come up at all" as success. The positive control on `:139` comes afterwards and covers only the last case.
- `:48` filters every line containing `_CodeSignature`, including nested helpers' seals, and `diff -rq` ignores modes and extended attributes.
- `:21` needs a genuine `/Applications/Dia.app`. After the owner's first real install the whole suite refuses to run. Fall back to the saved genuine copy.

---

## Claims in the docs that the code or tests do not deliver

| Claim | Where | Finding |
|---|---|---|
| "A second run is refused while one is in progress" | tests, `take_lock` | Not delivered (D1). |
| Trial "exits before any of Dia's own code runs"; "Dia's own code never runs" | DESIGN step 9, `arclook:142-144` | Overstated. The add-on is the last load command (`otool -L` on the dev copy), so the initialisers and `+load` methods of ArcCore, Sparkle, Lottie and SQLCipher run first. Only `main` does not run. And if the add-on fails to load, the real Dia runs for up to 15 s (in the throwaway home) before `kill -9` of the main pid only; helpers are not reaped. |
| "Check before installing: trial load (tested)" | DESIGN table | Only the success path is tested. There is no test where the trial fails and the installed app is shown unchanged. |
| "Refuses to run as root, or while Dia is open" | DESIGN step 1 | Neither is tested. The second is spelling-dependent (D7). |
| "After two launches in a row that do not stay up for 30 seconds ... (tested)" | DESIGN threats | Tested only with `abort()` during install. Not tested: the 30 s timer clears strikes; a normal quit is not a strike; `arclook resume`. "In a row" is not what the code counts (D5). |
| "Tweaks are off by default. Switches live in the `dev.arclook` domain" | DESIGN, PRINCIPLES 1 | The `NSUserDefaults` path is never exercised: every launch test sets `ARCLOOK_TWEAKS` in a dev build. `on`, `off`, `list`, `pause`, `resume` and `status` have no tests. Also `initWithSuiteName:` searches the global and argument domains too, so `defaults write -g paused 1` or a `-sidebarDoubleClick YES` launch argument would count; `CFPreferencesCopyAppValue` on the exact domain would not. |
| "Exactly three things differ ... (one load command) (tested)" | DESIGN | The test does not look at how the binary differs, what the entitlements are, or modes/xattrs. |
| "Every helper keeps The Browser Company's signature, sandbox and hardened runtime" | DESIGN step 7 | One helper's signature is tested; sandbox and runtime flags are not. |
| "Loads only macOS, the vendor's code and one exact add-on build (tested: swapped, modified, injected)" | DESIGN | Tested with an ad-hoc library only. See H2 on the team arm. |
| "The saved copy is re-verified every time it is used" | DESIGN, PRINCIPLES loader 4 | True for the saved copy itself. But `apply` verifies it (line 198) and then clones it (line 87) without verifying the clone, unlike `restore` (line 219-220). See H3. |
| "The build is reproducible (tested)" | DESIGN | Test can pass vacuously (D10). The build id covers source text only, not compiler, flags or environment, and source order follows locale collation. |
| "Apple-issued Developer ID chain" | `arclook:28` comment | The requirement is `anchor apple generic`, which is any Apple-issued chain. See H1. |
| Development runs "only on copies under `build/`" | PRINCIPLES dev 1 | Convention only (D3). |
| "restore ... byte for byte (tested)" | README, PRINCIPLES | Contents yes; metadata is not compared. Likely true with clones. |
| A tweak "never reads ... tabs, history" | PRINCIPLES tweak 2 | The one tweak walks the whole main menu, including History, Tabs and Window, comparing titles. Harmless, but not literally what the rule says. |
| README "what you give up" | README | Complete for passkeys and keychain groups. The genuine app also has `aps-environment` and `associated-domains` (`applinks:share.diabrowser.engineering`), which the patched copy loses and the README does not mention. |

---

## Hardening suggestions (not defects)

- **H1. Vendor requirement.** `anchor apple generic and identifier ... and certificate leaf[subject.OU] = TEAM` cannot be forged by an outsider (Apple controls the OU), so it is strict enough against tampering. It also accepts Mac App Store and Apple Development certificates of the same team. The canonical Developer ID form adds `certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists`. Consider adding `and notarized`.
- **H2. Library constraint (suspected).** The vendor arm is `team-identifier` alone inside `$or`. Requiring `team-identifier` *and* `validation-category = 6` (Developer ID) in an `$and` would rule out a hand-built signature that merely claims that team id. I could not test whether macOS would accept such a signature; add a test with a self-signed library either way.
- **H3. TOCTOU.** In `build_patched`, clone first, verify the clone with `is_genuine`, then patch. This closes the gap between line 198 and line 87. The remaining gaps (stage and tools folders writable by the same user between verify and swap) are inside the stated threat model.
- **H4. Environment.** `uname` (line 38) and `sleep` (line 152) are the only commands not called by absolute path. The script is `#!/bin/zsh`, so `~/.zshenv` runs first and can define functions or aliases; use `#!/bin/zsh -f`. `/usr/bin/clang` honours `CPATH`, `LIBRARY_PATH`, `SDKROOT`, `DEVELOPER_DIR` and `CCC_OVERRIDE_OPTIONS`, which can change what is compiled without changing the build id; run the compiler and `codesign` under `/usr/bin/env -i` with a fixed `PATH` and `HOME`.
- **H5. Trial.** On timeout, also kill leftover processes whose path starts with the stage bundle. Check that the report's `build=` equals the build id just compiled. A quarantined, never-opened Dia may be blocked by Gatekeeper when run directly, which would surface as the misleading "add-on did not load" (suspected).
- **H6. `ALHook`** (`Core.m:46-52`): store `*original` before installing the replacement, so no caller can see the hook with a NULL original.
- **H7. Tweak table:** add `_Static_assert(sizeof(ALTweak) % _Alignof(ALTweak) == 0, ...)` and ignore the table if `size % sizeof(ALTweak) != 0`. Reject duplicate keys and the reserved key `paused`.
- **H8. `cmd_switch`:** `grep -qxF`. Reject unknown arguments to `restore` (a mistyped `--purge` silently just restores).
- **H9. macOS version:** check for macOS 14 up front; `--library-constraint` otherwise fails late and silently (D9).

## Areas where I found nothing serious

- **Loss of the genuine copy or a missing app.** The saved copy is replaced only while a genuine app is installed. The swap is atomic and every failure before it leaves the installed app untouched. `rm -rf` targets are all `${var:?}`-guarded.
- **Quoting and `set -e`.** zsh does not word-split, and the default `ARCLOOK_HOME` with a space is handled everywhere. `local x; x=$(...)` is used consistently, so failures inside `build_patched` do stop the script (checked in a toy). The one deliberate split, `${=ARCLOOK_EXTRA_SOURCES}`, breaks if the repository path has a space (tests only).
- **`atomic_swap.c`.** Correct. Fails cleanly on a missing path.
- **Core before `main`.** `NSBundle`, `NSUserDefaults`, `dispatch_after` on the main queue and `NSNotificationCenter` in a constructor are fine in practice here, since AppKit and Foundation are already initialised. The section lookup works (48-byte entries, 8-byte alignment, confirmed in the built dylib). Helpers do not load the add-on, and the bundle-id gate covers any other host.
- **The tweak.** No recursion. It takes the gesture only when Dia's own menu item exists, is enabled and handles the action; otherwise Dia's handler runs. The menu is looked up on every click, so a rebuilt menu is fine. "Open Command Bar" is in the File menu, ahead of the menus that carry page titles, so a page titled "Open Command Bar" cannot be matched first today. Limiting the search to the File menu would make that permanent. Title matching means a localised Dia falls back to Dia's behaviour.
- **Dev code.** `inspector.m` and `probe.m` are acceptable as dev-only tools. The concern is only that they can reach the real app (D3).

## Nits

- `Core.m:1-9` header lists "paused" before "self-test"; the code does self-test first.
- `cmd_list` shows "off" for a switch written as a string `YES`, which the add-on treats as on.
- `status` exits silently under `set -e` if `codesign -dvv` fails on line 242.
- `scripts/dev.sh:53-55` "isolation check" proves the environment arrived, not that Dia honoured `CFFIXED_USER_HOME`; and it runs after Dia has started.
- The build id hashes file contents without file names.
