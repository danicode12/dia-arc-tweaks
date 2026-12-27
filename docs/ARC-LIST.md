# The Arc list

What we want back from Arc, in priority order. The test for every item: put Arc and tweaked Dia side by side, and it should be hard to tell them apart.

Status values: `wanted` → `researched` → `written` (code exists, passes the self-test, not yet seen working in a live window) → `checked` (seen working in the dev copy) → `shipped`.

`checked` here means: seen working in the isolated dev copy of Dia 1.63.0, driven by test clicks and key presses and compared by screenshot. Nothing is `shipped` until it has run in an everyday Dia.

| # | Item | Status | Tweak | Notes |
|---|---|---|---|---|
| 1 | URL at the top of the sidebar, no toolbar above the page | **checked** | `sidebarAddress` | Box under the window buttons, 36 high, radius 10. The toolbar is slid above the visible card, not removed, and comes back from the box's right-click menu. Stays visible in windows without a sidebar (horizontal tabs). Back, Forward and Reload buttons are not drawn; they are in the right-click menu and on their usual shortcuts |
| 2 | ⌘T opens a floating command bar over the page | **checked** | `newTabCommandBar`, `commandBarCenter`, `plainCommandBar` | Bar is centred, 765 wide, empty after ⌘T; a typed address or a picked suggestion opens in a new tab; Escape creates nothing. A chat question typed there is handled by Dia as usual |
| 3 | Double-click empty sidebar space opens the command bar | **checked** | `newTabCommandBar` (new-tab bar) or `sidebarDoubleClick` (current-tab bar) | |
| 4 | Arc's sidebar look | no tweak needed yet | | Measured in the live window, Dia 1.63.0 is already close: tab rows 38 high at 41 pitch with radius 10 (Arc 36, 41, 10); favourites tiles 41 high with a 6 gap (Arc 46.5, 8.5); 13 pt text (Arc about 14). Changing these means writing into Swift objects' internals, which the rules forbid |
| 5 | Page as a rounded card inset in the window | **checked** | `pageCard` | 10 pt margin top, right and bottom; radius 6 |
| 6 | Little Arc | not started | | Dia has no equivalent. Needs a helper that catches links from other apps; a project of its own |
| 7 | No AI clutter | **partly checked** | `sidebarAddress`, `plainCommandBar` | The toolbar's Chat, Personalization, Skills and Autopilot buttons go away with the toolbar; the command bar loses its AI row. Still there: Dia's New Tab page (chat, note, schedule, autopilot tiles) when a tab is opened some other way, and the Chat menu items |

## Not checked yet

- Incognito windows, pinned tabs and folders, dragging a window between screens. (Light and dark appearance, full screen, a second window, split view, auto-hidden sidebar and horizontal tabs were checked.)
- Sites that show an info bar or a permission prompt while the toolbar is tucked away (the prompt hangs from the toolbar; use Show Toolbar if one seems missing).
- Extensions' toolbar buttons and the downloads button live in the toolbar: Show Toolbar brings them back.
- Dragging or resizing the command bar by hand.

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
