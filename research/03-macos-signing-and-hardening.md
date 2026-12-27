# Dia add-on: macOS signing & hardening research

Research for a personal, open-source tool that loads a cosmetic dylib into Dia (a closed-source, notarized, Developer ID app) for two Apple Silicon users on macOS 15 and 26. Goal: meaningfully stricter and safer than the DiaTweaks approach.

- **Date:** 2026-12-27
- **Test machine:** macOS 26.6.2 (build 25G83), Apple Silicon, SIP enabled. All local tests below were run on this machine against throwaway toy binaries in a scratch dir; nothing in `/Applications/Dia.app` was modified.
- **Confidence tags:** **[Confirmed-local]** = I reproduced it here; **[Primary]** = Apple/vendor primary doc; **[Secondary]** = reputable third party; **[Inferred]** = reasoned from the above. "Pre-26" flags sources older than macOS 26.

## 0. What Dia actually is (local inspection, read-only)

From `codesign -dvvv`, `codesign -d --entitlements -`, `plutil`, `spctl`, `xcrun stapler`, `security cms -D` on the installed app. **[Confirmed-local]**

- Identifier `company.thebrowser.dia`, **TeamIdentifier `S6N382Y83G`**, `Authority=Developer ID Application: The Browser Company of New York Inc. (S6N382Y83G)`, hardened runtime on (`flags=0x10000(runtime)`), Runtime Version 26.4.0.
- `spctl --assess -vv` → `accepted / source=Notarized Developer ID`. **But `xcrun stapler validate` → "does not have a ticket stapled"** — Dia relies on *online* notarization checks, not a stapled ticket. This matters for question 5.
- **Designated requirement:** `anchor apple generic and identifier "company.thebrowser.dia" and (certificate leaf[field…6.1.9] exists or certificate 1[field…6.2.6] exists and certificate leaf[field…6.1.13] exists and certificate leaf[subject.OU] = S6N382Y83G)` — the standard Developer ID DR (TN3127).
- **Main-app entitlements:** `application-identifier S6N382Y83G.company.thebrowser.dia`, `aps-environment production`, `associated-domains applinks:share.diabrowser.engineering`, `team-identifier S6N382Y83G`, **`com.apple.developer.web-browser.public-key-credential true`** (passkeys), `device.audio-input`, `device.camera`, `personal-information.location`, **`keychain-access-groups [S6N382Y83G.company.thebrowser.browser.webauthn, …browser.auth]`**.
- Embedded `embedded.provisionprofile`: Developer ID profile ("Dia ID", Team `S6N382Y83G`) granting `keychain-access-groups S6N382Y83G.*`, `associated-domains *`, `authentication-services.autofill-credential-provider`. Expires 2043; `ProvisionsAllDevices`.
- **Helpers (all Team `S6N382Y83G`, inside `ArcCore.framework/.../Helpers/`):** this is a Chromium content-process layout.
  - `Browser Helper (Renderer)` / `(GPU)` / `(Aperitif*)`: `flags=kill,restrict,runtime` (no library-validation), entitlement `com.apple.security.cs.allow-jit`.
  - `Browser Helper` / `(Aperitif)`: `com.apple.security.cs.disable-library-validation` (these host plugins).
  - `Browser Helper (Alerts)` / `(Aperitif Alerts)`: `flags=kill,restrict,library-validation,runtime` (LV *on*).
  - `Contents/Helpers/browser-use-runtime`: `allow-jit`. `DiaDockTilePlugIn.plugin`, Sparkle `Updater.app`, XPC `Downloader.xpc` / `Installer.xpc`: all runtime, same team.
  - `ArcCore.framework` itself: `flags=0x0 (none)` (a dylib; per Chromium's own signing scripts, "options flags are meaningless" on the framework).
- The main binary links `@rpath/Sparkle.framework` (2.11.0) and embeds keychain-group strings incl. `…webauthn`, `…auth`, `…unexportable-keys`, `…secure-payment-confirmation`, plus `kMachPortRendezvousValidatePeerRequirements` / `…EnforcePeerRequirements` (Chromium's peer-signature IPC check) and `Safe Storage`.
- **Updates:** `SUFeedURL = https://releases.diabrowser.com/BoostBrowser-updates.xml`, `SUPublicEDKey = PuVxvsbwitqWEvMPriVhNzmiMiVp2AqD8psqG/qcS98=`, `SUEnableAutomaticChecks/SUAutomaticallyUpdate = true`, 8h interval. Appcast fetched OK; current enclosure `https://releases.diabrowser.com/release/Dia-1.63.0-94068.zip` with a `sparkle:edSignature` and binary-delta enclosures.

### What DiaTweaks actually does (read from its source: `src/diapatch/main.m`, README)
Repo `JaceThings/DiaTweaks`. **[Secondary, source read]**
- Generates a self-signed RSA-2048 code-signing cert "DiaPatches Local Signing" with `openssl req -x509` (CA:FALSE, keyUsage digitalSignature, extendedKeyUsage codeSigning, 7300-day), imports it (p12 pass `diapatch`) into the **login keychain** with `-T /usr/bin/codesign`. Falls back to **ad-hoc (`-s -`)** if it can't.
- Adds an `LC_LOAD_WEAK_DYLIB` load command pointing at `~/Library/Application Support/DiaPatches/…DiaPatches.dylib`, then re-signs `--force --timestamp=none` with a *reduced* entitlements set (`camera`, `audio-input`, `location` only — comment: "Entitlements tied to The Browser Company's profile make AMFI refuse to launch a re-signed Dia"). It signs **without `-o runtime`**, i.e. **hardened runtime OFF**.
- Strips `SUFeedURL`, sets `SUEnableAutomaticChecks/SUAutomaticallyUpdate = NO` (Sparkle disabled).
- `verifyOfficial()` before patching: `codesign --verify --deep --strict -R "=anchor apple generic and certificate leaf[subject.OU] = \"S6N382Y83G\""` then `spctl --assess --type execute`. Its own GitHub-release updates are checked against a `sha256:` digest and re-signed locally.
- Self-stated tradeoffs (README): no hardened runtime; dylib in Application Support that any same-user process can swap; the signing cert stays in the login keychain where any same-user process can sign with it; passkeys/iCloud Keychain break; Safe Storage re-prompts once per update; Screen Recording reset on each identity change.

So DiaTweaks already does the minimum right things (verify vendor signature before patching; separate keychain-less fallback) but leaves three big holes we can close: **hardened runtime off, dylib writable in Application Support, and a reusable signing key in the login keychain.**

---

## 1. Injection options on Apple Silicon for an app we don't own

| Technique | Needs SIP off? | Keeps vendor signature? | Works on hardened Dia? | Notes |
|---|---|---|---|---|
| Add `LC_LOAD_DYLIB`/`LC_LOAD_WEAK_DYLIB` + **re-sign** whole bundle | **No** | **No** (re-sign replaces it) | **Yes** | The DiaTweaks route. Changing the Mach-O invalidates the seal, so a re-sign is mandatory. Our recommended base. |
| `DYLD_INSERT_LIBRARIES` | No | Yes, *if* unchanged — but see → | **No, not usefully** | Hardened runtime ignores `DYLD_*` unless the **target** is signed with `com.apple.security.cs.allow-dyld-environment-variables`; Dia is not. You cannot add that entitlement without re-signing, and once you re-sign you've lost the vendor signature anyway. **[Primary]** Apple: this feature "may still require another entitlement… `disable-library-validation` if an injected library isn't signed with the expected team ID." **[Confirmed-local]** insert works only on a non-hardened or self-signed+DLV binary. |
| Replace / wrap a framework (e.g. shim `ArcCore`) | No | **No** | Yes, but | Still breaks the outer seal → re-sign of the app anyway, plus you must re-sign the framework. No advantage over adding a load command; strictly more fragile. |
| Launcher/wrapper process (launch Dia with env set, or a harness) | No | **Yes** (Dia untouched) | N/A — doesn't inject | Can't inject code into hardened Dia for the `DYLD_` reason above. Only useful for non-code tricks (window management from outside). |
| `task_for_pid` / runtime (Mach) injection | **Effectively yes** | Yes | **No** | Getting another process's task port requires the injector to hold `com.apple.security.cs.debugger` *and* the target to have `get-task-allow` (Dia doesn't), or SIP disabled + root. SIP blocks task ports of platform/hardened code. **[Primary]** (debugger entitlement doc; `taskgated(8)`). Not viable and not "safe." |
| Accessibility-API overlay, **no injection** | No | **Yes** | N/A | A separate signed helper with Accessibility permission can move/recolor/overlay windows from outside. No code ever enters Dia. This is the *only* option that keeps the vendor signature fully intact and the only one that's strictly "read/observe + overlay." Limited: can't change internal view hierarchy, only what AX exposes + overlay windows. |

**Which work without disabling SIP:** re-sign+load-command (yes), AX overlay (yes), wrapper (yes but can't inject). `DYLD_INSERT` and `task_for_pid` do **not** give useful injection without either the right entitlement (impossible without re-signing) or SIP off.

**Which keep the vendor signature intact:** only the ones that don't touch the bundle — AX overlay and an external wrapper. Any approach that loads *our* code into the Dia process requires modifying the Mach-O or entitlements, which invalidates and replaces the Developer ID signature.

**Confirm/refute "there is no way to load third-party code into this app while keeping the vendor signature":**
**Confirmed, for in-process code.** **[Confirmed-local] + [Primary]** Loading our dylib into the Dia process requires either (a) a Mach-O load command (breaks the seal → re-sign) or (b) `DYLD_INSERT_LIBRARIES`, which hardened runtime refuses unless Dia itself carries `allow-dyld-environment-variables` (it doesn't) and, for a foreign-team lib, `disable-library-validation` (it doesn't). Both edits require re-signing, which destroys the vendor signature. The vendor signature can only survive if **no third-party code enters the process** — i.e. the Accessibility-overlay design. There is no supported path to "vendor signature intact *and* our code inside the process."

Sources: [disable-library-validation entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation), [allow-dyld-environment-variables](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.allow-dyld-environment-variables), [Hardened Runtime](https://developer.apple.com/documentation/security/hardened_runtime), [Debugging Tool entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.debugger).

---

## 2. Can we KEEP hardened runtime ON after re-signing, and load our dylib?

**Yes.** `codesign -o runtime` with a non-Apple identity is allowed. Quinn (Apple DTS): *"there's nothing fundamentally wrong with enabling the hardened runtime on ad-hoc signed code."* The constraint is **library validation** (a hardened-runtime sub-feature), which requires every loaded non-platform library to share the main executable's **Team ID**. **[Primary]** ([forums/thread/782645](https://developer.apple.com/forums/thread/782645), Apr–May 2025).

Local test matrix (toy `main` + `libt.dylib`, macOS 26.6.2) **[Confirmed-local]**:

| Case | Load our dylib? | Mechanism |
|---|---|---|
| (a) **ad-hoc app + ad-hoc dylib**, runtime, no entitlement | **REFUSED** — `dyld: … different Team IDs` | ad-hoc = no Team ID → LV allows only platform libs |
| (a) + `disable-library-validation` | **LOADS** | DLV turns off the same-Team-ID rule |
| (b) **same self-signed cert on app+dylib** (no Apple-issued Team ID), runtime, no entitlement | **REFUSED** (same reason) | a self-signed cert carries no Team ID, so LV still sees "no team" (per Quinn's rule) — treat identical to ad-hoc **[Inferred from [Primary] + (a)]** |
| (b) + `disable-library-validation` | **LOADS** | as (a) |
| explicit `-o runtime,library` (force LV on) | **REFUSED** | confirms LV is the gate |

- **(c) free "Apple Development" personal-team cert:** app + dylib both signed with the *same* Apple Development identity → both have a real **Team ID** (your personal 10-char team) → **library validation passes with NO `disable-library-validation`**. This is the cleanest strict option and **does not need a paid account** — Quinn: *"Apple Development signing does not require that you be part of a paid team. It just requires that you have an Apple Account."* It also gives a **stable certificate-based designated requirement** (good for TCC — see §3). **[Primary]** (same thread + TN3127). Not reproduced locally (no account on test machine).
- **(d) paid Developer ID:** same-Team-ID LV passes with no DLV, *and* you can notarize/staple the re-signed copy (Gatekeeper-clean even when quarantined). Still a *different* team from `S6N382Y83G`, so it buys nothing back for keychain groups/passkeys (§3). What the paid account buys: notarization + stapling (removes the one-time Gatekeeper risk and the mysk-style "unknown first launch" edge), and the ability to publish signed updates of our own tool.

**Is `com.apple.security.cs.disable-library-validation` needed?**
- (a) ad-hoc, (b) self-signed-no-team: **yes**, mandatory.
- (c) Apple Development, (d) Developer ID with app+dylib same team: **no** (preferred).

**Narrowest entitlement set that works (recommended = case a/b, strict mode):**
- `com.apple.security.cs.disable-library-validation` (only if not using an Apple-team identity)
- **Re-close the hole with a library load constraint** (see the key finding below) so DLV no longer means "load anything."
- Re-grant only the user-facing entitlements Dia needs and that AMFI will allow without the vendor profile: `device.camera`, `device.audio-input`, `personal-information.location` (this is exactly what DiaTweaks keeps, and matches what AMFI tolerates once the provisioning-profile-backed entitlements are dropped).
- **Do NOT** carry `application-identifier`, `team-identifier`, `keychain-access-groups`, `associated-domains`, `aps-environment`, or `web-browser.public-key-credential` — AMFI refuses to launch a re-signed app that claims profile-backed entitlements it can't prove (confirmed by DiaTweaks' own comment and the passkey breakage).
- **Helpers / JIT:** keep each helper's *own* entitlements. The renderer/GPU/`browser-use-runtime` helpers need `com.apple.security.cs.allow-jit` (Chromium's JS/V8 + Dia's agent runtime). Chromium's own signing scripts set the renderer/GPU helpers to `RESTRICT,KILL,HARDENED_RUNTIME` **without** library validation *because "library validation is incompatible with the JIT entitlement,"* and give the plugin helper `disable-library-validation`. So: **sign each nested item preserving its existing flags/entitlements, inside-out** (frameworks and helpers first, outer app last — Chromium: "to sign an .app bundle that contains nested code, the nested components themselves must be signed"). In practice: dump each helper's current entitlements with `codesign -d --entitlements`, re-sign each with the same entitlements and the same hardened-runtime flags, then the framework, then the app. **[Primary — Chromium `signing/parts.py`]** ([parts.py](https://chromium.googlesource.com/chromium/src/+/main/chrome/installer/mac/signing/parts.py)), [allow-jit](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.allow-jit).

### KEY FINDING — library load constraints make "strict mode" real **[Confirmed-local]**
Normally `disable-library-validation` means the process will load *any* code at the expected path. macOS 14+ added **library load constraints** (`codesign --library-constraint <plist>`), a kernel-enforced allow-list that is independent of LV. I signed the toy app with **ad-hoc + runtime + `disable-library-validation` + a library-constraint** that allows a library only if:
`$or { validation-category = 1 (OS/platform)  OR  team-identifier = S6N382Y83G (vendor)  OR  cdhash = <our dylib's exact cdhash> }`.

Result: the app **loaded our pinned dylib and genuine Dia/vendor frameworks, and REFUSED** (`Library violates process' library load constraint`): (i) a *different* ad-hoc dylib swapped in at the same path, (ii) a byte-tampered dylib, (iii) another team's framework (Electron), and (iv) `DYLD_INSERT_LIBRARIES`. So even with DLV on, the process will only ever load **OS code + the real vendor frameworks + our one exact build**. This is strictly stronger than DiaTweaks (no hardened runtime at all) and nearly as good as same-team signing. Caveat: the constraint pins a cdhash, so rebuilding our dylib means re-signing Dia with the new cdhash (fine — our patcher does that anyway). Sources: [Applying launch & library constraints](https://developer.apple.com/documentation/security/applying-launch-environment-and-library-constraints), [Defining…constraints](https://developer.apple.com/documentation/security/defining-launch-environment-and-library-constraints), `man codesign` (`--library-constraint`, `--enforce-constraint-validity`).

---

## 3. What is lost when the Team ID changes

When we re-sign, the app's team changes from `S6N382Y83G` to ours (ad-hoc/self/Apple-Dev/our-DevID). Consequences:

- **Keychain access groups / "Safe Storage":** Dia's data-protection item ("Dia Safe Storage", groups `S6N382Y83G.*`) has an ACL tied to the app's **designated requirement**. A new team/identity no longer matches, so macOS prompts once ("…wants to use your confidential information") per new identity; Chromium then rewrites the item's ACL to the running process's DR. **[Secondary]** (Chromium `keychain_reauthorize`). With an **ad-hoc** or **throwaway-key** identity the DR changes every build → prompt **every** re-sign; with a **stable cert** (self-signed kept, or Apple Development) the DR is constant → **one** prompt total. This is the single biggest reason to use a stable certificate.
- **Passkeys / WebAuthn platform authenticator / iCloud Keychain:** **Permanently lost, unrecoverable.** `web-browser.public-key-credential` + the `…webauthn` keychain group + `application-identifier` are granted only via Apple's managed-capability review to the Account Holder and are baked into the vendor's provisioning profile. We cannot reproduce them; AMFI refuses a re-signed app that claims them. **[Primary]** ([web-browser.public-key-credential](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential)); Chromium's Touch-ID code additionally checks the `keychain-access-groups` entitlement at runtime and disables the platform authenticator if absent **[Secondary]**. DiaTweaks' only workaround is to briefly launch the *original* Dia behind the Touch-ID prompt. So: sites that require a platform passkey will fall back to "phone/security key." iCloud-Keychain passkeys likewise. (External password-manager passkeys are a separate issue, below.)
- **associated-domains (`applinks:share.diabrowser.engineering`):** lost (needs the profile). Only affects universal-link handling for that domain; cosmetically irrelevant.
- **App Groups:** Dia doesn't use `com.apple.security.application-groups`; nothing lost.
- **Native-messaging hosts that check the caller's signature (1Password, Bitwarden):** 1Password verifies the connecting **browser's code signature** before allowing app integration / Universal Autofill, and *"requires a valid code signature on all apps."* A re-signed Dia with our identity will fail 1Password's "trusted browser" check (the LibreWolf/ad-hoc precedent). The old disable-verification switch was removed. **[Secondary]** (1Password community, 2023–24, pre-26). Bitwarden uses `desktop_proxy` native messaging; macOS behavior is less clearly signature-gated but there are open reports of integration breaking on Chromium derivatives and on macOS 26. **[Secondary]** Expect password-manager desktop integration to need the manager's own fallback (master password), as DiaTweaks documents.
- **TCC (camera, mic, Screen Recording, Accessibility):** keyed to the app's **DR**, not the bundle path. **[Primary — TN3127]**: *"Unsigned code has no DR. Ad hoc signed code… has a DR but it's tied to that specific version."* So **ad-hoc re-signs re-prompt on every rebuild**; a **stable certificate** (self-signed we keep, or Apple Development) keeps a constant DR so permissions survive updates. Screen Recording is the most painful to re-grant; DiaTweaks explicitly resets `ScreenCapture` TCC on identity change. Using a stable cert is what makes "grant once" possible. (Note Apple-Development and Developer-ID DRs are *mutually incompatible*, so switching cert *type* later re-prompts — pick one and keep it.)
- **Gatekeeper / notarization of the re-signed copy:** a locally re-signed app is **not notarized**; `spctl --assess` will report it as rejected/unnotarized. This bites only on a **quarantined first launch**. Because Dia is already installed and user-owned, re-signing in place and clearing any quarantine xattr lets it launch (DiaTweaks relies on exactly this). A **paid Developer ID + notarize + staple** removes even this edge. On macOS 15 Sequoia, non-notarized quarantined apps are blocked on first launch unless the user approves; `spctl --master-disable` + "Anywhere" on macOS 26 Tahoe no longer disables Gatekeeper, it only permits signed-but-unnotarized apps. **[Secondary — eclecticlight, 2024–26]**
- **macOS 15/26 "modified app" nags / App Management:** see §4. In short, **App Management (`kTCCServiceSystemPolicyAppBundles`) governs who may *modify* another app's bundle**, not whether a re-signed app runs. Our own patcher doing the modification will trigger the one-time "wants to manage other apps" approval (WWDC22). There is no separate persistent "this app was modified" nag for a user-owned app once it launches (the mysk research shows macOS does *not* re-validate a user-owned bundle after first launch). **[Primary WWDC22 + Secondary mysk]**

Sources: [TN3127 Designated Requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements), [WWDC22 "What's new in privacy" (Gatekeeper/App Management)](https://developer.apple.com/videos/play/wwdc2022/10096/), [NSUpdateSecurityPolicy](https://developer.apple.com/documentation/bundleresources/information-property-list/nsupdatesecuritypolicy), [mysk: silent executable replacement](https://mysk.blog/2026/07/23/macos-overwrite-app-executables/).

---

## 4. Hardening the add-on at rest, and protecting the signing key

### Where to put the dylib and the patched app
- **Put the dylib *inside* the patched bundle**, covered by the code-signature seal, **not** in `~/Library/Application Support` (DiaTweaks' weak spot — any same-user process can overwrite it). Our load command then points to `@executable_path/../Frameworks/OurTweak.dylib`, the file is sealed, and (crucially) the **library load constraint pins its cdhash** (§2), so a swapped/tampered dylib is refused at load time even by a process running as the user. This is the strongest single improvement over DiaTweaks.
- **Ownership/immutability:** keep the patched copy where only an admin can write. Options: a **root-owned** copy with the add-on `root:wheel 0644`, and/or set the macOS **`schg` (system-immutable) flag** (`chflags schg`), which even root can't clear without booting down from SIP-elevated context — strong but awkward for updates. A pragmatic middle ground: root-owned bundle + sealed dylib + cdhash constraint; the seal+constraint already defeat same-user tampering of *what gets loaded*, which is the actual threat.
- **Where the bundle lives:** `/Applications` (root-creatable) vs `~/Applications`. See App Management below.

### Does "App Management" TCC protection apply?
- **App Management** = TCC service `kTCCServiceSystemPolicyAppBundles`. It blocks a process from **modifying another app's bundle** unless the writer is signed by the **same team** as the target or is listed in the target's **`NSUpdateSecurityPolicy`**; otherwise macOS blocks the write and shows "…wants to manage other apps," steering the user to System Settings. **[Primary — WWDC22 10096, NSUpdateSecurityPolicy doc]**. It protects the *target* app regardless of whether it's notarized/signed (the rule is about the *writer's* relationship to the target).
- It does **not** depend on the target being Apple's; a **self-signed app in `/Applications` or `~/Applications` is still covered** as a modification target — our *patcher* will need the one-time App-Management grant to re-patch after a Dia update. Conversely it does **not** stop the owner's explicitly-approved tool, and research shows real limits: it has a history of bypasses (lapcatsoftware 2023, sandboxed-helper trick, pre-26) and the mysk 2026 finding that a **user-owned** bundle can be archive/re-extracted and its executable swapped for an ad-hoc one **with no prompt and no re-validation on later launches** (Apple closed it as "not a security issue," macOS 26.0–26.5.2 and 27 betas). **[Secondary]** Takeaway: App Management is a speed-bump against *other* software, not a guarantee; our at-rest protection must come from the seal + cdhash library constraint + root ownership, not from App Management.

### Protecting the local signing key — ad-hoc vs ephemeral cert vs kept cert
Three-way tradeoff between **tamper-resistance of the key** and **TCC/keychain re-prompts** (because re-prompts are driven by DR stability, §3):

| Approach | Key risk | DR stable? → TCC/keychain | Verdict |
|---|---|---|---|
| **Ad-hoc (`-s -`)** | No key at all to steal | **No** — new DR each build → re-prompt every update | Safest key, worst UX. |
| **Kept self-signed cert in login keychain** (DiaTweaks) | **Any same-user process can sign with it** → can forge a "valid" patched Dia | **Yes** → grant once | Convenient, but the reusable key is the main residual risk. |
| **Throwaway cert, deleted right after each signing** | Key exists only for seconds, in a **dedicated throwaway keychain**, never the login keychain | **No** — new cert ⇒ new DR each time → re-prompt every update | Best key hygiene; costs re-prompts. |
| **Stable self-signed cert, non-extractable, dedicated keychain** | Key present but `-x` **non-extractable** + a **per-use ACL** (`security … -T /usr/bin/codesign` only, plus a keychain that auto-locks) limits misuse | **Yes** → grant once | **Recommended balance.** |

Recommendations:
- Create the key **non-extractable** (`security … -x`) in a **dedicated, auto-locking keychain** (not login), with the access ACL restricted to `/usr/bin/codesign` only. This stops casual exfiltration and narrows what can sign. `man security` confirms `-x` (non-extractable) and `-T appPath` (restrict which app may use the item).
- If you accept per-update re-prompts, a **throwaway key per signing** (generate → sign → delete keychain) is the most robust against key theft; pair it with a stable **library load constraint** so a forged dylib still can't load.
- Either way, **prefer the free Apple Development identity** if the users will sign in with an Apple ID: it gives a stable DR *and* removes the need for `disable-library-validation`, and the private key is generated/stored by the system.

Sources: `man security` (`-x`, `-T`), `man codesign`, [access control lists](https://developer.apple.com/documentation/security/access-control-lists), DiaTweaks `main.m`.

---

## 5. Updates — keeping Dia patched promptly and safely

The patched copy can't self-update (Sparkle disabled + signature changed). Design an external, verify-then-repatch updater.

**How Sparkle verifies updates (so we mirror its guarantees):** **[Primary — sparkle-project.org]**
- Each appcast enclosure carries a `sparkle:edSignature` (Ed25519/EdDSA). Sparkle verifies it against the app's embedded `SUPublicEDKey`. For Developer-ID apps Sparkle *also* does a (shallow) Apple code-signature check and **"ensures the new version's author matches the old version's."** Delta patches must pass signature validation *before* extraction. Sparkle 2.6.4 fixed a payload-swap bypass; 2.6.4 also runs a Gatekeeper scan on 14.4+. Signed feeds (`SURequireSignedFeed`, Sparkle 2.9+) + `SUVerifyUpdateBeforeExtraction` protect against a compromised update server.

**Dia's values (local):** feed `https://releases.diabrowser.com/BoostBrowser-updates.xml`, `SUPublicEDKey = PuVxvsbwitqWEvMPriVhNzmiMiVp2AqD8psqG/qcS98=`. Appcast confirmed reachable over HTTPS with per-enclosure `edSignature` and deltas.

**Recommended external updater flow (stricter than DiaTweaks):**
1. Fetch the appcast over **HTTPS**, compare `sparkle:version` to the installed build.
2. Download the enclosure zip.
3. **Verify the Sparkle EdDSA signature** of the download against the pinned `SUPublicEDKey` above, using Sparkle's own `sign_update`/verification tooling (don't hand-roll Ed25519). This is the vendor's own integrity guarantee and doesn't depend on Apple.
4. **Verify it's genuinely The Browser Company's build before trusting it:**
   - `codesign --verify --deep --strict -R '=anchor apple generic and identifier "company.thebrowser.dia" and certificate leaf[subject.OU] = S6N382Y83G'` — pin to Team `S6N382Y83G` and the bundle ID (DiaTweaks pins only the OU; adding the identifier is stricter).
   - `spctl --assess --type execute -vv` → expect `source=Notarized Developer ID` (this is the **online notarization check**).
   - **`stapler validate` note:** Dia ships **without a stapled ticket** (confirmed locally), so `stapler validate` will *fail* on the vendor's own download — **do not** use stapler as a gate; rely on `spctl`'s online notarization assessment instead. (Record this clearly; it's a trap.)
5. Only if 3+4 pass: unzip, apply our patch (add load command, re-sign with our stable identity + hardened runtime + library constraint, re-grant minimal entitlements, inside-out), swap into place.
6. Re-prompt behavior: because we reuse a **stable** cert, keychain/TCC don't re-prompt (except Safe Storage possibly once if Chromium rewrites the ACL). 
7. **Cadence:** run the updater on a schedule (launchd/agent) and also on Dia launch, so security fixes land promptly even though auto-update is off — DiaTweaks' known weakness is that it only checks when Dia is opened. A background timer closes that gap.

Sources: [Sparkle docs](https://sparkle-project.org/documentation/), [Sparkle security & reliability](https://sparkle-project.org/documentation/security-and-reliability/).

---

## 6. Recommended "strict mode" architecture

**Design (in one breath):** Re-sign a copy of Dia **with hardened runtime ON**, using a **stable code-signing identity** (preferred: free **Apple Development** personal-team cert → no `disable-library-validation` needed and a stable DR; fallback: a **non-extractable self-signed cert** in a dedicated auto-locking keychain + `disable-library-validation`). Add a single `LC_LOAD_DYLIB` to a dylib that lives **inside the bundle, under the seal**. Lock loading down with a **kernel library load constraint** allowing only *OS code + vendor team `S6N382Y83G` + our dylib's exact cdhash*. Preserve every helper's own entitlements and JIT flags, signing **inside-out**. Keep Sparkle disabled inside the patched copy; update via an **external verify-then-repatch** agent that checks EdDSA + Developer-ID-pinned `codesign` + `spctl` (not stapler) before trusting any new build. Re-grant only `camera`/`mic`/`location`.

### Threat model & how strict mode handles each
- **Same-user malware swapping our dylib or the patched binary:** Defeated at load time — the dylib is sealed and its **cdhash is pinned** by the library constraint; a swapped/tampered dylib is refused by the kernel even running as the user (**[Confirmed-local]**). DiaTweaks' Application-Support dylib has no such protection. Residual: malware could re-sign the *whole* app with our key if it can use it — mitigated by non-extractable key / throwaway key.
- **Network attacker (malicious update):** Defeated by requiring **both** the vendor's EdDSA signature (pinned `SUPublicEDKey`) **and** a Developer-ID-pinned `codesign`/`spctl` check before repatching, all over HTTPS. Equivalent to Sparkle's own guarantees, applied externally.
- **Supply chain of our own repo:** We build the dylib from source locally (first install) and pin its cdhash in the constraint. A tampered release can't load unless its cdhash matches what we signed. Recommend reproducible builds + publishing the dylib's cdhash. (A paid Developer ID would let us notarize our own releases.)
- **A bad tweak crashing the browser:** Keep the dylib minimal/cosmetic, fail-closed (wrap swizzles in `@try`/guards), and keep an untouched pristine copy for instant `restore` (as DiaTweaks does). Hardened runtime + constraints don't prevent logic bugs; isolation does — avoid touching network/security code paths (DiaTweaks' own "Split TLS" note is a cautionary example of a tweak widening the attack surface).

### Residual risks we cannot remove
- Passkeys / WebAuthn platform authenticator / iCloud-Keychain passkeys: **gone** (Apple-granted entitlement, unrecoverable) — accept the phone/security-key fallback, or shell out to pristine Dia for passkey moments.
- Password-manager desktop integration (1Password/Bitwarden) that checks the browser signature: breaks → rely on the manager's own unlock.
- The patched app is **not notarized** (unless paid Developer ID) → one-time Gatekeeper/first-launch handling.
- If we keep a reusable signing key, a sufficiently privileged same-user attacker could sign a forged app; non-extractable/throwaway keys reduce but don't zero this.
- We depend on Apple's online notarization check staying reachable to validate vendor downloads (Dia isn't stapled).

### Strict mode vs DiaTweaks
| Property | DiaTweaks | Strict mode (recommended) |
|---|---|---|
| Hardened runtime on patched app | **Off** | **On** (`-o runtime`) **[Confirmed-local feasible]** |
| Library validation / load control | None (runtime off) | **Library load constraint** pinning OS + vendor team + our cdhash **[Confirmed-local]** |
| Dylib location | `~/Library/Application Support` (user-writable) | **Inside bundle, under the seal**, cdhash-pinned |
| Signing identity | Self-signed cert kept in **login** keychain, ad-hoc fallback | **Apple Development** (no DLV, stable DR) *or* **non-extractable self-signed** in dedicated keychain / throwaway key |
| Signing key reusable by other same-user processes | **Yes** (login keychain) | **No / minimized** (non-extractable, restricted ACL, or ephemeral) |
| Entitlements re-granted | camera/mic/location | same (minimal) + helpers' own JIT flags preserved, inside-out |
| Vendor-download verification before patch | OU pin + spctl | **EdDSA + OU *and* identifier pin + spctl** (stapler explicitly skipped) |
| Update promptness | On Dia launch only | **Background agent + on launch** |
| Passkeys / PW-manager integration | Broken (with original-Dia shim) | Same (unavoidable) |
| Notarized | No | No (unless paid Developer ID) |

**Bottom line:** We can be clearly stricter than DiaTweaks on three axes that matter against same-user malware — hardened runtime stays on, the dylib is sealed and cdhash-pinned via a kernel library constraint, and the signing key is non-reusable — without a paid account. The free Apple Development identity is worth using (stable DR, no DLV). A paid Developer ID only adds notarization/stapling of the patched copy and of our own releases; it does **not** restore passkeys or password-manager trust, because those are bound to the vendor's team and privately-granted entitlements.
