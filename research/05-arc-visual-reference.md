# 05 — Arc for macOS visual reference (public sources only)

Compiled 2026-12-27. Everything here comes from public web material: arc.net (live and Wayback Machine), the archived Arc Help Center (resources.arc.net via web.archive.org), and three reviews (TidBITS, Zapier, All Things How). Nothing was read from `~/Library`, and Arc was not launched.

Images are in `arc-reference/images/` (15 files, all verified as PNG/JPEG with `file`).

## Read this first: what is solid and what is not

- **Solid (measured from true @2x screenshots, images 11–13):** traffic-light position, sidebar inner padding, URL element height, favourites tile height and gap, tab row height and pitch, page-card inset and radius, window radius, command bar size/position/radius, split-view gap.
- **Not found:** any usable **dark-mode** screenshot of Arc for macOS. No dark colours are reported. This is the biggest gap.
- **Not found:** a full-window screenshot with the **sidebar hidden**. Only a small, annotated screenshot of the hover-peek state (image 14) and a written description.
- **Not found:** a screenshot of the **default (uncoloured) theme taken from the real app**. Default-theme light colours come from an official marketing render (image 02), which may differ slightly from the app.
- **Little Arc** is only covered by a May 2023 (pre-1.0) crop of the top of the window (image 08). Arc's Oct 12, 2023 release notes say Little Arc then got "improvements to design", so its chrome may have changed afterwards. Full window size could not be measured.
- **Hover fill** of a sidebar tab row was not visible in any image.
- **Row spacing changed over time.** Official 2023 renders and the May 2023 TidBITS screenshot show a tab pitch of about 45–46 pt; the later Zapier screenshots show 41 pt. Arc 1.21.0 (Dec 14, 2023) notes say "We've made a bunch of small but mighty pixel tweaks to tab spacing", which probably explains it. The table uses the later value.
- **Sidebar width is user-resizable**, so the widths below are observations, not a fixed spec.
- PIL was not available. Pixels were read exactly by converting each image to BMP with `sips` and parsing it with a small pure-Python script (row/column colour-run scans). Text sizes are inferred from capital-letter height and are the least certain numbers here.

## 1. Image manifest

Scale = image pixels per point, inferred from traffic lights (12 pt diameter, 20 pt centre spacing) unless noted.

| # | File | Source URL | Date / version | Shows | Pixels | Scale |
|---|---|---|---|---|---|---|
| 01 | `01-official-mmmhome-coral-theme.png` | https://arc.net/browser-mmmhome.png (still live; also Wayback 2023-07-26) | Official marketing render, July 2023 (1.0 launch era) | (a)(f) Full window, coral theme: URL element, 3 favourites, pinned folders, divider, New Tab row, selected tab, Spaces switcher. Transparent background with shadow | 2000×1119 | ≈1.4 (lights 28 px apart) |
| 02 | `02-official-zero-chrome-default-light.png` | https://arc.net/zero-chrome.png (Wayback first seen 2024-05) | Official render, 2024 | (a) Full window, **default light grey theme**, 4 favourites, folders, selected tab | 1400×933 | ≈0.97 |
| 03 | `03-official-space-swiping-gradient.png` | https://arc.net/space-swiping.png | Official render, 2024 | (f) Orange→red gradient Space, today tabs, Spaces dots | 1400×933 | ≈0.97 |
| 04 | `04-official-themes-gradient-split-picker.png` | https://arc.net/students/features/themes.png (Wayback 2024-09) | Official render, Sept 2024 | (e)(f) Pink→green gradient Space, split view, Theme Picker panel (auto/light/dark buttons) | 1200×800 | ≈1.0 |
| 05 | `05-tidbits-split-view-full-window.jpg` | https://tidbits.com/uploads/2023/05/Arc-Split-View-scaled.jpg | Real screenshot, May 2023 (pre-1.0) | (a)(e) Full window, purple theme, 8 favourites in 2 rows, many pinned rows, split tab, today tabs, Spaces icons | 2560×1465 | ≈1.0 (site-downscaled JPEG, grainy) |
| 06 | `06-tidbits-command-bar-current-tab.png` | https://tidbits.com/uploads/2023/05/Arc-Command-Bar-current-tab.png | Real, May 2023 — **old** command bar design (before Aug 10, 2023 refresh) | (b) Command bar after Cmd+L: full URL selected | 1558×698 | 2.0 |
| 07 | `07-tidbits-command-bar-commands.jpg` | https://tidbits.com/uploads/2023/05/Arc-Command-Bar-commands.jpg | Real, May 2023, old design | (b) Command bar with typed command and action rows | 1558×698 | 2.0 |
| 08 | `08-tidbits-little-arc.png` | https://tidbits.com/uploads/2023/05/Arc-Little-Arc.png | Real, May 2023 (pre-redesign) | (c) Top of a Little Arc window: lights, back, centred URL field, "Open in <Space> ⌘O" button | 2024×728 | 2.0 |
| 09 | `09-tidbits-sidebar-url-and-command-bar.jpg` | https://tidbits.com/uploads/2023/05/Arc-address-bar.jpg | Real, May 2023 (two crops side by side, edited composite) | Sidebar URL element showing host only, next to command bar showing full URL | 2052×856 | 2.0 |
| 10 | `10-tidbits-library-spaces.jpg` | https://tidbits.com/uploads/2023/05/Arc-Spaces-sidebar.jpg | Real, May 2023 | Library "Spaces" view; shows a hovered row with ··· and × | 2536×1188 | 2.0 |
| 11 | `11-zapier-full-window-gradient.png` | https://images.ctfassets.net/lzny33ho1g45/11U29nTQgUBEsYgZPPJwXr/fcaa95e5383b65c3c994ceee93aa6b85/arc-screenshot.png (from zapier.com/blog/arc-browser-review) | Real. Article published 2023-09-18, updated 2025-05-08; Arc 1.x, exact version unknown | (a)(f) **Uncropped** full window over desktop, peach→pink gradient, 4 favourites, folders, divider, New Tab, selected tab, Spaces switcher. A site popover overlaps the page | 3524×2010 | 2.0 |
| 12 | `12-zapier-command-bar-over-page.png` | …/1zYBWZt8UooCxPlNsnGGxD/20eb0588099e41e92c77ba7ba617fca4/arc-new-tab.png | Same article | (b) **Command bar (Cmd+T) over a page**, new design. Window cropped ~5 pt on each edge | 3414×1894 | 2.0 |
| 13 | `13-zapier-split-view.png` | …/5p23iaZyVYSALXbOKe5PeQ/63b932df451014b6d575a024c536b48a/arc-split-view.png | Same article | (e) Split view with per-pane toolbars, split tab in sidebar. Cropped at edges | 3424×1898 | 2.0 |
| 14 | `14-allthings-sidebar-hidden-hover-peek.png` | https://static.allthings.how/content/images/2023/11/Screenshot-2023-11-09-at-2.12.21-PM-1.png | Real, Nov 2023 (≈1.16–1.17). **Annotated with a red arrow**, downscaled | (d) Sidebar hidden, floating sidebar revealed on hover over the page (dark green theme) | 907×510 | ≈1.0 |
| 15 | `15-allthings-command-bar-nov2023.png` | https://static.allthings.how/content/images/2023/11/Screenshot-2023-11-09-at-3.40.02-PM-1.png | Real, Nov 2023. **Annotated**, downscaled | (b) Command bar, new design, with "Search Actions / Tab" hint | 974×548 | ≈1.0 |

Checked and rejected: Wikipedia's macOS screenshot (387×258, too small); Commons has only a Windows screenshot; The Verge's images are from Nov 2022; arc.net's current "farewell" page images show only the Library; PopSci's are cropped with a colour overlay; the help centre's own CleanShot images (intercomcdn) now return 404.

## 2. Measurements (points)

"Img" is the image the number came from. Uncertainty is ± in points.

### Window and page card

| Item | Value | ± | Img | Notes |
|---|---|---|---|---|
| Window corner radius | 10 | 1.5 | 11 | Fitted to the top-left edge profile; matches the standard macOS (pre-Tahoe) window radius |
| Traffic lights: diameter / spacing | 12 / 20 | 0.5 | 11, 12 | Standard size |
| Traffic lights: first light centre from window left / top | 20 / 23.5 | 0.5 | 11 | Left edge of first light is 14 pt from the window edge. Not the default macOS position (lights are inset further) |
| Page card inset: top | 10 | 0.5 | 11 (and 01 at 1.4×) | Window top edge to card top |
| Page card inset: right | 10 | 0.5 | 11 | |
| Page card inset: bottom | 10 | 0.5 | 11 | |
| Page card inset: left (sidebar open) | = sidebar width | — | 11 | Card starts where the sidebar ends; no extra gutter beyond the sidebar's own 8 pt padding |
| Page card corner radius | 6 | 1 | 11 | |
| Page card border / shadow | No hard border; soft dark halo ≈3 pt wide | 1 | 11 | Sidebar colour darkens by ~10% over the last 6 px before the card |
| Sidebar width (window edge to card) | 181 (img 11); ≈226 (img 01); ≈234 (img 02); ≈245 (img 05) | 1–5 | as listed | User-resizable. 181 pt is the narrowest seen |

### Sidebar contents (sidebar open)

| Item | Value | ± | Img | Notes |
|---|---|---|---|---|
| Inner padding, left (window edge → elements) | 8 | 0.5 | 11 | URL element, tiles and tab rows all share the same left and right edges |
| Inner padding, right (elements → page card) | 8.5 | 0.5 | 11 | |
| URL element height | 36 | 0.5 | 11, 12 | |
| URL element top, from window top | 46.5 | 0.5 | 11 | Sits below the traffic-light / nav-button row |
| URL element width | sidebar width − 16.5 | 1 | 11 | Full width between paddings |
| URL element corner radius | 10 | 2 | 11 | Looks like a continuous ("squircle") corner |
| Gap, URL element → favourites grid | 8.5 | 0.5 | 11 | |
| Favourites tile height | 46.5 | 0.5 | 11, 12 | |
| Favourites tile width | Fills the row: 77.5 with 2 per row at 181 pt; narrower with 3 or 4 per row | 1 | 11, 12, 02 | Columns stretch to fill the width |
| Favourites gap (both directions) | 8.5 | 1 | 11, 12 | Probably 8 nominal |
| Favourites tile corner radius | 10 | 2 | 11 | |
| Tab row height (selected row fill) | 36 | 0.5 | 11 | |
| Tab row pitch (row to row) | 41 | 0.5 | 11 | So ≈5 pt between row fills. Earlier builds / official renders: ≈45–46 |
| Tab row corner radius | 10 | 2 | 11 | |
| Tab favicon size | 16 | 0.5 | 11 | |
| Favicon left edge from row left | 10 | 0.5 | 11 | |
| Title text start from row left | 39 | 1 | 11 | ≈13 pt after the favicon |
| Tab title text size | ≈14 | 1 | 11 | Capital height 10 pt. Medium-looking weight |
| Divider between pinned and today's tabs | 1 pt line, inset from both sides, "Clear" label at its right on hover | — | 02, 11 | Position not measured precisely |
| Spaces switcher row | Icons centred ≈27 pt above the window bottom; Library icon at left, "+" at right, Space icons/dots between | 2 | 11 | |
| Folder / nested row indent | Not measured | — | — | Visible in 01–03 only on scaled renders |

### Command bar (new design, after Aug 10, 2023)

| Item | Value | ± | Img | Notes |
|---|---|---|---|---|
| Width | 765.5 | 1 | 12 (and 06: same width in the old design) | Fixed; window was ≈1718 pt wide |
| Height with 5 result rows | 327.5 | 1 | 12 | Grows with the number of rows |
| Horizontal position | Centred on the **window** (not on the page card) | 2 | 12 | |
| Vertical position | Vertically centred in the window; top edge ≈310 pt below the window top in a ≈957 pt window | 3 | 12 | Release notes (Nov 2, 2023): new windows "always open with the command bar in its center location" |
| Corner radius | 12 | 1.5 | 12 | Fitted to edge profile |
| Border | 1 px (0.5 pt) grey line, about #A4A4A4 over the page | — | 12 | |
| Shadow | Large, soft, dark right at the edge and fading over more than 75 pt below | — | 12 | Offset and blur not separable from one image |
| Input area height | 63.5 | 0.5 | 12 | Then a 0.5 pt divider inset 11.5 pt each side |
| Input text size | ≈18 | 1 | 12 | Capital height 13 pt; text starts 54 pt from the bar's left edge |
| Result row height / pitch | 46 / 50 | 0.5 | 12 | 6 pt between divider and first row; ≈11.5 pt under the last row |
| Result row inset from bar edge | 9.5 | 0.5 | 12 | |
| Selected result row radius | 6.5 | 1 | 12 | |
| Row icon tile / trailing arrow button | 24 × 24, tile starts 10 pt from row left | 0.5 | 12 | |

### Split view

| Item | Value | ± | Img |
|---|---|---|---|
| Gap between panes | 10 | 0.5 | 13 |
| Focused-pane outline | 2 pt, theme accent colour | 0.5 | 13 |
| Per-pane toolbar height | 32, plus a 1 pt divider | 0.5 | 13 |

### Little Arc (May 2023 design — treat as provisional)

| Item | Value | ± | Img | Notes |
|---|---|---|---|---|
| Window width in the sample | 1008 | 1 | 08 | User-resizable; height unknown (image is cropped) |
| Top bar height (window top → page card) | 47 | 0.5 | 08 | |
| Page card side inset / radius | 5 / ≈5 | 0.5 / 1 | 08 | |
| Traffic lights | 12 pt, 20 pt spacing, first light's left edge 11 pt from window edge | 0.5 | 08 | |
| URL field | 31 pt high, 8 pt below window top, centred host text, search icon at left, share/link icons at right | 0.5 | 08 | |
| "Open in <Space> ⌘O" button | 30 pt high, at top right, with a ⌄ menu for other Spaces | 0.5 | 08 | |

### Sidebar hidden

Not measurable. Image 14 shows only that hovering at the left edge floats the sidebar over the page as its own rounded panel with a shadow, at the sidebar's normal width (≈268 pt in that sample). TidBITS describes "a ring of color around the window" when the sidebar is hidden, which suggests the page card keeps an inset on all four sides; the left inset value is unknown.

## 3. Colours

All light mode. **No dark-mode values could be sampled.**

### Default theme (image 02, official render, exact pixel values)

| Element | Colour | Notes |
|---|---|---|
| Sidebar / window background | #ECECEC (top) to #EBEBEB | |
| URL element fill | #DDDDDD | ≈ black at 6% over the background |
| Favourites tile fill | #DFDFDF | ≈ black at 5.5% |
| Selected tab fill | #FBFBFB–#FDFDFD | ≈ white at 80% over the background; thin drop shadow under it (≈1.5 pt, darkest #D1D1D1) |
| Pinned/today divider | #E1E1E1 | |
| Tab and folder title text | #000000 (darkest pixel) | |
| URL text | ≈ #393939 | Darkest pixel; may be lighter than true colour due to antialiasing |
| "New Tab" label and nav icons | ≈ #676767 | |
| Space name label | ≈ #737373 | |
| Page card | Page content; no border colour | |

### Themed Space (images 11 and 12, real app, peach→pink gradient)

| Element | Colour | Notes |
|---|---|---|
| Sidebar background | #F5AA8F (top) → #F6818D (bottom) | Gradient set by the user's theme |
| URL element fill | #EBA28B over #F5AA8F | ≈ black at 4–5% |
| Favourites tile fill | #EBA08A / #E9A18A | Same overlay |
| Selected tab fill | #F5EBE9 over ≈#EA9085 | ≈ white at 80–85% |
| "New Tab" row while command bar is open | #FFCCC5 over #FFA598 | ≈ white at 43% |
| Tab title text | #310F00 | Tinted by the theme, not pure black |
| URL text | ≈ #5C4137 | |
| Hover fill | Not visible in any image | |

### Command bar (image 12)

| Element | Colour |
|---|---|
| Bar fill | #F8F8F8 (looks opaque) |
| Divider under input | #DFDFDF |
| Selected row | #D39779 (theme-tinted; purple #B9A0D0 in image 06's purple Space) with white text |
| Row icon tile (selected) / arrow button (unselected) | #FFFFFF / #ECECEC |
| Placeholder text | #BBBBBB |
| Old design fill (image 06) | #F9F8FA with a #E0DFE1 edge |

## 4. Behaviour (with citations)

Help Center pages are cited by their original URL plus the Wayback capture used.

**Sidebar URL element**
- Shows the host only (e.g. `support.apple.com`, `mmmhome.io`), with a link/copy icon and a site-controls icon at its right. Seen in images 01, 02, 09, 11. All Things How: Arc shows "the URL bar" in the sidebar with the "Site Control" icon ([All Things How, Nov 2023](https://allthings.how/how-to-use-the-arc-browser)).
- Clicking it turns it into the Command Bar: "When you click it, it expands to become what Arc calls the Command Bar" ([TidBITS, May 2023](https://tidbits.com/2023/05/01/arc-will-change-the-way-you-work-on-the-web/)). Image 09 shows the result: the full URL, selected.
- Hovering it reveals pinned extensions: "Hover over the URL Bar to access any pinned extensions" (Arc 2023 release notes, Nov 30, 2023 — [archived](https://web.archive.org/web/20240420111048/https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes)).
- Right-clicking it shows or hides the Toolbar (same release notes, Sept 21, 2023). The full URL is only shown persistently in the optional top Toolbar: enable with Command-Shift-D, then right-click → "Show Full URL", or Settings → Advanced → "Show full URL when Toolbar is enabled" ([Help Center](https://resources.arc.net/hc/en-us/articles/25625458052247-How-Do-You-View-the-Full-URL-at-the-Top-of-the-Page-in-Arc-for-Desktop), archived).
- Not confirmed from a primary source: whether hovering the sidebar URL shows the full URL in a tooltip.

**Cmd+T and Cmd+L**
- Command-T = "New tab"; Command-L = "Change current tab URL" ([Keyboard Shortcuts, archived 2025-10-08](https://web.archive.org/web/20251008230313/https://resources.arc.net/hc/en-us/articles/20595231349911-Keyboard-Shortcuts)).
- "Press Command-L to open the Command Bar in the middle of the current window with the URL for the current tab selected… Press Command-T to open the Command Bar in the middle of the current window, ready for you to enter a search or URL" (TidBITS, above).
- In split view, Command-L changes the URL of the focused pane ([Split View help, archived 2024-02-23](https://web.archive.org/web/20240223045455/https://resources.arc.net/hc/en-us/articles/19335393146775-Split-View-View-Multiple-Tabs-at-Once)).
- "Hitting CMD L and Enter in the Command Bar will now refresh the current page" (2023 release notes).

**Double-clicking empty sidebar space**
- "You can double-click on the empty sidebar to quickly open the Command Bar to create a New Tab" ([All Things How](https://allthings.how/15-arc-browser-tips-tricks-to-make-web-browsing-effortless/)). Secondary source only; not found in Arc's own help pages.
- Related: right-clicking empty sidebar space offers "theme" ([Spaces help, archived 2024-02-23](https://web.archive.org/web/20240223033542/https://resources.arc.net/hc/en-us/articles/19228064149143-Spaces-Distinct-Browsing-Areas)); double-clicking a pinned tab renames it (All Things How).

**Hide/show sidebar**
- Command-S toggles it ([Help Center](https://resources.arc.net/hc/en-us/articles/25619487530519-How-Do-You-Hide-the-Sidebar), archived 2024-09-17). When hidden, moving the mouse to the left edge reveals it temporarily, in windowed and full-screen mode (TidBITS reader comments, June 2023; image 14).
- "The Sidebar will now dim slightly when the Arc Window is not in focus" (release notes, Oct 12, 2023).

**Little Arc** ([Help Center, archived 2024-02-23](https://web.archive.org/web/20240223031911/https://resources.arc.net/hc/en-us/articles/19235387524503-Little-Arc-Quick-Lookups-Instant-Triaging))
- Opens when you click a link in another app; Command-Option-N opens a new Little Arc search from anywhere; Command-Option-click on a tab opens it in Little Arc.
- "Open In" button at the top moves the page into the sidebar; Command-O sends it to the most recent Space, Command-Option-O to a chosen Space.
- Little Arc windows auto-archive, every 6 hours by default. Multiple Little Arc windows have been allowed since Oct 12, 2023. Can be turned off in settings.

**Pinned tabs vs today's tabs** ([Pinned Tabs help, archived 2024-02-23](https://web.archive.org/web/20240223040316/https://resources.arc.net/hc/en-us/articles/19231060187159-Pinned-Tabs-Tabs-you-want-to-stick-around))
- Pinned tabs live above the horizontal line, belong to one Space, can be in folders, and never auto-archive.
- A pinned tab keeps you on its site: a link that would leave it opens in Peek. Clicking the tab's icon (or Command-T → "Reset Tab") returns it to the pinned URL. A slash next to the name means you are on a different page than the pinned one ([Help Center](https://resources.arc.net/hc/en-us/articles/25625148480279-Why-is-There-a-Slash-Next-to-My-Pinned-Tab-s-Name)).
- Pin/unpin: drag across the line, or Command-D. The pinned section can be collapsed with the caret next to the Space title.
- Favourites are pinned tabs shown as icon tiles at the very top, shared by every Space, up to 12 ([Favorites help, archived 2024-02-23](https://web.archive.org/web/20240223025832/https://resources.arc.net/hc/en-us/articles/19230755904151-Favorites-Top-Tabs-Across-Every-Space)).

**Auto-archive** ([Help Center, archived 2025](https://web.archive.org/web/2025/https://resources.arc.net/hc/en-us/articles/19228855311127-Auto-Archive-Clean-as-you-go))
- Idle unpinned tabs archive after 12 hours by default; viewing or clicking a tab resets its timer. Timing is set per profile in Settings → General → Profiles → "Archive tabs after".
- It cannot be disabled. Archived tabs are restored from Command-T → "View Archive".
- Command-Shift-K clears unpinned tabs (Keyboard Shortcuts page). Hovering the sidebar shows a "Clear" control on the divider (All Things How; visible in image 11).

**Themes**
- Each Space has its own theme; the Theme Picker also sets Light / Dark / Automatic for all Spaces. Using (−) to deselect all colours restores the default theme (Spaces help above; [Restore Default Theme](https://resources.arc.net/hc/en-us/articles/25625261733143-How-Do-I-Restore-the-Default-Theme-for-Arc-for-Desktop)).
