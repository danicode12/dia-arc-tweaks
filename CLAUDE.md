# Instructions for an AI agent working in this repository

This repository patches the Dia browser on a Mac so it looks and behaves like Arc. If the person you are working for asks you to "set up Dia", "install the tweaks" or similar, follow "Set it up" below from top to bottom. If they ask you to change the tweaks themselves, read "Changing the code" at the end.

`AGENTS.md` points here. `README.md` is the same information written for a person.

## Rules

- **Get a clear yes before the install step.** Patching replaces `/Applications/Dia.app` and has costs the person must hear first (step 2). Do not run `bin/arclook apply` until they agree.
- **Never quit Dia for them without asking.** They may have work open in it.
- **Use only `bin/arclook` to change Dia.** Do not edit, re-sign or copy `/Applications/Dia.app` by hand, and do not run anything with `sudo`.
- **Do not hide the patch.** Dia shows a "Dia has been modified" notice and reports the modification to its maker. Leave both alone. Do not bypass Dia's sign-in or change what Dia sends.
- **Do not touch the person's Dia data** (`~/Library/Application Support/Dia`). Nothing in the setup needs it.
- **If a step fails, stop and report the exact output.** Do not improvise around a failed check; every check in `bin/arclook` is there on purpose (`docs/DESIGN.md` says why).

## Set it up

### 1. Check the Mac

Run these and stop if any fails:

```sh
uname -m                                   # must print arm64 (Apple Silicon)
sw_vers -productVersion                    # must be 14 or later
xcode-select -p                            # must print a path; if not: xcode-select --install, then wait for it to finish
ls -d /Applications/Dia.app                # Dia must be installed, from diabrowser.com
plutil -extract CFBundleShortVersionString raw /Applications/Dia.app/Contents/Info.plist
```

The tweaks were built and tested on Dia 1.63.0. A newer Dia is fine to try: each tweak checks that the part of Dia it changes is still there and switches itself off if it is not. Tell the person which Dia version they have and that some tweaks may not load on it.

The person should have opened Dia at least once and be signed in to it.

### 2. Tell the person what they give up, and ask

Say this in your own words, then ask whether to go ahead:

- Passkeys kept in iCloud Keychain or Touch ID stop working inside Dia; sites offer a phone or security key instead.
- A password manager's desktop unlock may stop working (1Password checks the browser's signature). The extension still works.
- macOS asks for the Mac login password for "Dia Safe Storage" after every install, and may ask again for camera, microphone and screen-recording permission.
- Dia shows a "Dia has been modified" notice and tells its maker it was modified.
- When Dia updates itself the tweaks are gone until the install is run again.
- This is unofficial, unsupported by The Browser Company, and may be against their terms.
- It can be undone at any time: `bin/arclook restore` puts the genuine Dia back exactly as it was. Their passwords, tabs, history and account are stored outside the app and are not changed either way.

### 3. Install

Ask the person to quit Dia (⌘Q), or ask whether you may quit it. Then, from the repository folder:

```sh
bin/arclook status        # expect "State: genuine (not patched)" on a first install
bin/arclook apply         # builds the patched Dia, tests it, installs it, keeps the genuine one
bin/arclook on all        # tweaks are off until switched on
bin/arclook status        # expect: State patched, Seal intact yes, Hardened yes, Load pinning yes, Saved genuine … verified
bin/arclook list          # every tweak should say "on"
```

Read the last line of each command's output; `apply` says "Installed." when it worked. Do not pipe `apply` into `head`, `tail` or `grep`.

Optional, before `apply`: `tests/run.sh` runs 60 checks on copies of Dia (never the real one). It takes about five minutes and needs about 2 GB free; delete the `build/` folder afterwards.

### 4. First launch: tell the person what to expect

Ask them to open Dia. They will see:

1. A macOS prompt for "Dia Safe Storage": enter the Mac login password and choose **Always Allow**. This lets Dia read their saved passwords and stay signed in.
2. Possibly a prompt allowing Terminal (or the app you run in) to modify apps: allow it.
3. Dia's "Dia has been modified" notice: tick "Don't show this again".

Then ask them to check the window. It should show: the page address in a rounded box at the top of the sidebar, Back/Forward/Reload at the top right of the sidebar, an archive button and a "+" at the bottom of the sidebar, and a centred command bar on ⌘T.

### 5. Finishing touches (Dia's own settings, for the person to do)

- **Arc's colour wash:** Settings → Profiles → their profile → Theme Color. Pick a colour, click it again, turn the knob up to the ★.
- **Pinned tabs above a divider:** right-click a tab, hold Option, choose "Pin as Tab".
- **Folders:** right-click a tab, choose "New Group with Tab".

### 6. Tell them how to live with it

- After Dia updates itself: quit Dia, `bin/arclook apply`. Switches are remembered.
- To get newer tweaks: `git pull`, quit Dia, `bin/arclook apply`.
- One tweak off or on: `bin/arclook off <name>` / `on <name>`, then reopen Dia. Names are in `bin/arclook list`.
- To go back to the genuine Dia: quit Dia, `bin/arclook restore`. Add `--purge` to also remove arclook's own folder and settings.

## If something goes wrong

| What happened | Do this |
|---|---|
| `apply` stops with an error | Report the message. Common causes: Dia is still running; developer tools missing; Dia is not the genuine signed app (download it again from diabrowser.com) |
| Dia will not open | `bin/arclook restore` |
| Dia opens but looks unchanged | `bin/arclook status`. If Dia updated itself, run `apply` again. If it says safe mode (Dia failed to stay open twice), run `bin/arclook resume` |
| Some tweaks are missing after a Dia update | Expected on a Dia version the tweak does not recognise. Say which, and leave them off |
| The person is signed out of Dia after the first launch | Sign in again. If saved passwords are missing, they chose "Deny" on the "Dia Safe Storage" prompt: quit Dia, reopen, and allow it |

## Where things are kept on the Mac

- `/Applications/Dia.app`: the patched Dia.
- `~/Library/Application Support/ArcLook`: the saved genuine Dia (about 1.5 GB; needed for `restore`, do not delete) and small state files.
- `~/Library/Preferences/dev.arclook.plist`: which tweaks are on.

Nothing else is installed, nothing runs in the background, and nothing is downloaded.

## Changing the code

Read `docs/PRINCIPLES.md` (the safety rules every tweak follows) and `docs/DESIGN.md` first. Develop only on the isolated copy that `scripts/dev.sh` makes under `build/dev`; never test on `/Applications/Dia.app`. `docs/PLAN.md` lists the development commands, `docs/ARC-LIST.md` the Arc measurements and what is still different. `tests/run.sh` must pass before a commit; one commit per tweak or concern; add a line to `CHANGELOG.md`.
