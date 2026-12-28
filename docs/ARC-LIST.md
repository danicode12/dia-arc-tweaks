# The Arc list

What we want back from Arc, in priority order. The test for every item: put Arc and tweaked Dia side by side, and it should be hard to tell them apart.

Status values: `wanted` → `researched` → `written` (code exists, passes the self-test, not yet seen working in a live window) → `checked` (seen working in the dev copy) → `shipped`.

`checked` here means: seen working in the isolated dev copy of Dia 1.63.0, driven by test clicks and key presses and compared by screenshot. Nothing is `shipped` until it has run in an everyday Dia.

| # | Item | Status | Tweak | Notes |
|---|---|---|---|---|
| 1 | URL at the top of the sidebar, no toolbar above the page | **checked** | `sidebarAddress`, `sidebarNavButtons` | Box under the window buttons at Arc's size and position. The toolbar is slid above the visible card, not removed, and comes back from the box's right-click menu. Stays visible in windows without a sidebar (horizontal tabs). Back, Forward and Reload sit at the top right of the sidebar |
| 2 | ⌘T opens a floating command bar over the page | **checked** | `newTabCommandBar`, `commandBarCenter`, `plainCommandBar` | Bar is centred, 765 wide, empty after ⌘T; a typed address or a picked suggestion opens in a new tab; Escape creates nothing. A chat question typed there is handled by Dia as usual |
| 3 | Double-click empty sidebar space opens the command bar | **checked** | `newTabCommandBar` (new-tab bar) or `sidebarDoubleClick` (current-tab bar) | |
| 4 | Arc's sidebar look | **checked** | `sidebarMetrics` | Tile, highlight, tab title and window button sizes and positions now match (table below). Before the tweak: Measured in the live window, Dia 1.63.0 is already close: tab rows 38 high at 41 pitch with radius 10 (Arc 36, 41, 10); favourites tiles 41 high with a 6 gap (Arc 46.5, 8.5); 13 pt text (Arc about 14). Changing these means writing into Swift objects' internals, which the rules forbid |
| 5 | Page as a rounded card inset in the window | **checked** | `pageCard` | 10 pt margin top, right and bottom; radius 6 |
| 6 | Little Arc | not started | | Dia has no equivalent. Needs a helper that catches links from other apps; a project of its own |
| 8 | Pinned tabs above a hairline, section label with icon | **checked** | `sidebarSections` | Uses Dia's own "Pin as Tab" (right-click a tab, hold Option) |
| 9 | Sidebar bottom bar | **checked** | `sidebarBottomBar` | History, profile switcher, New menu; each triggers Dia's own menu command |
| 10 | Switch to Tab; open tabs in an empty command bar | **checked** | `commandBarOpenTabs` | Tabs come from the sidebar's rows; matched by title |
| 11 | Folders | **checked** | `sidebarFolders` | Dia's groups with a folder icon, bold name and no card |
| 7 | No AI clutter | **partly checked** | `sidebarAddress`, `plainCommandBar` | The toolbar's Chat, Personalization, Skills and Autopilot buttons go away with the toolbar; the command bar loses its AI row. Still there: Dia's New Tab page (chat, note, schedule, autopilot tiles) when a tab is opened some other way, and the Chat menu items |

## Not checked yet

- Pinned tabs and folders, dragging a window between screens. (Light and dark appearance, full screen, a second window, an incognito window, split view, auto-hidden sidebar and horizontal tabs were checked; after the 2026-12-27 measurement round only an ordinary window, split view and an incognito window were checked again.)
- Sites that show an info bar or a permission prompt while the toolbar is tucked away (the prompt hangs from the toolbar; use Show Toolbar if one seems missing).
- Extensions' toolbar buttons and the downloads button live in the toolbar: Show Toolbar brings them back.
- Dragging or resizing the command bar by hand.

## Arc against tweaked Dia, measured (points)

Arc from the owner's full-window screenshot (2026-12-27; 1.71 pixels per point, calibrated on the window buttons' 20-point spacing and the 41-point tab rows) and from reference image 12 in `research/arc-reference/images` (2 pixels per point). Ours from window captures of the dev copy at 2 pixels per point with every tweak on. Both were measured with the same script, which finds the edges of each shape or run of text; values are distances from the window's (or the command bar's) top-left corner.

| Element | Arc | Ours | State |
|---|---|---|---|
| Window buttons: centres from the left, centre below the top | 19.4, 39.4, 59.3; 23.5 | 20, 40, 60; 23.5 | matched |
| Window button size | 12 | 14 | set by macOS 26, not by Dia |
| Sidebar toggle icon: centre from the left, width | 86.8, 18.7 | 87, 18 | matched |
| Back, Forward, Reload: centres from the sidebar's right edge, icon width | 90, 56, 22; 15, 14, 14 | 89.5, 55.5, 21.5; 15, 15, 14 | matched |
| Address box: top, height, side inset | 45, 36, 8 | 45, 36, 8 | matched |
| Address text: left edge, font | 20.7, 13 pt regular | 21, 13 pt regular | matched |
| Gap from address box to favourites | 8 | 8 | matched |
| Favourite tile height, gap, icon | 46 to 47, 8, 16 | 47, 8, 16 | matched |
| Sidebar side padding | 8 | 8 | matched |
| Tab row pitch, highlight height, radius | 41, 35, 10 | 41, 35, 10 | matched |
| Tab row favicon: left edge, size | 17.3, 16 to 17 | 17 to 18.5, 16 | matched |
| Tab title: left edge, font | 43.6, 14 pt regular | 43.5, 14 pt regular | matched |
| "New Tab" row label | "New Tab" | "New Tab" | matched |
| Page card margin top, right, bottom; radius | 9.5, 10, 10; 6 to 7 | 10, 10, 10; 6 | matched |
| Command bar width, corner radius | 765.5, 12 | 765, 12 | matched |
| Command bar input area height; divider | 63.5; hairline inset 11.5 | 63.5; hairline inset 11.5 | matched |
| Command bar input: text centre below the top, text left edge, icon centre | 31.7, 52.3, 31.7 | 31.7, 52.3, 32 | matched |
| Command bar input text; placeholder | 18 pt; "Search or Enter URL..." medium | 18 pt; the same, medium | matched |
| Command bar rows: first row top, pitch, height | 70, 50, 46 | 70, 50, 46 | matched |
| Command bar rows: side inset, radius, text size | 10, 6.5, 14 | 10, 6.5, 14 | matched |
| Command bar edge | half-point grey line | half-point line | matched |
| Command bar shadow | large and soft | Dia's own large soft shadow, lighter than Arc's | close |
| Command bar vertical position | centred in the window for a 5-row list | same rule | matched |
| Command bar horizontal position | centred on the **window** | centred on the **page area** | owner's choice 2026-12-27; one line in `CommandBarCenter.m` switches it back |

## Colours

Dia has Arc's theme wash built in, so no tweak is needed. **Settings → Profiles → (your profile) → Theme Color**: pick one of the eight colours, then click the selected colour again and turn the knob that appears up to the ★. At full intensity the sidebar becomes a vivid gradient in that colour, and the address box, tiles, selected tab and command bar all take their colour from it, as in Arc. The dev copy is set to purple at full intensity to compare with the owner's Arc screenshot.

What stays different in colour: Arc's command bar in light mode was an opaque near-white sheet with the selected row in the Space's colour; Dia's bar is tinted by the theme, with a lighter patch for the selected row. The owner asked on 2026-12-27 not to spend more effort on colours for now.

## What is still different, most noticeable first

Looks:

1. **Gap around the hairline.** Under pinned tabs Dia's section label is 41 points tall, so the hairline has about 12 points more space around it than Arc's.
2. **Window button size and window corner radius.** Set by macOS 26 (14-point buttons, rounder corners); Arc's screenshots are from older macOS. Left alone.
3. **Favourite tiles** stretch to fill the row (3 tiles are wider than Arc's 4). Arc did the same; with 4 or more favourites they match.
4. **Section label text.** Arc showed the Space's name; ours shows Dia's own "Pinned" or "Recents", with an icon of ours.
5. **Bottom bar middle.** Arc showed one icon or dot per Space; ours shows one dot that opens Dia's profile switcher.

Behaviour:

6. **Dia's New Tab page** still appears when a tab is opened some other way, and when ⌘T is pressed while already on that page.
7. **Folders.** Dia's groups now look like Arc's folders (`sidebarFolders`), but they live among today's tabs; Arc's folders lived in the pinned area.
8. **Switch to Tab matches by title**, not address; Arc matched the address.
9. **Little Arc.** Not started.

Done since the first list (2026-12-27 night): section labels and hairline (`sidebarSections`), flat selected tab, darker command bar shadow, the sidebar bottom bar (`sidebarBottomBar`), "Switch to Tab" and the open-tabs list in an empty command bar (`commandBarOpenTabs`).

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
