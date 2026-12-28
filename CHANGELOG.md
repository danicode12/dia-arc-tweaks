# Changelog

What changed, newest first. Measurements behind each change are in `docs/ARC-LIST.md`; reviews are in `research/`.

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
