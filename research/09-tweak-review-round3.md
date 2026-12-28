# Tweak review, round 3: CommandBarOpenTabs, SidebarBottomBar, SidebarSections, and the changes to Core, PlainCommandBar, SidebarAddress, SidebarMetrics, CommandBarCenter

Date: 2026-12-27. Scope: the three new tweak files in full, and the listed changes in the other files, as they are at commit e536b31. Checked against `docs/PRINCIPLES.md` and `src/addon/core/ArcLook.h`. `tweaks/NewTabCommandBar/NewTabCommandBar.m` was read for the interplay.

How it was done: everything read in full. No project script was run, no app launched, and no file other than this report was changed. One thing was run: a copy of `ALInsetFrameEdges` (Core.m lines 100-128) compiled on its own in a scratch folder against a plain `NSView`, to confirm S1.

Confidence labels, as in `08`: **reading** (follows directly from the code), **suspected** (depends on Dia behaviour I could not observe).

## Summary

No certain crash, no exception that can escape a hook, and no endless layout loop was found. The casts and `msgSend` signatures match the required type encodings. Tab rows are held weakly and re-checked before they are pressed.

The problems worth fixing first:

- **The bottom bar's room is lost on the second layout pass when `sidebarBottomBar` runs without `sidebarAddress`** (S1). `ALInsetFrameEdges` mistakes Dia's fresh frame for one derived from ours, because a bottom-only inset does not move the origin. Confirmed with the scratch copy.
- **Return can be swallowed and do nothing** (S2): the key handler decides to handle Return with a weaker test than the one `SwitchTo` then applies.
- **Return or a click can follow a "Switch to Tab" mark that belongs to the row's previous content** (S3): the mark is worked out at the cell's last layout and not checked against the row's title when it is used.
- **A click on a marked suggestion is taken on mouse-down and Dia's handler is skipped** (S4): if Dia acts on mouse-up, both things happen.
- **The 44 points are kept free even when the bar is not shown** (S5), in both tweaks that reserve them.

The interplay with `newTabCommandBar` is sound: no stale mark survives a switch (details under "not problems").

---

## Findings, most severe first

### S1. A bottom-only inset is undone on the next layout pass (high; reading for the logic, confirmed by running a copy; the trigger is Dia assigning the tab area's frame on every pass, which `08` R15 records as today's behaviour)

- **Where:** `src/addon/core/Core.m:110-118` (the "same corner as ours but another size" branch); callers `tweaks/SidebarBottomBar/SidebarBottomBar.m:181` and `tweaks/SidebarAddress/SidebarAddress.m:281`, both `ALInsetFrameEdges(content, 0, 0, 44, 0)`.
- **What:** that branch treats any frame with our origin and another size as "derived from our inset frame" and adds the last insets back before applying them again. It was safe while every caller moved the origin (top or left not 0): a fresh frame from Dia then never shares our corner. With top = 0 and left = 0 our frame and Dia's fresh frame have the same origin, so Dia's own frame is taken for a derived one: 44 is added, then 44 is subtracted, and the view keeps Dia's full height. The stored record then says "ours = Dia's frame", so it stays that way.
- **Scratch run** (Dia's frame re-assigned before each call): pass 1 height 656, pass 2 onwards 700; after a resize to 800, 800. With `(39, 2, 44, 2)` the result is stable and correct. With no re-assignment between calls it is also correct.
- **Scenario:** `sidebarBottomBar` on, `sidebarAddress` off. After the second sidebar layout the tab area runs to the bottom of the sidebar under the bar: the last row and Dia's own bottom controls sit behind the three buttons, and the bar's empty areas take the clicks meant for them (S9). The same call is made by `sidebarAddress` when its box is hidden (line 281).
- **Fix:** in `Core.m:110` also require `was.origin.x != 0 || was.origin.y != 0` (a zero top and left cannot tell the two cases apart). Better for this caller: set the bottom edge absolutely, since the container's height is known: height = `NSHeight(container.bounds) - 44 - NSMinY(content.frame)`, written only if different. That needs no memory at all.

### S2. Return is swallowed and nothing happens when the row's tab has changed (medium; reading)

- **Where:** `tweaks/CommandBarOpenTabs/CommandBarOpenTabs.m:457-463` with `114-116`.
- **What:** with our list showing, Return calls `SwitchTo` and returns YES without knowing whether `SwitchTo` did anything. `SwitchTo` returns silently if the row is gone, out of its window, or has another title. On a suggestion row the test before handling is `target.tab.window` only (line 463); the title is not compared there, though `CellMouseDown` (480) does compare it.
- **Scenario:** ⌘T, the list shows a tab that is still loading. Its title changes (or the sidebar reuses that row for another tab). The list is only rebuilt on a bar layout or a text change, so the row still shows the old title. Return: the key is consumed, the bar stays open, nothing happens, and it keeps doing nothing until something else lays the bar out.
- **Also:** line 124 ignores the result of `accessibilityPerformPress`, and by then the bar has been closed. If the press does nothing (S10), Return closes the bar and that is all.
- **Fix:** one function `BOOL Usable(ALTabTarget *)` (row present, in a window, same title) used in `DoCommand`, `CellMouseDown` and `SwitchTo`. In `DoCommand`, if the chosen row is not usable, call `UpdateList(panel)` and try the row at the same index once; if still not usable, fall through to Dia. Make `SwitchTo` return BOOL and return YES from the hooks only when it is YES. Log when the press returns NO.

### S3. The "Switch to Tab" mark on a suggestion row is as old as the cell's last layout (medium; reading for the missing check, suspected for the trigger)

- **Where:** `CommandBarOpenTabs.m:393` (mark stored in `MarkCell`, called from the cell's `layout`), used at `427-435` (Return) and `479-480` (click).
- **What:** table cells are reused. If Dia puts new text into a cell without that cell's own `layout` running (the title view and the stack inside it lay out, the cell does not), the cell keeps the previous suggestion's mark and badge. Return and click then check the tab row against the mark's stored title, which still agrees, but never look at what the row says now.
- **Scenario:** type "git": row 1 is "GitHub", an open tab, marked. Type one more letter: row 1 becomes a search suggestion. If the cell was not laid out again, the badge is still there and Return goes to the GitHub tab instead of searching.
- **Fix:** at the moment of use, read `TitleOfCell(cell)` again and require it to equal `target.title`; otherwise clear the mark, hide the badge and call the original. Cost: one small subtree search per Return or click.

### S4. A click on a marked suggestion is taken on mouse-down, and Dia's own handler never sees it (medium; suspected)

- **Where:** `CommandBarOpenTabs.m:476-485`.
- **What:** the hook switches on `mouseDown:` and returns without calling the original. Dia's rows, and our own `ALTabRow` (line 257), act on mouse-up. If Dia chooses a suggestion in `mouseUp:` or through the table's action, that still arrives after our switch (mouse-up goes to the view that had the mouse-down, even after it has left the window).
- **Scenario:** ⌘T, type, click a row that says "Switch to Tab". We close the bar and press the tab. Dia's mouse-up then loads the suggestion. `newTabCommandBar`'s mark is still set for 0.4 s after the bar closes (`NewTabCommandBar.m:160`), so the load opens a new tab: the user gets the switch and a duplicate tab.
- **Smaller, reading:** a ⌘-click or Option-click on such a row also switches; pressing on the row and dragging off cannot cancel, unlike every other row.
- **Fix:** find out where Dia acts (one click in the dev copy with a log in both). If on mouse-up, hook that instead and leave `mouseDown:` to Dia. Either way, handle only a plain left click with no modifiers.

### S5. The bar's 44 points are kept free when the bar is not shown; and the bar can show with no room made (medium; reading)

- **Where:** `SidebarBottomBar.m:176-181`; `SidebarAddress.m:261, 278, 281`, and its early return at `263-265`.
- **What (a):** `show` needs width >= 150, height > 264 and a visible header, but the inset is applied regardless (`SidebarBottomBar.m:181`). `sidebarAddress` reserves the room whenever the other tweak is installed, with no knowledge of `show`.
- **Scenario (a):** sidebar dragged to 140 points, or a window 250 points high: no bar, and a 44 point empty band under the tab list. (With `sidebarBottomBar` alone S1 hides this by losing the inset; it appears once S1 is fixed. With both tweaks on it is there today for widths 120 to 149 and short windows.)
- **What (b):** `sidebarBottomBar` leaves the inset to `sidebarAddress` whenever that tweak is installed. If `sidebarAddress` returns early (its "full-width block under the header" test at 263-264, the one `08` R15 describes), nobody makes room on that pass, while the bar is shown.
- **What (c):** on its own early returns (`SidebarBottomBar.m:157-167`) an existing bar is left visible where it was.
- **Fix:** one shared predicate in the core, for example `BOOL ALSidebarBottomBarFits(NSView *container, NSView *header)`, used by both tweaks for both the bar and the room. On every early return in `Arrange`, hide the bar if there is one.

### S6. Every suggestion cell layout searches the window and asks the sidebar for its accessibility children (low to medium; reading)

- **Where:** `CommandBarOpenTabs.m:381-392` with `61-73`; also `335-349` on every bar layout and every text change.
- **What:** `MarkCell` runs in `layout` of each visible suggestion cell. Each call does a depth-first search from the window's root for the tab list, has AppKit build the collection view's accessibility children, and calls `accessibilityTitle` on every tab row until a match. With 8 rows and 100 tabs in view of the collection view that is 8 tree walks and up to 800 Swift accessibility calls per keystroke, inside a layout pass. If `accessibilityChildren` makes the collection view lay itself out, that happens inside another view's layout.
- **Fix:** take one snapshot per turn of the run loop: a dictionary from title to `ALTabTarget` kept on the panel, built on first use and dropped with `dispatch_async` to the main queue (or when the bar's text changes). `MarkCell` then does one dictionary lookup.

### S7. The row's right-hand inset is added once and never checked again (low to medium; suspected)

- **Where:** `CommandBarOpenTabs.m:405-423`.
- **What:** the presence of the remembered value (`theirs`) is taken to mean "our inset is in place". If Dia sets the stack's `edgeInsets` again (when it configures a reused cell, or in its own layout), ours is gone, `theirs` is still set, and it is not added again: the row's text runs under the badge. Later, when the row stops matching, the old `theirs` is written back over whatever Dia has now.
- **No loop:** the write happens once per cell while the mark lasts; a stable pass writes nothing.
- **Fix:** remember both numbers (Dia's and ours). If the stack's current right inset equals ours, do nothing; if it equals anything else, take that as Dia's new value and add to it. On removal, write Dia's value back only if the current one is still ours.

### S8. The key handler trusts the list's `hidden` flag instead of the bar's state (low to medium; reading for the missing check, suspected for the trigger)

- **Where:** `CommandBarOpenTabs.m:454`, against `343`.
- **What:** `hidden` is only brought up to date on a bar layout or `textDidChange:`. Text that Dia sets in code (the prefilled address on ⌘L) does not send `textDidChange:`. If no bar layout follows, the list is still showing with text in the field, and Up, Down and Return go to our list.
- **Scenario:** a bar that was laid out while empty, then prefilled by Dia with the page's address: Return switches to the first listed tab instead of loading the address.
- **Fix:** in `DoCommand`, before using the list, check again that `text.string.length == 0 && !text.hasMarkedText`; if not, hide the list (`UpdateList`) and call the original. In the suggestion branch (461) also skip while `text.hasMarkedText`.

### S9. The bottom bar takes clicks in its empty areas and lies over the sidebar's resize edge (low; reading)

- **Where:** `SidebarBottomBar.m:128-154, 174`.
- **What:** `ALBottomBar` spans the sidebar's full width, is added last (on top of `TabSidebar.SidebarResizeRegionView`), and has the default `hitTest:`. For its 44 points of height, a drag on the sidebar's edge reaches our bar, not Dia's resize region; with S1 the rows behind the bar cannot be clicked between the buttons.
- **Fix:** `- (NSView *)hitTest:(NSPoint)p { NSView *hit = [super hitTest:p]; return hit == self ? nil : hit; }` on `ALBottomBar`.

### S10. The requirements for the tab row's press and title can be met by AppKit's own methods (low; reading)

- **Where:** `CommandBarOpenTabs.m:498-499`, `68`, `75-78`.
- **What:** `TabUI.TabView` is an `NSControl` (`research/04` line 195, which lists no accessibility override among its selectors). `class_getInstanceMethod` finds inherited methods, so the two requirements and the `respondsToSelector:` test at line 68 hold for any view. They do not show that Dia's row answers the press or gives the tab's title. `IsCurrentTab` relies on `accessibilityValue` being a number that is true for the current tab; that is not a requirement and cannot be one.
- **Scenario:** a Dia update drops its override. The tweak installs, the list is empty or shows wrong rows, or Return closes the bar and nothing else (S2).
- **Fix:** in `Install`, return NO unless `class_getInstanceMethod(tabClass, sel) != class_getInstanceMethod(NSControl.class, sel)` for both selectors. In `OpenTabs`, skip rows that are hidden or have no window.

### S11. SidebarSections: smaller points (low; reading unless marked)

- `SidebarSections.m:62-63, 80, 85`: every label that is not the first becomes a hairline, not only "the Recents label under pinned tabs" as the header says. If Dia shows a third label, its text is gone too (suspected).
- `85-86`: the arrow is faded with the label, so a folded section is a hairline with nothing to say it is folded or how to open it.
- `43-48`: restoring writes alpha 1. Dia shows the arrow only on hover, so a label that changes from "later" to "first" shows the arrow until Dia next redraws. Fix: on restore, set `header.needsDisplay = YES` and let Dia set its own values, as `HeaderUpdate` already expects.
- `62`: "first" is recomputed only in `layout` and `updateLayer`. A reused header moved without a size change keeps its old look until one of those runs (suspected). If anything sits above the first label inside the list's coordinates (more than 20 points), no label counts as first.
- Right-to-left returns early and leaves Dia's labels alone, which is right.

### S12. Comments and rules that do not match the code (low; reading)

- `CommandBarOpenTabs.m:9-10`: "Needs the Arc-style command bar ... Otherwise the bar is as Dia has it." Only the list checks for `plainCommandBar` (line 336). Without it the badges still appear, and Return and clicks on marked rows still switch.
- `CommandBarOpenTabs.m:25-26`: "Nothing is kept after the bar closes". The list (titles, icons) is associated with the panel (356) and each cell keeps a mark with a copy of a title (393) for as long as Dia keeps those views. Fix: clear `rows` in `ALTabList`'s `viewDidMoveToWindow` when the window is nil, or reword.
- `CommandBarOpenTabs.m:23`: "Touches" does not say that Return, Up, Down and mouse-down in the bar are intercepted; rule 7 asks for it there.
- `SidebarBottomBar.m:13`: "In a sidebar too narrow for three buttons the bar is not shown" omits that the room is still taken (S5) and the height condition.
- `CommandBarCenter.m:16-17`: "Touches" omits the shadow's colour and radius. Line 131's comment reads as if 12% and radius 24 were Arc's numbers; they are Dia's.
- `ArcLook.h:66-70`: `ALInsetFrameEdges` should say that an inset with top and left both 0 is not recognised (S1), or be fixed.
- Rule 4: `accessibilityChildren` and `accessibilityValue` are used and not listed (both inherited; see S10). The five menu titles in `SidebarBottomBar.m:95-119` cannot be listed; if one is missing the button or menu item does nothing, with no sign. Consider building the New menu only from items that exist and are enabled.
- Rule 2: the fifth exception in `docs/PRINCIPLES.md` matches what the code reads.

### S13. Smaller points (low; reading unless marked)

- `CommandBarOpenTabs.m:120`: `SwitchTo` calls the saved original directly. A later hook on the same method by another tweak would be skipped. Send the message to `container` instead; our own hook passes `cancelOperation:` through.
- `365-368`: on the first typed character the list is hidden and the panel re-sent before Dia has any suggestions, so the bar drops to the input alone and grows again (suspected flicker). The same two steps happen on opening: 83.5 high, then with the list.
- `287-300`: any rebuild puts the choice back on the first row.
- `411`: the badge's strong state is read at the cell's layout; if a selection change does not lay the cell out, the old row keeps the strong badge (suspected).
- `81-93`: `IconOf` tests `hidden` on the image view only. A 16 point image inside a hidden parent (a close button) can be taken for the tab's icon. Use `isHiddenOrHasHiddenAncestor`.
- `407-410` and `233-243`: no right-to-left handling; the badge sits at the right over a mirrored row's icon.
- `PlainCommandBar.m:87-88`: the branch for more than 12 rows is still relative (`was - ...`), so a re-sent frame shrinks again (`08` R10, third case). Everything else in `SetFrame` is now absolute and sending the same frame twice changes nothing.
- `SidebarAddress.m:253` and `SidebarBottomBar.m:162`: "class name starts with AL" would also skip a Dia view from a Swift module whose name starts with "AL". Compare with our own classes, or mark our views with an associated flag.
- `SidebarMetrics.m:124-132`: every `CAGradientLayer` two levels under a 38 point row background is faded, whatever it is for (a loading or audio effect would go too; suspected). The write is guarded and idempotent. If Dia sets the opacity again on a selection change without a layout, the gradient is back until the next layout (suspected).

---

## Suspected problems that turned out not to be problems

- **Stale new-tab mark after "Switch to Tab".** `SwitchTo` closes the bar through Dia's own cancel handler, so the panel leaves the window and `PanelWillMove` (`NewTabCommandBar.m:154-169`) drops the mark 0.4 s later unless a newer one replaced it. Pressing a tab row does not go through `load:...fromAddressBar:` with YES. ⌘L clears the mark at once (`Perform`, line 118). So a later ⌘L navigation cannot open in a new tab. The only exposure is the 0.4 s window in S4.
- **Hook order between the two tweaks.** They hook no selector in common. `commandBarOpenTabs` shares `RootView layout` and the cell's `layout` with `plainCommandBar`; `ALHook` chains in either order. If `commandBarOpenTabs` is the outer hook, the divider is computed before the list is updated, but a change of list always changes the panel's height, which lays the bar out again.
- **`panel.frame = panel.frame` in `UpdateList`.** It runs only when the list's height changed. The layout that follows finds the same tabs (`showTabs` returns early), the height unchanged, and writes nothing. One extra pass, no loop. `PlainCommandBar`'s `SetFrame` keeps the top edge in both install orders with `commandBarCenter`.
- **Two frame helpers on one view.** The tab area gets `ALInsetFrameEdges` from exactly one of `sidebarAddress` and `sidebarBottomBar`. `ALAdjustFrame`/`ALMoveFrame` are used on other views (section label and arrow, header row, suggestion stack and highlight). `commandBarOpenTabs` changes the stack's `edgeInsets`, not its frame, so it does not disturb `plainCommandBar`'s `ALAdjustFrame` record.
- **Keys swallowed while the list is hidden.** Up, Down and Return are taken only when the list is unhidden, in the bar and has rows. Typing hides it synchronously in `textDidChange:`. All other commands always reach Dia.
- **Input method composition.** Marked text is part of the text view's string, so the list hides; `hasMarkedText` is checked as well.
- **Views used after they are gone.** Tab rows are weak and re-checked (window and title) both before the bar is closed and in the deferred block. The deferred block has its own `@try`. After `SwitchTo` no hook touches `self` or the panel.
- **Retain cycles and leaks.** Panel to list to rows to target (weak row); cell to badge and mark. No cycle. Views of ours are made once per host view.
- **Second window, horizontal tabs, incognito.** Tabs are taken from the bar's own window (`panel.window`, `cell.window`). With no tab list in the window the result is an empty array: no list, no badges. The New Tab page's bar is not in a panel and is left alone by every hook.
- **Casts and signatures.** `DoCommand` is `BOOL (id, SEL, id, SEL)` against `B32@0:8@16:24`; the others are `v16@0:8` and `v24@0:8@16`. `viewAtColumn:0` on a table with no columns would raise inside the `@try`, and Dia's handler then runs.
- **SidebarSections work in `updateLayer`.** Frame writes go through the helpers and are skipped when unchanged; alpha is written only when not already 0. Setting a subview's alpha does not redraw the header, so there is no redraw loop.
- **CommandBarCenter's shadow change.** After the write the colour's alpha is 0.30, which fails the `< 0.29` test, so it is done once per redraw by Dia. Small shadows (radius under 16) and shadows Dia dims through `shadowOpacity` are left alone.
- **`ALInsetFrameEdges` argument order and the undo arithmetic** (left, top, right, bottom packed as a rect) are right; the only fault is the zero-origin case in S1.

---

## Could not check from reading alone

1. Whether Dia assigns the sidebar's tab area a frame on every layout pass (S1's trigger; `08` says it does). Test: `sidebarBottomBar` alone, look at the bottom of the list after resizing the window.
2. Where Dia acts on a click in a suggestion row: mouse-down, mouse-up or the table's action (S4). Whether the cell receives `mouseDown:` at all when the click lands on a label inside it.
3. Whether Dia lays out a reused suggestion cell when its text changes (S3), and when the selection moves (badge strength).
4. Whether Dia sets the stack's `edgeInsets` again on reuse (S7).
5. What Escape does in Dia's bar when text is present: if the first Escape only clears or resets the text, `SwitchTo` switches the tab and leaves the bar open.
6. Whether the bar's text is prefilled before or after its first layout on ⌘L (S8), and whether the bar has other empty-text states (a chat mode, attached tabs or files) where a list of tabs would be wrong.
7. What `accessibilityChildren` of the tab list returns: order (the header promises the sidebar's order), whether pooled or hidden rows are included, whether asking for it lays the list out, and what `accessibilityTitle` and `accessibilityValue` hold for pinned rows, split tabs and tabs playing audio.
8. Sidebar closed or auto-hidden: whether the tab rows stay in the window. If they do not, the tweak silently offers nothing after ⌘T, which is when Arc users with a hidden sidebar would use it most.
9. Whether Dia has more than two section labels, and whether anything sits above the first one in the list's coordinates (S11).
10. The exact menu titles (the ellipsis character in "Show History…" and "New Profile…", "Open Profile Switcher" under Window), and their state in an incognito window.
11. Right-to-left, a 1x display, and a themed or incognito sidebar's appearance for the new views were reasoned about, not seen.

## Outcome (2026-12-28, after the review)

"Changed" means the code was changed as the finding suggests and compiles; it says nothing about having been seen working. What was actually exercised afterwards is listed under the table.

| Finding | What was done |
|---|---|
| S1 | Changed in the core, and exercised: with `sidebarBottomBar` on and `sidebarAddress` off, the tab area kept its 44 points on first layout, after opening a tab, and after hiding and showing the sidebar |
| S2 | Changed (one `Usable` test; `SwitchTo` reports whether it did anything; Return lists again and retries once, else goes to Dia). The case of a tab changing while listed was not reproduced |
| S3 | Changed (the mark is compared with what the row says at the moment of use). A stale mark was not reproduced |
| S4 | Exercised with real clicks (dev window in front): a click on a marked suggestion went to the tab and made no tab (8 before, 8 after). Changed so that only a plain single left click is taken; modifier clicks were not tried |
| S5 | Changed (one shared rule, `ALSidebarBottomBarFits`, for both the bar and the room; bar hidden in an unknown layout). A narrow or short sidebar was not tried |
| S6 | Changed (the sidebar is asked once per turn of the run loop). Not measured |
| S7 | Changed (Dia's inset and ours both remembered). Not reproduced |
| S8 | Changed (the key handler checks the text itself). Not reproduced |
| S9 | Changed (only the bar's buttons take clicks). Dragging the sidebar's edge at the bar was not tried |
| S10 | Changed (the tweak installs only if the tab row's title and press are Dia's own methods); it still installs on Dia 1.63.0 |
| S11 | Restore now asks Dia to redraw; comment corrected. A folded section shown as a bare hairline is accepted |
| S12 | Header comments corrected; the list drops its rows when the bar closes |
| S13 | `SwitchTo` sends the message instead of calling the saved original; icons are not taken from hidden views; our views are recognised by class. The rest accepted |

Exercised in the dev copy after these changes:
- With the dev window in front (real click paths): click on "+ New Tab" opens the bar; click on a marked suggestion switches without making a tab; double-click on empty sidebar space opens the bar.
- With the dev window in the background (keys and our own buttons): ⌘T shows the list; Down then Return switches (tab count unchanged); typing an open tab's name shows the badge; ⌘L then an address and Return loads in the same tab after a switch (tab count unchanged); the History button opens History; ⌘T on Dia's New Tab page makes no tab; ⌘T then Escape makes no tab; typing an open tab's name then Return switches to it (tab count unchanged); the Back and Forward buttons move between two different pages.
- `tests/run.sh`: 60 passed, 0 failed.

Not exercised after these changes: the "+" menu, the profile dot, incognito and split view with the new tweaks' fixes, light appearance.
