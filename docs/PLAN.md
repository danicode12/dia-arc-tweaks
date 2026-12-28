# Plan

| Phase | What | Status |
|---|---|---|
| 0 | Research: how DiaTweaks works and where it is weak; how strict a patched app can be; what Dia and Arc are made of; Arc's look | **Done.** Five reports in `research/` |
| 1 | Design: threat model, loader, add-on, updates | **Done.** `docs/DESIGN.md` |
| 2 | Loader: `arclook apply`, `restore`, `status`, switches; add-on core with requirement checks, safe mode and self-test; test suite | **Done.** 60 checks pass on Dia 1.63.0; independently reviewed, all findings fixed |
| 3 | First tweak end to end | **Done.** Checked in the signed-in dev copy |
| 4 | The rest of the Arc list | **Mostly done.** Six tweaks checked in the dev copy; see `ARC-LIST.md` for what is left (Little Arc, Dia's New Tab page) and what is not checked yet |
| 5 | First real install on the owner's Dia; answer the open questions in `DESIGN.md` | Waits for the owner (`NEEDS-FROM-OWNER.md`, item 2) |
| 6 | Package for a friend: install instructions, a check against each new Dia version | README is ready; send after phase 5 |

## How tweaks are developed and checked

`scripts/dev.sh build`, then `scripts/dev.sh run all` opens the signed-in dev copy with every tweak on. `scripts/dev.sh cmd "<command>"` drives it without touching the mouse: `dump` (view tree, with each window's id), `snap` (screenshot), `key`, `click` (`click @Preferences x y` for another window), `item <menu title>`, `open <url>`, `methods <class>`, `constraints <class>`, `layers <class>` (layer tree with colours and shadows). Output lands in `build/dev/io/`. `quiet` lets all of these work while the dev copy stays behind other apps, so tests do not take over the screen; `screencapture -x -o -l<window id>` then captures only that window, with web content and shadows. Never capture a screen region: it shows whatever else is on screen.
