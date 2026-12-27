# The Arc list

What we want back from Arc, in priority order. The test for every item: put Arc and tweaked Dia side by side, and it should be hard to tell them apart.

Status values: `wanted` → `researched` → `written` (code exists, passes the self-test, not yet seen working in a live window) → `checked` (seen working in the dev copy) → `shipped`.

`checked` here means: seen working in the isolated dev copy of Dia 1.63.0, driven by test clicks and key presses and compared by screenshot. Nothing is `shipped` until it has run in an everyday Dia.

| # | Item | Status | Tweak | Notes |
|---|---|---|---|---|
| 1 | URL at the top of the sidebar, no toolbar above the page | **checked** | `sidebarAddress`, `sidebarNavButtons` | Box under the window buttons at Arc's size and position. The toolbar is slid above the visible card, not removed, and comes back from the box's right-click menu. Stays visible in windows without a sidebar (horizontal tabs). Back, Forward and Reload sit at the top right of the sidebar |
| 2 | ⌘T opens a floating command bar over the page | **checked** | `newTabCommandBar`, `commandBarCenter`, `plainCommandBar` | Bar is centred, 765 wide, empty after ⌘T; a typed address or a picked suggestion opens in a new tab; Escape creates nothing. A chat question typed there is handled by Dia as usual |
| 3 | Double-click empty sidebar space opens the command bar | **checked** | `newTabCommandBar` (new-tab bar) or `sidebarDoubleClick` (current-tab bar) | |
| 4 | Arc's sidebar look | **checked** | `sidebarMetrics` | Tile and highlight sizes and side padding now match (table below). Before the tweak: Measured in the live window, Dia 1.63.0 is already close: tab rows 38 high at 41 pitch with radius 10 (Arc 36, 41, 10); favourites tiles 41 high with a 6 gap (Arc 46.5, 8.5); 13 pt text (Arc about 14). Changing these means writing into Swift objects' internals, which the rules forbid |
| 5 | Page as a rounded card inset in the window | **checked** | `pageCard` | 10 pt margin top, right and bottom; radius 6 |
| 6 | Little Arc | not started | | Dia has no equivalent. Needs a helper that catches links from other apps; a project of its own |
| 7 | No AI clutter | **partly checked** | `sidebarAddress`, `plainCommandBar` | The toolbar's Chat, Personalization, Skills and Autopilot buttons go away with the toolbar; the command bar loses its AI row. Still there: Dia's New Tab page (chat, note, schedule, autopilot tiles) when a tab is opened some other way, and the Chat menu items |

## Not checked yet

- Incognito windows, pinned tabs and folders, dragging a window between screens. (Light and dark appearance, full screen, a second window, split view, auto-hidden sidebar and horizontal tabs were checked.)
- Sites that show an info bar or a permission prompt while the toolbar is tucked away (the prompt hangs from the toolbar; use Show Toolbar if one seems missing).
- Extensions' toolbar buttons and the downloads button live in the toolbar: Show Toolbar brings them back.
- Dragging or resizing the command bar by hand.

## Arc against tweaked Dia, measured (points)

Arc from the owner's two screenshots (2026-12-27, true @2x) and `research/05`; ours from the dev copy's view tree with every tweak on.

| Element | Arc | Ours | State |
|---|---|---|---|
| Address box: top edge below window top | 45 | 45 | matched |
| Address box: height, side inset, text inset | 36, 8, 13 | 36, 8, 13 | matched |
| Address box: text | site only, quiet grey | site only, secondary label colour | matched |
| Gap from address box to favourites | 8 | 8 | matched |
| Favourite tile height, gap | 47, 8 | 47, 8 | matched |
| Sidebar side padding | 8 | 8 | matched |
| Tab row pitch, highlight height, radius | 41, 35, 10 | 41, 35, 10 | matched |
| Back, Forward, Reload: spacing, distance of Reload from the sidebar's right edge | 34, 22 | up to 34 (less in a narrow sidebar), 23 | matched in a sidebar 227 or wider |
| Page card margin top, right, bottom; radius | 9.5, 10, 10; 6 to 7 | 10, 10, 10; 6 | matched |
| Command bar width, radius | 765.5, 12 | 765, 12 | matched |
| Command bar input area, text size | 63.5, 18 | 63.5, 18 | matched |
| Command bar row pitch | 50 | 50 | matched |
| Command bar vertical position | centred in the window for a 5-row list | same rule | matched |
| Command bar horizontal position | centred on the **window** | centred on the **page area** | owner's choice 2026-12-27; one line in `CommandBarCenter.m` switches it back |
| Window buttons: centre below window top, first centre from left, spacing | 23.5, 20, 20 | 26, 25, 23 | not matched |
| Sidebar toggle icon centre from left | 87 | 105 | not matched |
| Tab title text size, text left edge | about 14, 43 | 13, 38 | not matched |
| Row favicon left edge | 17 | 17 | matched |

## What is still different, most noticeable first

1. **Command bar colours.** Arc's bar is an opaque light sheet (`#F8F8F8`) with a selected row in the Space's colour and a large soft shadow; Dia's is a dark tinted sheet with a grey selected row. Dia draws these itself.
2. **Command bar rows.** Arc shows "Switch to Tab" with an arrow button on the right of open-tab rows. Dia has no such control.
3. **Sidebar sections.** Arc has a Space name with an icon, pinned tabs and folders above a hairline, then "+ New Tab". Dia has "Recents" and "+ New". Renaming Dia's labels is possible; Arc's Spaces are a feature, not a look.
4. **Sidebar bottom bar.** Arc has archive, Space dots and "+" along the bottom. Dia has nothing there.
5. **Window buttons and toggle position** (table above): 2.5 points lower and 5 further right than Arc's.
6. **Tab title size** (13 against about 14) and text position (5 points further left).
7. **Theme colour.** Arc washes the whole window in the Space's colour. Dia has its own theme tint (the dev copy shows a dark blue-grey); choosing a colour in Dia's own settings gets close.
8. **Dia's New Tab page** still appears when a tab is opened some other way, with its chat, note, schedule and autopilot tiles.
9. **Little Arc.** Not started.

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
