# The Arc list

What we want back from Arc, in priority order. The test for every item: put Arc and tweaked Dia side by side, and it should be hard to tell them apart.

Status values: `wanted` → `researched` → `written` (code exists, passes the self-test, not yet seen working in a live window) → `checked` (seen working in the dev copy) → `shipped`.

Nothing can move past `written` until someone signs in to the dev copy (see `NEEDS-FROM-OWNER.md`, item 3): a fresh Dia shows only a sign-in screen, so there is no sidebar to look at.

| # | Item | Status | Difficulty | Approach |
|---|---|---|---|---|
| 1 | URL at the top of the sidebar, no toolbar above the page | researched | Medium to hard | Add our own address view under the sidebar header; fade Dia's toolbar out without removing it; clicking the address opens the command bar. The long tail is everything the toolbar did (site permissions, extensions, downloads), which needs a "show the toolbar on demand" fallback. The toolbar is never hidden unless the sidebar address view installed successfully |
| 2 | ⌘T opens a floating command bar over the page | researched | Easy to trigger, hard to finish | Dia already has a floating command bar on ⌘L, and its shortcuts can be remapped in Settings with no code. What needs code: centring it like Arc, and making Enter open the result in a new tab instead of the current one |
| 3 | Double-click empty sidebar space opens the command bar | **written** | Easy | `tweaks/SidebarDoubleClick`. Replaces Dia's handler for that gesture (which opens a new tab) with Dia's own "Open Command Bar" action. Falls back to Dia's behaviour if the action is missing |
| 4 | Arc's sidebar look | researched | Medium; pixel-exact is hard | Row height 36, pitch 41, radius 10, 8 pt padding, favourites tiles 46.5 high. Arc's own sidebar colour sets are still inside Dia's asset bundle. Dia's native theme tint covers the colour wash |
| 5 | Page as a rounded card inset in the window | researched | Easy to medium | Dia's page container already has corner-radius fields. Target: 10 pt inset top, right and bottom, radius about 6, soft halo |
| 6 | Little Arc | researched | Hard | Dia has no equivalent; the nearest thing is its popup window class. Probably a later item, possibly a small separate helper app |
| 7 | No AI clutter | researched | Easy | Hide the chat, trial and upgrade buttons; medium if the layout must close the gaps |

## Arc measurements (points)

From public screenshots; full tables, sources and uncertainty in `research/05-arc-visual-reference.md`.

| Element | Value |
|---|---|
| Window corner radius | about 10 |
| Traffic lights | 12 pt, first centre at (20, 23.5) from top-left |
| Page card | inset 10 top, right, bottom; radius about 6; soft halo, no hard border |
| Sidebar inner padding | 8 |
| Sidebar URL element | 36 high, 46.5 below the window top, radius about 10 |
| Favourites tiles | 46.5 high, gap about 8.5, columns stretch to fill |
| Tab rows | 36 high, 41 pitch, radius about 10, 16 pt favicon, about 14 pt text |
| Command bar | 765.5 wide, centred on the window, radius 12, rows 46 high at 50 pitch, fill `#F8F8F8` |
| Split view | 10 pt gap, 2 pt accent outline on the focused pane |
| Default light theme | sidebar `#ECECEC`, URL fill `#DDDDDD`, selected tab about `#FBFBFB` |

Gaps in the reference: no dark-mode screenshot of Arc was found, so dark colours are unknown; Little Arc is covered only by a 2023 image from before its redesign; no hover colour was visible anywhere.
