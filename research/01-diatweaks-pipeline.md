# DiaTweaks: patch / install / sign / update / restore pipeline

Study of the unofficial DiaTweaks project at commit `d39c8c5`, read-only. Nothing from the repo was built or run. Paths are relative to `research/reference/DiaTweaks/` unless absolute. The repo has no licence, so techniques are described in my own words and only short commands or flags are quoted.

Labels used below:

- **Fact**: read directly in the source at the cited line.
- **Inference**: my reasoning from the source or from how macOS works; not stated by the project and not tested.
- **Unconfirmed**: could not be settled by reading alone.

Two read-only checks were made against the installed `/Applications/Dia.app` 1.63.0 (`codesign -dvv`, `codesign -d --entitlements -`, `PlistBuddy Print`). It is the unmodified official app: Developer ID, Team `S6N382Y83G`, flags `0x10000(runtime)`, no `DiaPatches` key in Info.plist. DiaTweaks is not installed on this Mac.

---

## 0. The pieces

| Piece | What it is | Source |
|---|---|---|
| `install.sh` | First install from a git clone: builds everything, copies it into the support folder, calls `diapatch install --relaunch` | `install.sh` |
| `diapatch` | Objective-C command-line tool that does all the patching, signing, downloading, swapping and restoring. Also doubles as a native-messaging host for the password tweaks | `src/diapatch/*.m` |
| `diatweaks` | Rust front end (menus, confirmations, doctor, pause). Calls `diapatch` for anything that changes Dia | `cli/src/*.rs` |
| `DiaPatches.dylib` | The in-process add-on. Out of scope here except where it drives the pipeline (safe mode, update scheduling, install on quit) | `src/dylib/` |
| Support folder | `~/Library/Application Support/DiaPatches` (override `DIAPATCH_HOME`) | `src/diapatch/main.m:1402` |
| Cache folder | `~/Library/Caches/DiaPatches` (override `DIAPATCH_CACHE`) | `main.m:1403` |

---

## 1. How Dia is modified on disk

### Facts

**Layout of the support folder** (`main.m:1402-1408`, `install.sh:35-37,149-165`, purge list at `main.m:1221-1224`):

| Path under `~/Library/Application Support/DiaPatches/` | Contents |
|---|---|
| `pristine/Dia.app` | The untouched official Dia. `pristine` is a symlink to `pristine.noindex` so Spotlight does not list a second Dia (`main.m:504-524`) |
| `staged/Dia.app` | A freshly built patched Dia waiting to be swapped in. Also a symlink to `staged.noindex` |
| `staged/ready` | Text file holding the inode number of `staged/Dia.app`; marks the build as complete (`main.m:492-500,550`) |
| `staged/DiaTweaks/` | A downloaded DiaTweaks release waiting to be installed |
| `DiaPatches.dylib` | The add-on that the patched Dia loads |
| `bin/diapatch`, `bin/diatweaks` | The tools |
| `patches.json`, `app-icons/`, `icons/` | Tweak list and icon assets |
| `identity`, `dia-app`, `source-dir`, `release.plist` | Remembered signing identity override, Dia's location, the source clone's path, installed release tag and digest |
| `safe-mode.plist`, `paused` | Runtime state, written next to the dylib |
| `local/` | User's own tweaks (`.m`, `.patch`, or prebuilt `.dylib`) |
| `diapatch.log` | Log, which is also the lock file |

**The patched copy is the real app.** The patched bundle is built in `staged/Dia.app.building`, moved to `staged/Dia.app`, then swapped over the installed app at its normal location, by default `/Applications/Dia.app` (`main.m:538-553`, `apply()` at `main.m:1072-1090`). There is no separate "DiaTweaks Dia" app; the official bundle is replaced in place and the original lives on only as `pristine/Dia.app`.

**Build steps for a patched Dia** (`build()`, `main.m:538-553`), in order:

1. Clone the pristine bundle with `clonefile` (APFS copy-on-write), falling back to `ditto` across volumes, then clear all extended attributes with `xattr -cr` (`main.m:190-194`).
2. Insert one load command into the main executable `Contents/MacOS/Dia` (name read from `CFBundleExecutable`, `main.m:539,545`).
3. Edit `Contents/Info.plist`: set `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` to false, delete `SUFeedURL`, add `DiaPatches = true` (`main.m:397-406`).
4. Delete `Contents/embedded.provisionprofile` (`main.m:546`).
5. Optionally re-point `Assets.car` at an icon catalog outside the bundle and patch a Morning Brief language file (`main.m:547`, `AppIcon.m:143-169`).
6. Re-sign the bundle (section 2).
7. Strip `com.apple.quarantine` from the result, move it to `staged/Dia.app`, unregister it from Launch Services, write the `ready` marker (`main.m:549-550`).

**The load command** (`addLoadCommand()`, `main.m:317-395`):

- Written by DiaTweaks' own code, not by `insert_dylib`, `optool` or `install_name_tool`.
- Type `LC_LOAD_WEAK_DYLIB`, so Dia still launches if the dylib is missing (`main.m:375`).
- The name is the **absolute path** of `DiaPatches.dylib` in the support folder (`main.m:539,545`), so the patched binary is specific to this user's home folder.
- Target must be a regular file (not a symlink), thin arm64 `MH_MAGIC_64`; fat binaries are refused (`main.m:319-332`).
- All existing load commands are bounds-checked first. The new command goes into the zero padding between the end of the load commands and the first `__TEXT` section; if there is not enough room, or the padding is not all zeros, the build is recorded as unpatchable (`main.m:336-369`).
- Idempotent: an identical weak-load entry is detected and nothing is written (`main.m:349,366`).
- The edit is made on a cloned sibling `Dia.tmp` and renamed into place, so a mapped binary is never changed underneath a running process (`main.m:380-394`).

**The dylib's location and permissions:**

- Stored at `~/Library/Application Support/DiaPatches/DiaPatches.dylib`, outside the app bundle.
- `install.sh` puts it there with plain `cp` then `mv -f` (`install.sh:151,159`). Release updates put it there with a rename (`main.m:1045`).
- No `chmod`, `chown`, ACL or immutable flag is applied anywhere in the pipeline. The only explicit modes in `src/diapatch` are `0700` on the temporary key folder (`main.m:432`) and on `passwords-launch` (`PasswordsLaunch.m:410-411`), and `0600` on two lock files.
- **Inference:** with the default umask the dylib is `0644` owned by the user in a `0755` folder, so every process running as the user can replace it. The README says as much (`README.md:114`).

### Other on-disk changes outside the support folder

- `/Applications/.DiaTweaks/Dia.app`: a second clone of the official Dia, made only when the 1Password tweak is used (`PasswordsLaunch.m:20,375-401`).
- A `Headless.app` wrapper next to a pristine copy, made of an Info.plist with `LSUIElement` plus symlinks into the real bundle (`PasswordsLaunch.m:84-105`).
- A `diatweaks` symlink in `/opt/homebrew/bin`, `/usr/local/bin` or `~/.local/bin` (`install.sh:170-186`).
- Native-messaging host manifests in `~/Library/Application Support/Google/Chrome/NativeMessagingHosts` or `…/Dia/User Data/NativeMessagingHosts` that point at `bin/diapatch` (written by the dylib, `src/dylib/StdPatch/Hosts.m:14-28`; removed at `main.m:1189-1209`).
- Preferences domain `com.diapatches` (`TweakPrefs.m:3-6`).

---

## 2. Code signing

### 2.1 The identity

**Facts** (`main.m:409-469`):

- Name: `DiaPatches Local Signing` (`main.m:21`).
- Created on first use if `security find-identity -p codesigning <keychain>` does not list it (`main.m:411,417,463`).
- Generated with `/usr/bin/openssl req -x509 -new -newkey rsa:2048 -nodes -sha256 -days 7300` (`main.m:434`): a self-signed RSA-2048 certificate valid 20 years, with `CA:FALSE`, `keyUsage digitalSignature`, `extendedKeyUsage codeSigning` (`main.m:428-430`).
- The private key is written **unencrypted** (`-nodes`) to `key.pem` in `$TMPDIR/diapatch-identity-<pid>/` (folder mode `0700`), bundled into a PKCS#12 with the fixed password `diapatch`, and the folder is deleted afterwards with an ordinary remove (`main.m:425-440`).
- Imported into the user's **login keychain** with `security import … -k <keychain> -f pkcs12 -P diapatch -T /usr/bin/codesign` (`main.m:438`). The login keychain is found with `security default-keychain -d user`, falling back to `login.keychain-db` or `login.keychain` (`main.m:445-456`).
- No trust settings are changed: there is no `add-trusted-cert` and no `set-key-partition-list` anywhere in the repo (grep, zero hits). The certificate stays untrusted; `codesign` can still sign with it.
- The key is not imported as non-extractable (no `-x`).
- Overrides: `DIAPATCH_IDENTITY` or the saved `identity` file select another identity (`main.m:459-460,1106,1112`).
- Fallback: if the keychain is locked or missing, it signs ad hoc (`-`) and warns that Dia will then ask for keychain and screen-sharing access after every update (`main.m:465-468`).

**Inference:** `-T /usr/bin/codesign` puts `codesign` on the key's access list, so signing needs no prompt. Since any process may run `/usr/bin/codesign`, any process running as the user can sign anything with this identity while the login keychain is unlocked. The README states this outcome (`README.md:115`).

### 2.2 How the app is signed

**Facts** (`sign()`, `main.m:476-490`):

- One command on the outer bundle: `codesign --force --timestamp=none --sign <identity> [--keychain <login keychain>] --entitlements <temp plist> <app>`.
- No `--deep`.
- No `--options runtime`, so the new signature has no hardened-runtime flag.
- No `--preserve-metadata`.
- Entitlements file contains exactly three keys (`main.m:480-484`):
  - `com.apple.security.device.audio-input`
  - `com.apple.security.device.camera`
  - `com.apple.security.personal-information.location`

**Dia's original entitlements** (read from the installed 1.63.0) and what happens to each:

| Original entitlement | Kept? |
|---|---|
| `com.apple.security.device.audio-input` | Kept |
| `com.apple.security.device.camera` | Kept |
| `com.apple.security.personal-information.location` | Kept |
| `com.apple.application-identifier` (`S6N382Y83G.company.thebrowser.dia`) | Dropped |
| `com.apple.developer.team-identifier` | Dropped |
| `com.apple.developer.aps-environment` (push) | Dropped |
| `com.apple.developer.associated-domains` (`applinks:share.diabrowser.engineering`) | Dropped |
| `com.apple.developer.web-browser.public-key-credential` (passkeys) | Dropped |
| `keychain-access-groups` (`…browser.webauthn`, `…browser.auth`) | Dropped |

The stated reason for dropping them is that entitlements tied to The Browser Company's provisioning profile make macOS refuse to launch a re-signed Dia (`main.m:478`). The profile itself is deleted for the same reason (`main.m:546`).

**Helpers and nested code.** The pipeline never signs anything inside the bundle; "Helper" does not appear in `main.m`.

- **Inference:** because `--deep` is not used, the nested code keeps The Browser Company's original signatures, hardened runtime and entitlements. That covers `ArcCore.framework`, the eight `Browser Helper*.app` bundles under `ArcCore.framework/Versions/A/Helpers/`, `Sparkle.framework` and its XPC services, and the other frameworks. Only the main executable and the bundle seal change. Renderer and GPU sandboxing should therefore be unchanged.
- **Unconfirmed:** not checked on a patched bundle, since none exists on this Mac.

**The dylib and tools:**

- Source install: the Makefile never calls `codesign` (grep). **Inference:** the dylib and `diapatch` carry only the linker's automatic ad hoc signature.
- Release update: `DiaPatches.dylib`, `diapatch` and `diatweaks` from the downloaded zip are each signed with `codesign --force --timestamp=none --sign <local identity>` (`signBinary()`, `main.m:471-474,1022-1026`). No entitlements, no runtime flag.
- Local tweaks are compiled inside Dia and signed ad hoc (`src/dylib/Local/Local.m:261`).

### 2.3 Why hardened runtime is off

- **Fact:** it is off because `codesign --force` without `--options runtime` drops the flag. The README confirms the result (`README.md:114`). No source comment gives a reason.
- **Inference:** with hardened runtime on, library validation would refuse a dylib that has no Team ID matching the main binary. The standard way round that is the `com.apple.security.cs.disable-library-validation` entitlement, which DiaTweaks does not use. Dia's main executable currently carries no `com.apple.security.cs.*` entitlements at all, so a re-sign with hardened runtime plus only that one exception looks feasible. This is the single most useful thing for our design to test.
- **Inference:** the three kept entitlements are hardened-runtime resource entitlements. Without the runtime flag they are probably not needed; they are harmless.

### 2.4 What breaks, and each workaround

| Breakage | Cause | DiaTweaks' workaround |
|---|---|---|
| Keychain prompt for "Dia Safe Storage" (the key that encrypts saved passwords and cookies) | The keychain item's access list names the official signature; the patched app has a different one | None technical. The user is told to enter their Mac password and click Always Allow (`main.m:1086-1088`, `README.md:49,147`). The stable self-signed identity keeps the designated requirement constant, so the prompt should appear once rather than per update; an ad hoc fallback would prompt every update (`main.m:465`) |
| Screen Recording permission | TCC ties the grant to the signature | `tccutil reset ScreenCapture company.thebrowser.dia`, only when the designated requirement actually changed, then the user re-grants (`main.m:1063-1070`) |
| Passkeys on this Mac (Touch ID, Apple Passwords) | `web-browser.public-key-credential` entitlement dropped | Off by default. Optional tweak: `diapatch`, acting as a native-messaging host, launches the **pristine** Dia with its own profile under `passkey-helper/`, in a small real window, and drives it over `--remote-debugging-pipe` to perform the WebAuthn call (`Passkeys.m:220-246,505-566`). It copies Dia's account store files into that profile (`Passkeys.m:149-162`) and sets `webauthn.allow_with_broken_certs` there (`Passkeys.m:180,199-201`) |
| Apple Passwords / iCloud Passwords extension | Apple's helper has a launch constraint that checks its parent is a recognised browser | Optional tweak: the host manifest is redirected to `diapatch`, which starts the pristine Dia headless and gets Apple's helper started as its child (below) |
| 1Password | 1Password's helper checks the browser that started it | Same relay, using a clone at `/Applications/.DiaTweaks/Dia.app` because 1Password's sandbox only reads apps under `/Applications` (`PasswordsLaunch.m:374-401`) |
| iCloud | Dia has no iCloud entitlements to lose. "iCloud" here means iCloud Passwords and passkeys only | As above |
| Push (`aps-environment`), universal links (`associated-domains`), keychain access groups | Entitlements dropped | No workaround in the pipeline. README says website notifications still work (`README.md:182`). **Unconfirmed:** what Dia stores in the `…browser.auth` group and whether sign-in is affected |

**How the password relay works** (`PasswordsHost.m:88-97`, `PasswordsLaunch.m:127-140,199-259,403-441`, `PasswordsHandoff.m:48-95`):

1. The patched Dia starts `diapatch` as the native-messaging host. `diapatch` checks that its parent process's code hash equals the on-disk patched Dia (`PasswordsIdentity.m:51-53`).
2. `diapatch` launches the genuine Dia with `--headless=new --use-mock-keychain --user-data-dir=<scratch> --browser-subprocess-path=<diapatch>`, a private `CFFIXED_USER_HOME`, and TCC responsibility disclaimed through the private `responsibility_spawnattrs_setdisclaim` call (`Disclaim.m:4,25`).
3. The genuine Dia therefore runs `diapatch` as its "subprocess". That child connects back over a Unix socket. The listener accepts it only if its audit token's code hash equals this same `diapatch` and its parent is the Dia just launched (`PasswordsLaunch.m:209-214`, `PasswordsIdentity.m:55-57`).
4. The original stdin/stdout/stderr are passed over the socket, and the child `execve`s the real password helper. The helper now has a genuine Dia as parent and the patched Dia's pipes as its stdio.
5. A watchdog process kills the hidden Dia if the launcher dies (`PasswordsLaunch.m:148-188`).

---

## 3. Updates

### 3.1 Disabling Dia's own updater (Sparkle)

**Facts:**

- Static, in Info.plist: `SUEnableAutomaticChecks = NO`, `SUAutomaticallyUpdate = NO`, `SUFeedURL` deleted (`main.m:402-404`). `SUPublicEDKey` is left in place. Sparkle.framework is left in the bundle.
- Runtime, in the dylib: four methods on `SPUUpdater` are hooked (`Updates.m:396-411,421-424`). `automaticallyChecksForUpdates` always answers NO; background checks do nothing; a manual "Check for Updates" shows DiaTweaks' own alert; `startUpdater:` is still passed through. Each hook records Sparkle's live feed URL into the preference `diaFeed`, so DiaTweaks follows the user's channel (stable or Early Birds).
- The comment at `Updates.m:410` notes that Dia's own "Automatically update Dia" setting can switch Sparkle's schedule back on, which is why the runtime hook exists.

**Inference:** at safe-mode level 2 the dylib returns before installing these hooks (`src/dylib/DiaPatches.m:19`), so only the Info.plist keys hold Sparkle off. **Unconfirmed:** whether Sparkle can then update the patched bundle in place.

### 3.2 Detecting, downloading, verifying and re-patching a new Dia

**Facts** (`update()`, `main.m:1154-1181`):

- **Feed:** the Sparkle appcast, by default `https://releases.diabrowser.com/BoostBrowser-updates.xml` (`main.m:19`). Precedence: `DIAPATCH_FEED` env, then the saved `diaFeed` preference, then the pristine app's `SUFeedURL`, then the default (`main.m:627-630`).
- **Fetch:** `/usr/bin/curl -fsSL --proto =https --proto-redir =https --max-time N` (`main.m:178-183`). `file://` is allowed only when `DIAPATCH_HOME` is set, which is the test mode.
- **Selection:** full (non-delta) enclosures on the default channel whose `minimumSystemVersion` this Mac meets; highest build number wins (`main.m:600-625`). Feed text is cached five minutes (`main.m:633-651`).
- **Forward only:** a release is taken only if its build number is greater than the pristine copy's (`main.m:1158`).
- **Download:** to `~/Library/Caches/DiaPatches/download/Dia.zip`, unpacked with `ditto -x -k`, extended attributes cleared (`main.m:1162-1172`).
- **Verification** (`main.m:1173-1174`, `verifyOfficial()` at `main.m:268-278`):
  1. The unpacked app's `CFBundleVersion` must equal the build the feed advertised.
  2. `CFBundleIdentifier` must be `company.thebrowser.dia`.
  3. `codesign --verify --deep --strict -R '=anchor apple generic and certificate leaf[subject.OU] = "S6N382Y83G"'`.
  4. `spctl --assess --type execute` (Gatekeeper assessment).
- **Not checked:** the Sparkle EdDSA signature (`sparkle:edSignature`) is never read, and neither is the enclosure's length or any digest. No `stapler validate`.
- **Inference:** step 4 is where notarization is enforced, if at all, since current Gatekeeper policy requires it for Developer ID apps. The requirement string in step 3 does not pin the Developer ID certificate type, only Apple's root and the team's OU; in practice only The Browser Company can hold such a certificate.
- **Re-patch:** `build()` runs on the verified download; only if that succeeds does the download replace `pristine/Dia.app` (`main.m:1175-1177`). The previous pristine copy is discarded, so there is no older Dia to roll back to.
- **Unpatchable builds:** if verification or patching fails for a reason that would repeat, `unpatchable.plist` records the build number, a reason, and the SHA-256 of the `diapatch` binary. Automatic download skips that build until `diapatch` itself changes (`main.m:1137-1152,1176`). The user stays on the old patched Dia.

**When checks happen** (dylib, `Updates.m:185-199,419-438`): three seconds after Dia launches, and when the user opens Settings → Home, at most once a minute. There is no background agent; the README says so (`README.md:119,159-163`). Automatic checks are skipped while tweaks are paused or in safe mode (`Updates.m:186`).

### 3.3 DiaTweaks' own releases

**Facts:**

- **Build and publish:** a GitHub Actions workflow on tag push runs `scripts/package`, which builds and zips `diapatch`, `DiaPatches.dylib`, `patches.json`, `diatweaks` and `app-icons` into `DiaTweaks.zip` and uploads it to a draft release (`scripts/package:17-20`, `.github/workflows/release.yml:26-33`). The zip's contents are not signed and there is no provenance attestation.
- **The zip can be replaced under an existing tag.** The workflow has a manual trigger that re-uploads with `--clobber` (`release.yml:6-10,33`). CONTRIBUTING describes moving a tag and re-running it so "everyone gets it as an update", and says to keep GitHub's immutable releases switched off (`CONTRIBUTING.md:59`).
- **Discovery** (`latestTweaks()`, `main.m:801-857`): a `curl -I` on `https://github.com/JaceThings/DiaTweaks/releases/latest`, reading the tag from the redirect; then the HTML page `…/releases/expanded_assets/<tag>` is fetched and scraped with regular expressions for the asset link, its `sha256:` digest and its size (`main.m:753-799`). A GitHub-API-style JSON path exists for tests (`main.m:712-729,807-815`).
- **Verification:** the downloaded zip's SHA-256 must equal the digest scraped from that page (`main.m:954`). That is the only check. The digest and the zip come from the same site over the same channel.
- **"Newer" means "different":** an update is offered when the digest differs from the installed one (`main.m:892-903`). Version numbers are not compared, so a replaced or older zip is installed like any update. The one exception: a source build whose commit is at or ahead of the release tag is not offered the release, decided by asking GitHub's compare endpoint (`main.m:859-890`).
- **Staging:** unzip to `staged/DiaTweaks.building`, strip quarantine, check all five expected items exist, write `release.plist`, move to `staged/DiaTweaks` (`main.m:955-959`).
- **Applying** (`applyTweaks()`, `main.m:1007-1054`): sign the three binaries with the local identity, strip quarantine, record each staged item's inode in `.applying`, then rename each into place with signals blocked. Afterwards run the new `diapatch local adopt` and `diapatch local build` (`main.m:999-1005,986-997`). Dia is then re-patched with `install --relaunch` (`cli/src/update.rs:69-74`).
- **Source builds are left alone:** `install.sh` deletes `release.plist` and any staged release (`install.sh:162-163`), and the dylib does not auto-download or auto-install DiaTweaks for a source build (`Updates.m:42-47,379,433`).

### 3.4 "Download and install on quit"

**Facts** (`Updates.m:49-54,375-385,425-438`):

- Each of Dia and DiaTweaks has a level: off, show only, download, download and install on quit. The default when unset is the last one (`Updates.m:51-54`).
- At launch, if an update is available and the level is download or higher, the dylib runs `diapatch update` or `diapatch self-update` in the background, which stages it.
- When Dia quits, if something is staged and the level is install, the dylib starts `diapatch apply --wait <Dia's pid> [--dia] [--tweaks]` and exits. `diapatch` detaches into its own session, waits up to 60 seconds for Dia to be gone, and aborts if the quit was cancelled (`main.m:302-308,1445,1456-1460`).
- `apply` then swaps the staged patched Dia over the installed one and/or installs the staged DiaTweaks files. It does not reopen Dia in this path; "Update and Relaunch" adds `--relaunch` (`Updates.m:97-103`).
- Nothing staged is re-verified at apply time. `apply` checks the `ready` inode marker, that Dia is not running, and that the installed app has not been replaced by a different official build (`main.m:1073-1078`).

---

## 4. Reliability machinery

### 4.1 Crash detection and safe mode (dylib, `src/dylib/SafeMode/SafeMode.m`)

**Facts:**

- State lives in `safe-mode.plist` beside the dylib and is keyed to the dylib's Mach-O UUID, so a new DiaTweaks build starts clean (`SafeMode.m:65-70,112-120,126-130`). It is **not** keyed to Dia's version.
- At launch the main process marks `launching = YES` with its pid and time (`SafeMode.m:148`). The mark is cleared after 180 seconds alive or on a normal quit (`SafeMode.m:6,98-110,132,150`).
- If the mark is still set at the next launch, a crash is counted only when a crash report for that pid, newer than the launch time, exists in `~/Library/Logs/DiagnosticReports` (`SafeMode.m:79-96,136`).
- Two counted crashes in a row escalate, one step at a time (`SafeMode.m:138-147`):
  1. the user's local tweaks are switched off;
  2. level 1: no tweaks are installed, but the Settings page and update machinery still load (`DiaPatches.m:26-29`);
  3. level 2: the dylib does nothing at all (`DiaPatches.m:19`).
- One clean launch at level 2 steps back to level 1, once per build (`SafeMode.m:104-108`). A Settings button leaves safe mode (`SafeMode.m:153-156`).
- Helper processes are recognised by name or `--type=` and skipped entirely (`SafeMode.m:55-63`).

### 4.2 Pause and resume

**Facts:** a `paused` file in the support folder (`cli/src/pause.rs:27-38`, `SafeMode.m:46-53`). `diapatch` treats tweak switches as off while it exists or while safe mode is on (`TweakPrefs.m:18-22`). A Dia launched while paused installs no hooks, so resuming needs a relaunch (`pause.rs:93-99`). Crashes while paused are not counted (`SafeMode.m:133-134`).

### 4.3 Doctor (`cli/src/doctor.rs`)

**Facts:** read-mostly checks, each with a suggested fix:

- Dia exists, is not on a disk image, is arm64, and is patched (`doctor.rs:64-93`).
- The support folder and everything directly in it belong to the user and are writable (`doctor.rs:95-119`).
- `diapatch` and `patches.json` are present and readable (`doctor.rs:121-132`).
- A staged Dia without a valid `ready` marker, or a DiaTweaks update stopped partway, is reported; finished leftovers are deleted, but only while holding `diapatch`'s log lock so a running update is never disturbed (`doctor.rs:134-193`).
- Notes whether tweaks are paused or in safe mode (`doctor.rs:195-202`), and reports local-tweak problems.

It does not verify any signature, the pristine copy, the dylib's integrity, or the keychain identity.

### 4.4 When a Dia update breaks a tweak

**Facts:**

- Each tweak lists the Dia classes it depends on; if one is missing the tweak stays off and shows as unavailable (`CONTRIBUTING.md:26`). Detail belongs to the other report.
- If the new Dia cannot be verified or patched at all, it is recorded as unpatchable and the old patched Dia stays (section 3.2).
- If it patches but crashes, safe mode catches it after two crashes.
- There is no trial launch of the new Dia with the dylib before the swap, and no rollback to the previous Dia version.
- In safe mode or while paused, automatic update checks stop (`Updates.m:186`), so the DiaTweaks release that would fix the crash is not fetched until the user checks by hand.

### 4.5 Recovering a half-finished install

**Facts:**

- **One run at a time:** `diapatch` holds an exclusive `flock` on `diapatch.log` for its whole run (`main.m:1461-1464`); the Rust CLI holds a second lock, `.diatweaks.lock`, with a five-second wait (`cli/src/lock.rs:21-59`).
- **Build elsewhere, swap atomically:** bundles are built under a `.building` name, then exchanged with the target using `renamex_np(RENAME_SWAP)`, or `rename` when the target does not exist; across volumes it copies to `<target>.incoming` first (`main.m:202-212,237-247`).
- **Signals held off during swaps:** SIGINT, SIGTERM and SIGHUP are blocked around every swap (`main.m:214-222,239,1038`). `install.sh` does the same around its renames and ignores them while `diapatch` runs (`install.sh:154-168,188-190`). The Rust CLI lets downloads be interrupted but waits for swaps to finish (`cli/src/update.rs:29,47-51`).
- **Completion marker:** `staged/ready` holds the staged bundle's inode. A staged bundle without a matching marker is treated as unfinished and deleted on the next `apply` (`main.m:492-502,1075`).
- **Resumable tweak install:** `.applying` records the inode of each staged item, so a resumed run never swaps an already-replaced old file back in (`main.m:1018-1046`).
- **Deletes that cannot half-happen:** things are renamed to `.trash` first and deleted from there; undeletable leftovers are set aside as `.trash-<uuid>` and retried on later runs (`main.m:125-146`).
- **Ordering:** `install.sh` lands `patches.json` and the dylib before the binaries, so a failure cannot leave a new `diapatch` reading an old list (`install.sh:154-160`).
- **Quit handling:** if Dia cancels its own quit (a "Leave site?" prompt), nothing is changed (`main.m:307-308,1457-1460`).
- **Quarantine repair:** every install and apply strips `com.apple.quarantine` from the support folder and the patched Dia, and recovers the dylib from the Bin if the user clicked "Move to Bin" on Gatekeeper's alert (`main.m:905-935`).
- **Ownership diagnostics:** root-owned leftovers from an earlier `sudo` run are detected up front with the exact `chown` to run (`install.sh:55-63`, `main.m:84-92,224-235`).
- Re-running `install.sh` or `diatweaks update` is the universal recovery; both are safe to repeat.

### 4.6 Restore

**Facts** (`cli/src/restore.rs:56-137`, `uninstall()` at `main.m:1238-1257`):

1. Two or three confirmations in the CLI. Staged-update markers are hidden while Dia quits so install-on-quit does not race the restore (`restore.rs:17-54,98-106`).
2. Refuses while Dia is running (`main.m:1239`).
3. If the installed app does not claim The Browser Company's Team ID, a pristine copy must exist (`main.m:1240-1241`).
4. Removes the password relay leftovers, the native-messaging manifests that point at `diapatch` (putting back any originals it had set aside), and `/Applications/.DiaTweaks` (`main.m:1242-1244,1189-1209`).
5. Clones `pristine/Dia.app` and swaps it over the installed app, then re-registers it with Launch Services (`main.m:1246-1253`). **The pristine copy is not re-verified at this point.**
6. Resets the Screen Recording grant if the signature changed (`main.m:1254`).
7. Deletes anything staged. With `--purge`, deletes a fixed list of DiaTweaks' files, caches and the `diatweaks` symlink (`main.m:1211-1236`).

**Left behind:**

| Left behind | Evidence |
|---|---|
| The `DiaPatches Local Signing` certificate and private key in the login keychain | Fact, `README.md:120`; nothing in `uninstall()` or `purge()` touches the keychain |
| The whole support folder, unless `--purge` | Fact, `main.m:1256` |
| `local/` tweaks, and the support folder itself if it still holds anything, even with `--purge` | Fact, `main.m:1232-1235` |
| Tweak settings in the `com.diapatches` preferences domain | Fact, `restore.rs:132` |
| The source clone (`~/DiaTweaks`) and any Rust toolchain the installer added | Inference; nothing removes them |
| The "Always Allow" entry for the locally signed Dia on the "Dia Safe Storage" keychain item, and TCC grants other than Screen Recording | Inference; nothing removes them. Combined with the surviving key, this matters (critique item 1) |

---

## 5. Privileged operations

| Operation | Fact / where |
|---|---|
| `sudo` / root | Never used. `install.sh`, `diapatch` and `diatweaks` all refuse to run as root unless an override env var is set (`install.sh:31-33`, `main.m:1372-1374,1415-1418`, `cli/src/main.rs:207`) |
| Launch daemons | None |
| Launch agents | None created at this commit. `diapatch` only removes a legacy `~/Library/LaunchAgents/com.diapatches.passwords.plist` with `launchctl bootout` (`main.m:965-979`) |
| Login items | None |
| App Management (TCC) | Needed by whatever runs `diapatch` to replace `/Applications/Dia.app`; the error text sends the user to System Settings → Privacy & Security → App Management (`main.m:232`) |
| Screen Recording (TCC) | `tccutil reset ScreenCapture company.thebrowser.dia` when the signature changes (`main.m:1067`) |
| Automation / Apple events | `osascript -e 'tell application id "company.thebrowser.dia" to quit'` (`main.m:1128`, `cli/src/dia.rs:339,382`). **Inference:** may trigger an Automation consent prompt |
| Keychain | Imports a signing identity into the login keychain (section 2.1) |
| Quarantine | Stripped from: the source clone before building (`install.sh:84-89`), the incoming files (`install.sh:153`), the whole support folder and patched Dia on every install/apply/repair (`main.m:926-935`), downloaded releases (`main.m:955`), the staged patched Dia (`main.m:549`), and four files on every Dia launch (`Updates.m:413-417`) |
| Launch Services | `lsregister -u` on the pristine and staged copies, `lsregister -f` on the installed app (`LaunchServices.m:17-25`) |
| TCC responsibility | Private call `responsibility_spawnattrs_setdisclaim` when launching the pristine Dia for the password relays (`Disclaim.m:4,25`) |
| Network-fetched installers | `curl https://sh.rustup.rs -sSf \| sh -s -- -y --profile minimal`, after a y/N prompt, to get Rust for the CLI (`install.sh:116,125,134`) |
| Writes outside the home folder | `/Applications/Dia.app` (replaced), `/Applications/.DiaTweaks/` (1Password tweak), `/opt/homebrew/bin` or `/usr/local/bin` symlink |

---

## 6. Test strategy for the pipeline

**Facts.** Three layers, all of which run without Dia and without the network. CI runs them on every pull request and push to main (`.github/workflows/build.yml`: `make`, `make check`, `cargo test`).

**a. `tests/diapatch.m` (873 lines), built with AddressSanitizer and UBSan as `build/diapatch-tests`** (`Makefile:303-306`). It includes `main.m` directly and calls its internal functions inside a temporary `DIAPATCH_HOME`. Covered (`tests/diapatch.m:57-836`):

- Mach-O patching: inject, idempotence, temp-file cleanup; rejection of truncated segments, unaligned commands, non-zero padding, fat binaries and symlinks.
- Atomic placement and bundle moves, including replacing symlinks; resuming a half-applied tweak install.
- `curl` argument construction: HTTPS-only, with `file://` only in test mode.
- Feed and release caches; version comparison.
- Scraping of the release assets page, including rejection of missing or short digests, `file://` links outside test mode, and path-traversal tags.
- Uninstall keeping state when the pristine copy is missing; purge keeping local tweaks.
- Launch Services registration after a swap; hiding copies from Spotlight.
- Remembering only genuinely unpatchable builds; cancelled-quit detection; root guard; log cap; login-keychain lookup; half-staged apply; move-failure diagnosis; signal shield; quarantine stripping and Bin recovery.

**b. `tests/tweaks-update` (shell, 234 lines)** drives the real `diapatch` binary against `file://` fixtures: which builds are offered a release; that a download with the wrong build number or wrong bundle id is remembered as unpatchable while a corrupt zip is not; malformed JSON and non-UTF-8 responses; that `apply --tweaks` signs the three binaries; and, using a small program that puts itself into a quarantine context the way Dia does, that files written and signed in that context end up unquarantined (`tests/tweaks-update:136-234`).

**c. Rust tests.** Unit tests inside the modules (restore marker stashing, doctor leftovers and lock, lock waiting, update outcomes) and integration tests in `cli/tests/`. `cli/tests/install.rs` runs `install.sh` against stand-ins: flags, root refusal, macOS version, missing Command Line Tools, ownership message, missing Dia, non-arm64 Dia, a source install dropping an earlier staged release, Ctrl-C during the build. `cli/tests/commands.rs` covers doctor, status, restore, update interruption and lock cancellation.

**Other relevant tests:** `tests/safe-mode.m`, `tests/pause.m`, `tests/updates-runtime.m` (runtime side of safe mode, pause, update scheduling), `tests/app-icon-signing.m`, `tests/diapatch-passkeys.m`, `tests/passkeys-origin.m`, `tests/native-messaging.m`.

**`test.sh` / `make test` is not a pipeline test.** It kills the running Dia, copies the freshly built dylib into the support folder, relaunches the already-patched Dia with `DIAPATCH_TEST` set, and reads back a JSON report of every tweak's self-check (`test.sh:15-46`).

**Gaps (inference from what is absent):**

- No test signs with a real keychain identity; tests use ad hoc (`DIAPATCH_IDENTITY="-"`).
- `verifyOfficial` is only exercised on its failure paths; no test proves a genuinely signed Dia passes or that a tampered one fails `codesign`/`spctl`.
- No end-to-end test of patch → launch → restore on a real Dia bundle.
- No test that a swapped or tampered pristine copy, staged bundle or dylib is detected, because the design does not detect it.

---

# Security critique

Threat models used: **(L)** another process already running as the same user, for example a malicious npm package or a compromised app; **(N)** a network attacker; **(S)** the supply chain, meaning the DiaTweaks GitHub repo or its maintainer account.

For scale: against the official Dia, an (L) attacker cannot silently read the "Dia Safe Storage" key, cannot load code into the browser process, and cannot borrow its camera, microphone or screen permissions, because of hardened runtime, library validation and a keychain access list bound to The Browser Company's signature. Each of items 1 to 3 removes that barrier independently.

## Ranked weaknesses

### 1. The signing key can be used by any process, for 20 years, and survives uninstall

- **What:** `security import … -T /usr/bin/codesign` with no partition restriction, key extractable, certificate valid 7300 days (`main.m:434,438`). Restore leaves it in place (`README.md:120`).
- **Attack (L):** sign any binary with identifier `company.thebrowser.dia` using this identity. It then satisfies the same designated requirement as the patched Dia. **Inference:** the keychain will hand it "Dia Safe Storage" without a prompt, since the user already clicked Always Allow for that requirement, which decrypts saved passwords and cookies; and TCC will treat it as Dia for camera, microphone, location and screen recording. This keeps working after `diatweaks restore` if the user later re-patches, and the stale Always Allow entry remains either way.
- **Also:** the private key briefly sits unencrypted in `$TMPDIR` and is removed without overwriting; the PKCS#12 password is a constant.
- **Stricter design:** do not keep a reusable key that unattended processes can use. Options, most to least strict:
  - Sign ad hoc. The requirement is then the exact code hash, which nobody else can reproduce. Cost: one keychain prompt and TCC re-grant per Dia update.
  - Keep a key, but in a dedicated keychain that is locked except during patching, with a password the user types, or with an access list that prompts on every use (no `-T codesign`), non-extractable.
  - Use the owner's own Apple Developer ID, which also makes hardened runtime with library validation possible.
  - In all cases: generate the key without touching disk, give the certificate a short life, and delete the identity and the keychain access entry on restore.

### 2. The add-on is loaded from a user-writable path and nothing checks it

- **What:** the patched Dia loads `~/Library/Application Support/DiaPatches/DiaPatches.dylib` by absolute path; file and folder are ordinary user-owned (section 1). No hash or signature check at load. `safe-mode.plist`, `paused`, `patches.json` and `local/` sit in the same folder; a prebuilt `.dylib` dropped into `local/` is loaded as a tweak (`README.md:80`).
- **Attack (L):** overwrite the dylib, or drop a file into `local/`, and get code running inside the browser's main process on next launch, with every cookie, password and page. Persistent and silent. Writing `paused` or a `safe-mode.plist` silently disables tweaks and automatic update checks.
- **Stricter design:** put the add-on where an unprivileged process cannot write: inside the app bundle (protected by App Management on recent macOS) or in a root-owned location set up once with an admin prompt. Pin the add-on's code hash at patch time and refuse to load on mismatch, for example by having the injected load point at a tiny fixed loader whose only job is to verify and then load. No "drop a dylib in a folder" feature.

### 3. Hardened runtime is removed from the browser's main process

- **What:** re-signed without `--options runtime` (`main.m:472,477`).
- **Attack (L):** `DYLD_INSERT_LIBRARIES=evil.dylib /Applications/Dia.app/Contents/MacOS/Dia` injects code with no file changes at all. **Inference:** debugger attachment and task-port access also become easier. Because of this, fixing item 2 alone would not help.
- **Stricter design:** re-sign with `--options runtime` and add only `com.apple.security.cs.disable-library-validation`, so the one extra dylib can load but DYLD environment variables stay blocked. Needs testing on Dia 1.63; see 2.3. Keep every other protection the original had.

### 4. DiaTweaks' own updates are auto-installed code with a single point of trust

- **What:** by default, release installs download and install new DiaTweaks builds on quit (`Updates.m:51-54`). The only check is a SHA-256 scraped from the same GitHub page that serves the zip (`main.m:753-799,954`). No signature, no pinned key, no provenance. The project documents replacing the zip under an existing tag and keeping immutable releases off (`CONTRIBUTING.md:59`, `release.yml:33`). Any differing digest counts as an update, so there is no rollback protection (`main.m:892-903`). The new `diapatch` is executed immediately after install (`main.m:999-1005`).
- **Attack (S):** whoever controls the repo, a maintainer token or the release workflow can ship arbitrary code that runs inside every auto-updating user's browser within a day, signed locally so it looks native. **(N)** is limited to HTTPS-level attackers, but a TLS-inspecting proxy with a trusted root would be enough, since digest and payload share the channel.
- **Related, in-process:** the optional-tweaks catalog pulls source from the `main` branch of the repo over HTTPS and compiles and loads it (`src/dylib/Local/Catalog.m:5`, `Local.m:261,328`); `diatweaks local add <GitHub URL>` downloads and builds arbitrary pull-request patches (`cli/src/local.rs:146-201`). Other agent's scope, noted because it is network-fetched code.
- **Stricter design:** no automatic install of our own code by default. Releases signed with an offline key whose public half is compiled into the tool, verified before anything is unpacked; monotonic version check; immutable release assets; ideally reproducible builds. Simplest strict option: updates only by rebuilding from a reviewed, pinned commit.

### 5. Browser security updates can stall, and failure leaves the user on the old, exposed version

- **What:** Sparkle is off. Checks happen only at Dia launch and when Settings is opened (`Updates.m:185-199,425-437`); installation needs a quit. Automatic checks stop while paused or in safe mode (`Updates.m:186`). A Dia build that cannot be patched is skipped indefinitely and the old one keeps running (`main.m:1141-1152`). There is no background agent.
- **Risk:** a Chromium-based browser that falls weeks behind is exposed to known, exploited bugs. The cases where DiaTweaks stops updating (crash loop after a Dia update, unpatchable build) are exactly the cases that follow a new Dia release.
- **Stricter design:** security first when patching fails. If a new Dia cannot be patched within a short window, install the official build unpatched (or restore and re-enable Sparkle) and tell the user, rather than staying old. Check on a timer while Dia runs, not only at launch. Never let paused or safe mode suppress Dia update checks. Show the age of a pending update.

### 6. The pristine copy and the staged build are trusted but sit in user-writable folders, unverified at use

- **What:** the official Dia is verified once, when downloaded or adopted. After that `pristine/Dia.app` is the source for every re-patch (`main.m:1125`), for restore (`main.m:1246-1249`) and for the password relays, with no re-verification. The staged patched Dia waits in `staged/` until quit and is not re-checked at apply (`main.m:1072-1080`). Verification and build of a download run on a folder under `~/Library/Caches`, with a gap between `verifyOfficial` and `build` (`main.m:1173-1177`).
- **Attack (L):** alter resources or nested code in the pristine or staged copy; the next build signs the result with the local identity, or restore installs it as "the official Dia". **Inference:** changes to nested Mach-O code would break those files' own signatures and be killed at load, but resource and Info.plist changes in the outer bundle get re-sealed by the re-sign.
- **Stricter design:** re-verify the pristine copy's signature (`codesign --verify --deep --strict` with a full Developer ID requirement) immediately before every patch and every restore; verify the staged build's recorded code hash at apply; keep these copies root-owned or keep only the original signed archive plus its hash; do the verify-then-patch work in a private `0700` folder.

### 7. The Dia download check skips Sparkle's own signature and uses a loose requirement

- **What:** `sparkle:edSignature` and the enclosure length are ignored; trust rests on `codesign` with `anchor apple generic` + team OU, and `spctl` (`main.m:268-278`). The feed URL can come from a user-writable preference (`main.m:627-630`).
- **Attack:** low. A forged app would still need The Browser Company's certificate. An (L) attacker can point the feed at a stale copy to hold Dia back, which only matters because of item 5.
- **Stricter design:** additionally verify the EdDSA signature against `SUPublicEDKey` from the verified pristine app; use the full Developer ID requirement (Apple's Developer ID intermediate and leaf markers); validate the notarization ticket explicitly; fix the feed host to `releases.diabrowser.com`.

### 8. Entitlements and credentials: lost protections replaced by a confused-deputy relay

- **What:** passkeys, Apple Passwords and 1Password refuse the patched Dia by design. The workaround runs the genuine Dia as a go-between so those tools believe they are talking to a trusted browser (section 2.4), while the browser actually driving them is the injectable one from items 2 and 3. The passkey host copies Dia's account store to a second profile and sets `webauthn.allow_with_broken_certs` there (`Passkeys.m:149-162,199-201`).
- **Attack (L):** the passkey host does not check who started it. `Passkeys.m` has no parent or code-hash check, unlike the password host (`PasswordsHost.m:92`), and `main.m:1409-1411` routes any `chrome-extension://…` argument that is not a password origin straight to it. A local process can therefore ask for a passkey operation for an origin of its choosing, shown to the user as a genuine Dia window with a Touch ID prompt. **Inference:** the system still requires the user's Touch ID, so this is a prompt-spoofing risk, not a silent bypass.
- **Stricter design:** do not relay. Document that passkeys and these password managers need the official Dia, and make switching back and forth easy. If a relay is ever built, authenticate both ends by code hash and bind the origin to what the real page requested.

### 9. Quarantine is stripped broadly and repeatedly

- **What:** every install, apply and repair removes `com.apple.quarantine` from the entire support folder and patched app (`main.m:926-935`); the dylib does it at each launch for four files (`Updates.m:413-417`).
- **Attack (L/N):** anything that lands in the support folder, including `local/`, loses Gatekeeper's first-run check. Mostly redundant given item 2, but it removes a safety net.
- **Stricter design:** strip quarantine only from specific files whose hash was just verified, never from a tree.

### 10. First install trusts an unpinned branch and a piped installer

- **What:** the README one-liner clones `main` at depth 1 and runs `install.sh` (`README.md:38-46`); `install.sh` may run `curl https://sh.rustup.rs | sh` (`install.sh:116`).
- **Attack (S):** whatever is on `main` at that moment is built and injected into the browser; no tag, signature or hash.
- **Stricter design:** install from a signed tag or a pinned commit hash; no piped installers; no toolchain installation as a side effect.

### 11. Smaller points

- **Environment overrides in production binaries.** `DIAPATCH_HOME` switches on `file://` fetching and redirects everything; the dylib honours `DIAPATCH_MANIFEST`, `DIAPATCH_TEST`, `DIAPATCH_CATALOG_URL`, `DIAPATCH_FORCE_INIT` (`main.m:179,1402-1404`, `src/dylib/DiaPatches.m:11-35`). An attacker who controls the environment already runs code, so this is hygiene: compile test hooks out of release builds.
- **Hidden extra browser copies.** `/Applications/.DiaTweaks/Dia.app` and `pristine/Dia.app` are full, launchable, never-updated-in-place browsers; the first is world-readable under `/Applications`.
- **Private API.** `responsibility_spawnattrs_setdisclaim` hides which app is responsible for a launch from TCC.
- **Log as lock.** `diapatch.log` doubles as the lock file and is user-writable; any process can hold the lock and block updates indefinitely.
- **Icon tweak makes a bundle resource a symlink to a user-writable file** outside the bundle (`AppIcon.m:142,156-161`), the same pattern as item 2 for a non-code resource.
- **AppleScript quit** depends on Automation consent and can be answered by any app claiming that bundle id. **Unconfirmed.**

## What they do well, and we should match

**Safety of the patch itself**

- Never needs or accepts root; everything is per-user; clear refusal and exact fix when run with `sudo` (`install.sh:31-33,55-63`).
- The Mach-O edit is careful: full bounds checking, refuses anything unusual, idempotent, writes to a copy and renames (`main.m:317-395`). Using a weak load means a missing add-on cannot stop Dia from launching.
- Does not re-sign nested helpers, so their sandbox and hardened runtime stay as shipped (inference, section 2.2).
- Minimal entitlements; removes the provisioning profile rather than trying to fake it.
- Does not change certificate trust settings or ask for an admin password.

**Verification of the official app**

- Checks bundle id, a Team-ID-bound signature requirement with `--deep --strict`, Gatekeeper assessment, and that the build number matches what the feed promised, all before patching (`main.m:268-278,1173`).
- Only moves forward in build number (`main.m:1158`).
- `curl` restricted to HTTPS for the request and all redirects (`main.m:179-180`).
- Distinguishes "this download can never work" from "try again later" and remembers only the former, keyed to the tool's own hash so a fixed tool retries (`main.m:1137-1152`).

**Robustness**

- Build in a staging folder, mark complete with an inode-based marker, swap atomically with `RENAME_SWAP`, block signals during the swap (`main.m:202-247,492-500`).
- `clonefile` makes copies of a 700 MB app nearly free.
- Single-run locking; resumable multi-file install; rename-then-delete; leftovers cleaned by later runs and by `doctor`.
- Refuses to act while Dia runs, and detects a cancelled quit.
- Keeps an untouched copy so restore works offline and instantly.
- Launch Services and Spotlight hygiene so the extra copies do not appear as apps or default-browser candidates (`main.m:504-524`, `LaunchServices.m`).
- Resets the Screen Recording grant only when the signature really changed.

**Fail-safes**

- Crash-loop detection that confirms a real crash report exists, escalates gently (user tweaks, then all tweaks, then everything), and is tied to the add-on's build id (`SafeMode.m`).
- Pause that keeps settings; a doctor command that names the fix for each problem.
- Source builds are never silently replaced by downloaded binaries.

**Engineering practice**

- Every external path is overridable for hermetic tests; the pipeline tests run with sanitizers, with no network and no Dia, in CI.
- The password relay authenticates its peer by audit token and code hash rather than by pid or path (`PasswordsLaunch.m:209-214`, `PasswordsIdentity.m`).
- The README states the security trade-offs plainly (`README.md:109-122`). We should be at least as candid.

## Open questions for our design phase

1. Does Dia 1.63 launch and work when re-signed with `--options runtime` plus only `disable-library-validation`? This decides whether items 2 and 3 can both be closed.
2. With an ad hoc signature, how many prompts does a Dia update really cost (keychain, screen recording, camera, microphone)? This decides whether item 1 can be closed without a stored key.
3. Does App Management protection on the target macOS actually stop an unprivileged process from modifying a bundle in `/Applications` that our tool created? This decides whether in-bundle placement is enough or a root-owned location is needed.
4. Does a nested helper keep working when only the outer bundle is re-signed (confirm the inference in 2.2 on a real patched bundle)?
5. What does Dia keep in the `…browser.auth` keychain group, and does losing it affect sign-in or sync?
