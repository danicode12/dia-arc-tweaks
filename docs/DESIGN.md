# Design

How dia-arc-tweaks patches Dia, and why each step is the way it is. Everything marked **tested** is covered by `tests/run.sh`; everything marked **not yet tested** says why.

## The constraint we cannot remove

Dia is closed source and signed by The Browser Company with Apple's hardened runtime. macOS will not load anyone else's code into it while that signature is intact. So any tweak means re-signing Dia, and a re-signed Dia permanently loses three things that are tied to The Browser Company's identity:

- **Passkeys stored in iCloud Keychain / Touch ID passkeys.** Sites fall back to a phone or security key.
- **Password-manager desktop integration** that checks the browser's signature (1Password does). The extension still works; unlocking from the desktop app may not.
- **Being notarized.** The patched copy is signed on your Mac and nowhere else.

Dia also notices. It shows a "Dia has been modified" notice with a "Don't show this again" box, and reports the modification to The Browser Company. We leave both alone.

## What "strict" means here

| | DiaTweaks (commit d39c8c5) | dia-arc-tweaks |
|---|---|---|
| Hardened runtime on the patched Dia | Off | **On** (tested) |
| Where the add-on lives | A user-writable folder outside the app | **Inside the app bundle, under its seal** (tested) |
| What the patched Dia will load | Anything at that path | **Only macOS, code signed with The Browser Company's Developer ID, and one exact build of our add-on**, enforced by the kernel (tested: swapped, modified and injected libraries are all refused) |
| Signing key | A 20-year self-signed key left in the login keychain, usable by any process | **None. Ad-hoc signature; no key or certificate is ever created** (tested) |
| Add-on updates | Prebuilt downloads, installed on quit by default | **Built from source on your Mac. No downloads, no network code at all** |
| Tweaks from outside | Compiles and loads any file dropped in a folder, at every launch | **Only tweaks in this repository, compiled into the one pinned add-on** |
| Dia's own updater | Switched off; DiaTweaks downloads Dia instead | **Untouched.** Dia updates itself as the vendor intended (not yet tested, see below) |
| Hooks for tweaks that are off | Installed anyway | **Not installed.** With every tweak off the add-on does nothing |
| Check before installing | None | **Trial load of the patched build before it replaces anything** (tested) |
| The saved genuine copy | Trusted | **Re-verified against The Browser Company's signature every time it is used** (tested) |

The price of having no signing key: the patched Dia's identity changes with every build, so macOS asks for the "Dia Safe Storage" keychain password after each `arclook apply`, and camera, microphone and screen-recording permissions may be asked again. We accept that; a reusable key is the single largest weakness in the DiaTweaks design.

## Threats and what stops them

| Threat | What happens |
|---|---|
| Other software running as you swaps or edits the add-on | Refused. The add-on's code hash is pinned in Dia's signature. A different file is not loaded and Dia opens without tweaks; a modified file makes macOS stop Dia at launch. Run `arclook apply` to rebuild. (tested for code and data bytes) |
| Other software injects a library through the environment | Refused by the hardened runtime and the load constraint. (tested) |
| Other software forges "our" Dia to borrow its keychain or camera access | It cannot reproduce the identity: an ad-hoc identity is the exact code hash, and there is no key to sign with. |
| Other software replaces the whole app with its own | Not prevented. This is equally true of the genuine Dia and every other app you own in /Applications. It gains none of Dia's saved permissions. |
| A tampered Dia download or a tampered saved copy | `apply` and `restore` refuse anything that does not verify as The Browser Company's build, including the copy we saved ourselves. (tested) |
| A tweak breaks after a Dia update | Each tweak lists the Dia classes and methods it needs, with their exact signatures. If any is missing or changed, that tweak is not installed. (tested) |
| A tweak crashes Dia at launch | After two launches in a row that do not stay up for 30 seconds, every tweak stays off until `arclook resume`. (tested) |
| A bad change to this repository | The add-on is built from source you can read, the build is reproducible (same sources give the same code hash, tested), and nothing is downloaded. Read the diff before you pull. |

## How a patched Dia is built

`arclook apply` does this, in order:

1. Refuses to run as root, while Dia is open, or while another `arclook` is running (tested with two real runs). The compiler and signer run with a clean environment.
2. Checks what is installed. A genuine Dia is copied to `~/Library/Application Support/ArcLook/pristine.noindex/`. An already-patched Dia is rebuilt from that saved copy. Anything else is refused.
3. Verifies the saved copy: Apple's Developer ID chain, bundle id `company.thebrowser.dia`, team `S6N382Y83G`, seal intact including nested code. The working clone is verified again before it is patched.
4. Clones it (copy-on-write, so it is fast and takes almost no space).
5. Compiles the add-on from `src/addon/core` and `tweaks/` into `Contents/Frameworks/ArcLook.dylib` and signs it ad hoc.
6. Adds one weak load command to `Contents/MacOS/Dia`. "Weak" means Dia still opens if the add-on is refused.
7. Re-signs the outer bundle only: ad hoc, hardened runtime on, four entitlements (camera, microphone, location, and the one that lets a team-less app load a library), and a library load constraint naming the add-on's code hash. Every helper process inside keeps The Browser Company's signature, sandbox and hardened runtime untouched.
8. Checks the result: seal verifies, hardened runtime is on, the constraint is present.
9. Trial: loads the patched build once in a throwaway home folder. The add-on checks every tweak's requirements, writes a report and exits before Dia's `main()` runs. If the add-on did not load, or is not the build just compiled, nothing is installed. (The success path is tested on every apply; the failure path is not covered by an automated test.)
10. Swaps the new bundle over the old one in a single atomic step.

Compared with the genuine app, exactly three things differ: the main executable (one load command), the bundle's signature, and the added add-on file. (tested)

`arclook restore` verifies the saved copy and swaps it back. It only ever replaces a Dia that arclook patched, and only with the same build; anything else is refused (tested). The result is byte-identical to the genuine app (tested). `--purge` also removes arclook's folder and settings.

## The add-on

- Starts before Dia's own code. If nothing is switched on, it returns immediately and writes nothing.
- Tweaks are off by default. Switches live in the `dev.arclook` preferences domain (`arclook on <tweak>`), and take effect the next time Dia opens.
- A tweak is one file in `tweaks/<Name>/`. It declares what it needs from Dia and an install function. It may only change appearance and window behaviour. See `PRINCIPLES.md`.
- The dev inspector (`src/addon/dev`) is compiled only into development builds. A normal build contains none of it (tested).

## Updates

Dia's updater (Sparkle) is left exactly as shipped. When Dia updates itself, the update replaces the patched app with the genuine new version: you get the security fix immediately and the tweaks are gone until you run `arclook apply` again.

**Not yet tested:** whether Sparkle will update an ad-hoc-signed Dia in place. It verifies updates with The Browser Company's own key, which we do not touch, so it should. This can only be observed when a real update arrives. If it does not work, `arclook restore` followed by a normal update and `arclook apply` always will.

## Not yet known

1. **Whether a re-signed Dia stays signed in.** Dia keeps its account session in a protected keychain group that a re-signed copy cannot reach. DiaTweaks users evidently do sign in, so there is a fallback, but we have not seen it. Needs the owner to sign in to the dev copy once.
2. **How many permission prompts an apply costs** in daily use (keychain, camera, microphone, screen recording).
3. **Whether macOS asks for "App Management" permission** when `arclook` replaces `/Applications/Dia.app`. Expected: one prompt for the terminal app, once.
4. **Sparkle on a patched Dia**, as above.

All four are answered by the first real install, which waits for the owner.

## Review

An independent review of the installer and add-on core is in `research/06-code-review.md`. All ten defects it found are fixed, and the tests now cover each one that can be tested without a real install. Two things it raised are accepted rather than fixed:

- Setting `ARCLOOK_SELFTEST` to a path inside a folder named `trial.*` still makes a patched Dia exit at launch. Only software already running as you can do that, and it gains nothing else.
- Other software running as you can change files in arclook's own folder between its checks and the final swap. That is the same position it is in with any app you own.
