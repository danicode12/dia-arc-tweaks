# Changelog

What changed, newest first. Measurements behind each change are in `docs/ARC-LIST.md`; reviews are in `research/`.

## 2026-12-28: close-out

- Installed on the owner's everyday Dia; in daily use.
- `CLAUDE.md` and `AGENTS.md`: setup instructions an AI agent can follow for a new person.
- README status and the owner list brought up to date.

## 2026-12-28: several profiles

- Fixed: with more than one profile, Dia adds its own footer (a dot per profile) to the sidebar. `sidebarAddress` and `sidebarBottomBar` did not know that view and stood down, so the address box lay over the favourites and the bottom bar was missing. Found on the first install on the owner's everyday Dia (three profiles; the dev copy had one).
- `sidebarBottomBar`: with Dia's footer showing, the archive and "+" buttons sit either side of Dia's profile dots and our single dot is not shown.
- Dev inspector: `focus`, `type` and `press` reach dialogs.

## 2026-12-27 (night) — remaining looks, first Arc features

- New `sidebarSections`: an icon beside the first section label, a hairline in place of the label between pinned tabs and today's tabs.
- New `sidebarBottomBar`: History, profile switcher and a New menu along the bottom of the sidebar.
- New `commandBarOpenTabs`: "Switch to Tab" on suggestions that match an open tab; an empty command bar lists open tabs, with arrow keys, Return and click.
- New `sidebarFolders`: Dia's tab groups look like Arc's folders.
- `newTabCommandBar`: on Dia's New Tab page, New Tab focuses that page's bar instead of adding another empty tab.
- `sidebarMetrics`: flat selected tab. `commandBarCenter`: darker, wider shadow.
- `sidebarNavButtons` and the bottom bar's buttons take clicks themselves (a click could land on the icon inside).
- `sidebarSections`: the first label shows the profile's name, as Arc showed the Space's name.
- `bin/arclook`: a lock left by a killed run is taken over (the lock records its owner's process id); output piped into a command that stops reading no longer kills a run half-way.
- Review `research/09-tweak-review-round3.md`: 13 findings, outcomes recorded there. One real bug fixed: the bottom bar's room was lost after the second layout when `sidebarAddress` was off.
- Core: `ALInsetFrameEdges`, a shared hook for an extra list in the command bar.
- Dev tools: context menus, hit-test, accessibility children, pick a view by title.

## 2026-12-27 — measured against Arc, round 2

- `sidebarMetrics`: window buttons and sidebar toggle at Arc's positions, toggle icon a quarter larger, 14 point tab titles starting 3 points further right, "New Tab" for Dia's "New", tab list 2 points lower under the favourites.
- `sidebarNavButtons`: larger, heavier arrows at Arc's distances from the sidebar's edge; a button acts on its own window.
- `sidebarAddress`: address text in Arc's font size and position.
- `plainCommandBar`: input text centred in the input area, icon and text at Arc's positions, rows with Arc's inset, corner radius and 14 point text, a hairline edge, placeholder in medium weight, panel height worked out from the bar's own parts.
- `commandBarCenter`: the visible sheet and its shadow reshaped to corner radius 12.
- Core: `ALMoveFrame`, `ALAdjustFrame`, `ALDiaFrame`.
- Dev tools: layer dump, background ("quiet") testing, window-only captures, clicks in other windows, focus and type commands.
- Fixed: window buttons squashed together in split view (introduced and fixed in this round).
- Review `research/08-tweak-review-round2.md`: 17 findings, outcomes recorded there.
- Colours: no tweak; Dia's own profile theme and intensity knob give Arc's wash (see `docs/ARC-LIST.md`).

## 2026-12-27 — measured against Arc, round 1

- New tweaks `sidebarNavButtons` and `sidebarMetrics`; `plainCommandBar` reshaped to Arc's sizes; `commandBarCenter` centred over the page area; address box at Arc's position.
- `bin/arclook`: fixed "quit Dia first" appearing when Dia was not running; `on all` and `off all`.

## Earlier

- Loader (`bin/arclook apply | restore | status | on | off | pause | resume`), add-on core with requirement checks, crash guard and safe mode, test suite.
- First tweaks: `sidebarAddress`, `commandBarCenter`, `plainCommandBar`, `newTabCommandBar`, `sidebarDoubleClick`, `pageCard`.
- Review `research/07-tweak-review.md`.
