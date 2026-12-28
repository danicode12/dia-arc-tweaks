# dia-arc-tweaks

Small, strict tweaks that make the Dia browser look and behave like Arc.

Unofficial. Not affiliated with The Browser Company or Atlassian. Apple Silicon, macOS 14 or later, Dia 1.63.0 tested.

**Status: in daily use.** The installer, the safety core and twelve tweaks are installed on the owner's everyday Dia 1.63.0 (since 2026-12-28). Development is paused; `docs/ARC-LIST.md` lists what is still different from Arc.

**Setting it up with an AI agent:** open this folder in Claude Code (or another coding agent) and say "set up Dia". The agent follows `CLAUDE.md`.

## What it does

`arclook apply` makes a patched copy of your Dia that loads one small add-on, and keeps the genuine Dia so you can go back. Tweaks are off until you switch them on.

| Tweak | What it changes |
|---|---|
| `sidebarAddress` | The site's address sits in a rounded box at the top of the sidebar, at Arc's size and position; Dia's toolbar is tucked away so the page fills its card. Click the box for the command bar; right-click it for Back, Forward, Reload, Copy URL and Show Toolbar |
| `sidebarNavButtons` | Back, Forward and Reload at the top right of the sidebar. They replace Dia's profile badge and "Recent tabs" button there |
| `sidebarMetrics` | Arc's sizes and positions in the sidebar: favourite tiles 47 points high with 8 point gaps, tab highlights 35 points high, 14 point tab titles, "New Tab" for Dia's "New", and the window buttons and sidebar toggle where Arc had them |
| `sidebarSections` | Section labels like Arc's: a small icon beside the first label, which shows the profile's name, and a hairline in place of the label between pinned tabs and today's tabs. To pin a tab as a row, right-click it, hold Option and choose "Pin as Tab" (Dia's own feature) |
| `sidebarFolders` | Dia's tab groups look like Arc's folders: a folder icon, the name in bold, no tinted card. To make one, right-click a tab and choose "New Group with Tab" (Dia's own feature) |
| `sidebarBottomBar` | Quiet buttons along the bottom of the sidebar, where Arc had its bar: History on the left and a "+" menu on the right (New Tab, New Window, New Incognito Window, New Profile…). Between them, Dia's own profile dots if you have several profiles, otherwise one dot that opens the profile switcher |
| `commandBarCenter` | The command bar (⌘L) opens centred over the page area, 765 points wide, corner radius 12. `sidebarAddress` only tucks the toolbar away while this is on |
| `plainCommandBar` | The floating command bar is shaped like Arc's: a 63.5 point input area with 18 point text and "Search or Enter URL…", a hairline, 50 point rows with 14 point text, a hairline edge, and no "Add tabs or files", microphone or Go row |
| `commandBarOpenTabs` | "Switch to Tab": a suggestion with the title of an open tab goes to that tab instead of loading the page again, and an empty bar (after ⌘T) lists up to five open tabs. Needs `plainCommandBar` |
| `newTabCommandBar` | New Tab (⌘T, the menu item, the sidebar's New button, a double-click on empty sidebar space) opens the command bar over the page. Your pick opens in a new tab; Escape creates nothing |
| `sidebarDoubleClick` | Double-clicking empty sidebar space opens the command bar for the current tab. Only needed if `newTabCommandBar` is off |
| `pageCard` | Arc's page margins (10 points) and corner radius (6) |

For the full Arc feel, switch them all on: `bin/arclook on all`.

For Arc's colour wash, no tweak is needed: in Dia's Settings → Profiles → your profile → Theme Color, pick a colour, click it again, and turn the knob up to the ★.

The full list of what we want from Arc is in `docs/ARC-LIST.md`.

## Before you install: what you give up

Patching Dia means re-signing it on your Mac. That cannot be undone while the patch is on, and it costs you:

- **Passkeys stored in iCloud Keychain or Touch ID stop working in Dia.** Sites offer a phone or security key instead.
- **Password-manager desktop unlock may stop working** (1Password checks the browser's signature). The extension itself still works.
- **macOS asks for your password for "Dia Safe Storage" after every `arclook apply`**, and may ask again for camera, microphone and screen-recording permission.
- **Dia shows a "Dia has been modified" notice** and tells The Browser Company it has been modified. We do not hide either.
- **When Dia updates itself, the tweaks are gone** until you run `arclook apply` again. You get the security fix first.
- **This is unsupported by The Browser Company** and may be against their terms.

What you keep, compared with other tools of this kind: Dia's hardened runtime stays on; the patched Dia will load only macOS, The Browser Company's code and this one add-on build; no signing key is created; nothing is downloaded. Details and the threat table are in `docs/DESIGN.md`.

`arclook restore` puts the genuine Dia back, byte for byte.

## Install

You need Apple's developer tools: `xcode-select --install`.

```sh
git clone https://github.com/danicode12/dia-arc-tweaks ~/dia-arc-tweaks
cd ~/dia-arc-tweaks
tests/run.sh          # optional, about 5 minutes: 60 checks on copies of Dia, never your real one
# quit Dia, then:
bin/arclook apply
bin/arclook list
bin/arclook on all
```

Open Dia. Changes to switches take effect the next time Dia opens.

## Commands

| Command | Does |
|---|---|
| `bin/arclook apply` | Builds a patched Dia from the genuine one, tests it, installs it. Run again after Dia updates or after you pull new tweaks |
| `bin/arclook restore` | Puts the genuine Dia back. `--purge` also removes arclook's folder and settings |
| `bin/arclook status` | What is installed and whether it checks out |
| `bin/arclook list` | Tweaks and whether each is on |
| `bin/arclook on <tweak>`, `off <tweak>` | Switch tweaks; `all` means every tweak |
| `bin/arclook pause`, `resume` | All tweaks off, keeping your switches; back on, and leave safe mode |

## If something goes wrong

- **Dia will not open:** run `bin/arclook restore`. That always works while the saved genuine copy verifies; if it does not, download Dia again from diabrowser.com.
- **Dia opens but tweaks are gone:** Dia updated itself, or safe mode switched tweaks off after two failed launches. `bin/arclook status` says which. Run `bin/arclook apply` or `bin/arclook resume`.
- **A tweak stopped working after a Dia update:** expected. Each tweak checks that the part of Dia it changes is still there and switches itself off if not.

## Layout

| Folder | What is in it |
|---|---|
| `bin/arclook` | The installer |
| `src/patcher/` | Two small C tools: add the load command, swap bundles atomically |
| `src/addon/core/` | The add-on: tweak switches, requirement checks, safe mode |
| `src/addon/dev/` | Development-only inspector; never in a normal build |
| `tweaks/` | One folder per tweak |
| `tests/` | The test suite |
| `scripts/dev.sh` | Development on an isolated copy of Dia |
| `CLAUDE.md`, `AGENTS.md` | Setup instructions for an AI agent |
| `docs/` | Design, safety rules, the Arc list, the plan |
| `research/` | The research the design is based on |

## Writing a tweak

Read `docs/PRINCIPLES.md` first. Copy `tweaks/SidebarDoubleClick` as a starting point, then:

```sh
scripts/dev.sh build
scripts/dev.sh run yourTweak
scripts/dev.sh cmd dump      # writes the view tree to build/dev/io/tree.txt
scripts/dev.sh stop
```

### How changes are recorded

- One commit per tweak or concern (core, a tweak, dev tools, docs, a review), with the measurement or reason in the message.
- `CHANGELOG.md` says what changed in each round; `docs/ARC-LIST.md` holds the Arc measurements and what is still different; every independent review is kept in `research/` with its outcomes.
- `tests/run.sh` passes before anything is pushed.


The dev copy has its own home folder and never touches your real Dia or its data.

## Licence

MIT; see `LICENSE`. This covers the code in this repository only, not Dia or Arc, which belong to The Browser Company.
