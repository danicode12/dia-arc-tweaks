# Tweak review, round 2: SidebarMetrics, SidebarNavButtons, PlainCommandBar, CommandBarCenter, SidebarAddress (label and inset), frame helpers in Core.m

Date: 2026-12-27. Scope: the files above as they are in the working tree (commit 4d20faa plus the uncommitted changes to `SidebarMetrics.m` and `SidebarNavButtons.m`), checked against `docs/PRINCIPLES.md` and `src/addon/core/ArcLook.h`.

How it was done: everything read in full. Nothing was built, run or launched, and no file other than this report was changed. Facts about Dia come from `research/02` and `research/04` where cited.

Confidence labels, as in `07`: **reading** (follows directly from the code), **suspected** (the code has no guard, but whether it triggers depends on Dia behaviour I could not observe).

## Summary

No certain crash and no certain endless layout loop was found. Every hook calls the original, the IMP casts match the required type encodings, and our work is inside `@try` everywhere it can throw.

The problems worth fixing first:

- **SidebarMetrics restyles tab titles and row highlights wherever Dia uses those classes, not only in the sidebar** (R1). `research/02` shows the same row classes are used by the horizontal tab strip.
- **The title's width is stretched to the row's right edge whenever its text is longer than the box Dia gave it** (R2), so it can run under a close button or badge that Dia had made room for.
- **PlainCommandBar's panel height change is relative to whatever frame arrives** (R3). `CommandBarCenter` itself sends the panel's current frame back through `setFrame:`, which is exactly the case that shrinks twice.
- **CommandBarCenter's shadow reshaping writes the wrong property on one kind of layer** (R4) and is not limited to the command bar.
- **The header row in SidebarMetrics is restored and re-moved on every layout pass** (R5), so that pass is never a no-op, and it uses a gap it may have declined to apply (R6).
- **Two header comments say "reads nothing but X" and the code reads more** (R7): every tab title in SidebarMetrics, every suggestion's text in PlainCommandBar.

---

## Findings, most severe first

### R1. Tab titles and highlights are restyled outside the sidebar, including the horizontal tab strip (medium; reading for the missing check, suspected for the effect)

- **Where:** `tweaks/SidebarMetrics/SidebarMetrics.m:155-158` (`ContentLayout`, hook on every `TabUI.TabContentView`), `121-153` (`StyleTitles`), `102-116` (`RowLayout`, hook on every `TabUI.TabBackgroundView`).
- **What:** neither hook checks that the view is in the sidebar. `research/02` lines 498, 506 and 620 show `TabView`, `TabContentView` and `TabBackgroundView` are also the top tab strip's row classes (`HideTabStrip.m`), and `research/04` line 159 says Dia has a `tabStrip` layout.
- **Scenario:** switch Dia to horizontal tabs with `sidebarMetrics` on. Every strip tab's title becomes 14 point, moves 3 points right and is widened by the rule in R2. If a strip tab's background happens to be 38 points high, its shapes are shortened to 35. The tweak's name and header promise sidebar rows only.
- **Fix:** at the top of `ContentLayout` and `RowLayout`, walk up the superviews (about ten steps) and return unless one is a `TabList.TabListView`. Cache nothing; the walk is cheap.

### R2. A long title is widened to the row's edge, over whatever Dia put to its right (medium; reading for the logic, suspected for the trigger)

- **Where:** `SidebarMetrics.m:144-147`.
- **What:** `width = MIN(room, MAX(NSWidth(frame) - 3, fits))`. `fits` is the text's full width. For any title Dia truncated, `fits` is larger than Dia's width, so the result is `room`, which is always "10 points short of the row's right edge". Dia's own right edge is used only for titles that fit.
- **Scenario:** hover a tab with a long title. Dia shows the close button (`TabContentView.closeButton`, `research/04` line 198) and, presumably, ends the title before it. Our pass makes the title run to 10 points from the row's edge, so the text and its feathered end sit under the close button. The same applies to `badgeView` (for example an audio indicator).
- **Not confirmed:** whether Dia shortens the title for the close button or lays the button over it. One hover in the dev copy answers it.
- **Fix:** widen only a title Dia sized to its text. For example: keep `NSWidth(frame) - kTitleShift` unless Dia's right edge is clear of every visible sibling, and cap `room` at the smallest `NSMinX` of a visible sibling that starts to the right of the label.

### R3. The command bar panel's height change is not idempotent, and CommandBarCenter triggers the bad case itself (medium; reading for the logic, suspected for the trigger)

- **Where:** `tweaks/PlainCommandBar/PlainCommandBar.m:72` (`want = was - (rowHeight - kExtraInput)`); `tweaks/CommandBarCenter/CommandBarCenter.m:127` (`self.frame = self.frame`).
- **What:** with no suggestions showing (the state the bar opens in, `docs/ARC-LIST.md` line 77), the hook subtracts a fixed amount from whatever height arrives. It has no memory of having done so. A frame that is our own, or derived from our own, is reduced again.
- **Scenarios:**
  1. `MovedToSuperview` in CommandBarCenter re-sends the panel's current frame. If Dia sized the panel (with the bar already inside it) before adding it to the window, PlainCommandBar reduces the height once on Dia's call and a second time on ours. The measured 63.5 point input area says this does not happen on 1.63.0 in the ordinary opening path, so the order there must be "add, then size" or "size, add, size". It is one reordering away.
  2. `research/07` F9 records that Dia re-sets the panel's frame from the origin it reads back. Any such write (`frame.origin = …; setFrame(frame)`) carries our reduced height and loses another `rowHeight - 16.5` points each time.
- **Fix:** remember on the panel (associated objects) the height Dia last asked for and the height we passed on. If the incoming height equals the one we passed on, pass it through unchanged. Or make the empty state absolute, as the suggestions branch already is: `want = kInputArea + border`. In `MovedToSuperview`, re-send the frame only when `Centred(self, frame)` differs from `frame`; today it runs for every popover of that class.

### R4. Shadow reshaping can give a shadow-only shape layer a filled path, leaves a shape layer's own shadow outline at radius 20, and is not limited to the command bar (medium; reading for the logic, suspected for the trigger)

- **Where:** `CommandBarCenter.m:96-111`.
- **What (a):** the rectangle is taken from `path` if the layer is a shape layer with a path, else from `shadowPath`. The write then goes by class alone: `if (shape) layer.path = path; else layer.shadowPath = path`. A `CAShapeLayer` with no `path` but a `shadowPath` therefore gets a `path`. A shape layer's default fill is opaque black.
- **What (b):** a shape layer that has both a `path` and a `shadowPath` has only its `path` replaced, so its shadow keeps Dia's radius 20 corners behind a radius 12 sheet.
- **What (c):** the test for "floating" is "inside a `DynamicPopover` root view" (line 94). Any other popover built on `AssistantPanelUIBase.AssistantPanelRootView` gets a radius 12 outline while its layers keep radius 20, because the `Layout` hook (line 78) does require the command bar.
- **What (d):** the path is rebuilt and assigned on every `layout` and every `updateLayer` of the two shadow views, even when it is already ours. No loop follows (a layer property does not invalidate the view), but it is work per pass and it cancels any path animation Dia runs.
- **Fix:** treat the two properties separately (`if (shape && shapeLayer.path) …; if (layer.shadowPath) …`), each with its own bounding-box test. Require `ALFindSubview(root, barClass)`. Skip the write when `CGPathEqualToPath(existing, path)`.

### R5. The header row is put back to Dia's frame and moved again on every layout pass (medium; reading)

- **Where:** `SidebarMetrics.m:202-210`.
- **What:** `ALMoveFrame(row, 0, 0)` is used only to learn Dia's frame, but when the row still has our frame it really writes Dia's frame back; `ALAdjustFrame` then writes ours again. Every other use of the helpers writes nothing once the layout is stable. This one always writes twice, and when `narrower` is not 0 both writes change the row's size, so the stack view lays out twice as well.
- **Why it matters:** rule "safe to run after every layout pass" depends on a stable pass being a no-op. If any Dia version relays out the header when the row's frame changes, this pair never settles, while the single-write helpers would. `LightsMoved` (line 238) and the nav-button tweak's window-update pass add further calls.
- **Is the offset applied twice?** No. I traced the pair: after `ALMoveFrame(row, 0, 0)` the stored "ours" and "theirs" are both Dia's frame, so `ALAdjustFrame` starts from Dia's frame in both the fresh and the unchanged case.
- **Fix:** add a read-only helper to Core (`NSRect ALDiaFrame(NSView *)`: the stored "theirs" if the view still has "ours", else the current frame) and use it in place of `ALMoveFrame(row, 0, 0)`.

### R6. An out-of-range gap is not applied to the stack but is still used to move and narrow the row (low to medium; reading)

- **Where:** `SidebarMetrics.m:188-189, 209-210`.
- **What:** line 189 sets the custom spacing only if `-12 < gap < 20`. Lines 209-210 use `gap` regardless.
- **Scenario:** the second arranged view is not the 28 point toggle but something wider (a later Dia puts a label there, or the toggle grows). With a 70 point view, `gap` is -15: the spacing is left as Dia's, and a two-item row is narrowed to 15 points less than its contents need, so the stack compresses or clips them.
- **Fix:** return before touching anything when `gap` is out of range. Also see R12 on recognising the toggle.

### R7. Two headers understate what is read; rule 2's list of exceptions does not cover it (medium for the rule, reading)

- **Where:** `SidebarMetrics.m:25-26` says "Reads the text of the "New" row's label only". Line 144 reads `label.stringValue` of every tab title (a page's title) to measure it, and `LabelSetString` (228-234) inspects every string set on every `FeatheredTruncatingLabel` in the app. `PlainCommandBar.m:26` says "Reads the fonts of the row's text, nothing else". Lines 266-267 read each suggestion's attributed text (page titles and addresses from history) and write a re-fonted copy back; line 77-79 reads the suggestion table's row count and geometry; line 120 reads the placeholder.
- **What:** nothing is stored, logged or sent, so the spirit of rule 2 is kept. But `docs/PRINCIPLES.md` rule 2 names exactly two exceptions and says "never reads page content, history"; these are a third and fourth of the same narrow kind, and rule 7 requires the header to say what is touched.
- **Fix:** for SidebarMetrics, measure without holding the text: `[label.cell cellSizeForBounds:NSMakeRect(0, 0, CGFLOAT_MAX, NSHeight(frame))].width` or `label.intrinsicContentSize.width`. For PlainCommandBar the copy cannot be avoided; say so in the header ("reads and re-fonts the suggestion text in place; not stored, logged or sent") and add both to rule 2's wording or to `docs/NEEDS-FROM-OWNER.md` item 8.

### R8. Right-to-left: the header row is forced to the left edge (low to medium; reading for the missing check, suspected for Dia's behaviour)

- **Where:** `SidebarMetrics.m:187, 210`; `tweaks/SidebarNavButtons/SidebarNavButtons.m:184-192`.
- **What:** `rowLeft` is an absolute distance from the header's left edge, and the nav bar is always placed at the header's right end. Dia has `_shouldFlipTrafficLightsForRTL` on its theme frame (`research/04` line 307), so it does mirror the window buttons.
- **Scenario:** Dia in Arabic or Hebrew. The stack's first arranged view (the window buttons) is at the right. The row is moved to x = 13 and, when it holds two items, narrowed, so the buttons sit away from where the system expects them; the nav bar is placed over the window buttons' corner, and `leftLimit` (measured from the toggle's right edge) is meaningless.
- **Fix:** in both tweaks, return early (leaving Dia's layout, and hiding the nav bar) when `header.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft`.

### R9. `ALAdjustFrame` has none of the "derived from ours" protection that `ALInsetFrame` got after round 1 (low to medium; reading for the logic, suspected for the trigger)

- **Where:** `src/addon/core/Core.m:134-145`; callers `PlainCommandBar.m:153-154, 226, 234`, `SidebarMetrics.m:210`.
- **What:** only an exact match with the last rect written is recognised. Any other frame is shifted again.
- **Scenario:** `BarLayout` changes the input's height (`PlainCommandBar.m:189`). If the icon or text container has an autoresizing mask and Dia's `InputContainerView.layout` does not assign that child an absolute frame on that pass, AppKit resizes the child from our shifted frame; the next `ShiftInputParts` moves it another 2 or 4 points and narrows the text container by another 4. It would repeat at each height change.
- **`ALInsetFrame`'s own recognition (lines 108-116) is partial.** It catches a new size at the same origin. It does not catch a derived frame whose origin also changed, and its undo over-corrects if the earlier inset was clamped at zero (line 120-121). The cases in use (tab area, page pane, tab list scroll view) are safe: I checked that a fresh frame from Dia cannot share its origin with our previous one (for the scroll view the Dia grid steps are 47 points and our additions are 6, 14, 22, 30, 38, 46, so they never coincide).
- **Fix:** where the caller knows the absolute target, pass it (`PlainCommandBar` could set `x = Dia's x + shift` only when `NSMinX(frame)` equals Dia's known inset, as `CellLayout` line 234 already does for the highlight). Otherwise add the same same-origin test to `ALAdjustFrame`.

### R10. The panel height with suggestions is worked out from state that may be one step old (low to medium; suspected)

- **Where:** `PlainCommandBar.m:75-84`.
- **What:** the wanted height uses the table's current row count, and a `border` taken from the panel's and the holder's current sizes. Both are read in the middle of Dia assigning a new frame.
- **Scenarios:**
  1. If Dia sets the panel's frame before reloading the table, the height is for the old number of rows and stays so until the next `setFrame:`. The last rows are cut off or there is a blank band.
  2. Two `setFrame:` calls with no layout between them: `border = H2 - (H1 - 20)`. If the heights differ by 20 or less it passes the 0-40 test and the bar is that much too tall or short.
  3. More than 12 rows: falls back to the relative formula, which ignores the extra 10 points per row.
  4. `rectOfRow:` and `numberOfRows` call into Dia's data source and our `RowHeight` hook from inside Dia's `setFrame:`.
- **Fix:** take the border from something a height change cannot make stale (twice the holder's left margin, or the constant 20 that `CommandBarCenter` already uses as `kPanelMargin`). After `BarLayout`, if the table's needed height differs from the list's, re-send the panel's frame once.

### R11. Nav buttons: smaller points (low; reading unless marked)

- `SidebarNavButtons.m:165`: the early return for "not the sidebar's header" does nothing about a bar that already exists. If Dia ever re-parents the same header instance (suspected; `research/02` line 739 suggests the closed-sidebar stub is a separate instance), our three buttons stay visible in it and Dia's controls stay faded. Fix: on that path, hide the header's bar if it has one and call `FadeControlsUnder(…, NO)`.
- Lines 206-209: a control that only partly lies under the bar is fully transparent but still takes clicks in the part the bar does not cover, and stays reachable by keyboard and VoiceOver. A click on what looks like empty header then triggers Dia's button and cannot drag the window. Restoring always sets alpha 1, not the value Dia had. Fix: remember Dia's alpha when fading; consider fading only controls wholly under the bar.
- Line 95 and `Core.m:89`: `sendAction:to:nil` and the menu item act on the key window's tab, not on the window the button is in. A VoiceOver press on a background window's button navigates the front window. Fix: `[self.window.firstResponder ?: self.window tryToPerform:action with:self]` for Back and Forward.
- Line 146: only the key window's buttons are re-dimmed, so a second window shows stale states until it becomes key. Mouse-up performs the action even when the button is dimmed (harmless).
- Lines 150-153: the whole main menu is walked twice and the History menu re-validated every half second while events arrive. Cache the two items weakly.
- `navigateTabBack:` and `navigateTabForward:` are not in `kNeeds` (rule 4). If they go, the tweak reports "installed" and shows two dead buttons. Same point as round 1's rule-4 row.
- Header, lines 11-12: "one observer for window updates (to dim the buttons; at most twice a second)". The observer also re-arranges the header and re-fades Dia's controls after every event; only the dimming is rate-limited.

### R12. SidebarMetrics: smaller points (low; reading unless marked)

- Line 185: the second arranged view is taken to be the toggle without being recognised (rule: touch only what is positively recognised). Its 18 point icon is replaced and the gap is computed from its width. Fix: also require an `NSImageView` child whose image is a symbol, or an accessibility label containing "sidebar".
- Lines 196-200: for an 18 point image that is not a symbol, `imageWithSymbolConfiguration:` returns an image of the same size, so the "not a symbol" test (`probe.size.width < 8`) does not catch it. Nothing is changed, but two images are made on every header layout for ever. Fix: test `image.symbolConfiguration != nil` or `probe.size.width != image.size.width`.
- Suspected: if Dia sets the toggle's image again without a header layout (hover, open/closed state), the icon drops back to 18 until the next layout. If the image view is 18 points square with the default proportional-down scaling, the larger image is scaled back down and nothing changes.
- Line 35, `kHeaderRise = 2.5`, and line 109 (`+1.5`): half-point origins. Correct on a Retina display; on a 1x external display the window buttons, toggle and highlight edges land between pixels.
- Lines 89-94: while Dia animates the favourites area's height between two grid heights, the height matches neither grid, `added` is 0 and the scroll view snaps back to Dia's position for the length of the animation (suspected).
- Lines 53-62 (suspected): a tile Dia moves with `setFrameOrigin:` only (a drag reorder) keeps our 47 point height, is skipped as "not Dia's size", and sits on Dia's 47 point pitch among tiles on our 55 point pitch.
- Lines 70-95 (suspected): any third child of the tab list that Dia places at the bottom of the favourites area (a divider) is not moved and ends up under the taller tiles.
- Folder and group titles are not `TabContentView` titles, so they stay 13 point beside 14 point tab titles.

### R13. Hooks on the shared popover class search whole view trees on every call (low; reading)

- **Where:** `PlainCommandBar.m:41-45, 70`; `CommandBarCenter.m:31, 42-45, 78-80`.
- **What:** `setFrame:`, `setFrameOrigin:` and `layout` are hooked on the class every Dia popover uses. For a popover that is not the command bar, each call walks the popover's whole subtree and finds nothing. For the command bar, each `setFrame:` does that walk twice (once per tweak), plus `ALFindSubview(root, Window.ContentContainerView)` from the window's root, which is depth-first and may cross the entire sidebar (hundreds of tab views) before it reaches the page area.
- **The other broad hooks are fine.** `ARCUI.ShadowView` `layout`/`updateLayer`: two class lookups and one `isKindOfClass:` on the superview, then return; correct for the page card's shadow and every other shadow view. `FeatheredTruncatingLabel setStringValue:`: one class test and one string compare against "New"; the superview test runs only on a match; nil passes through untouched.
- **Fix:** keep a weak reference to the bar on the panel once found (check `isDescendantOf:` before trusting it), and cache the page area per window the same way.

### R14. Bottom row is moved below the bar on the assumption that something clips it (low; suspected)

- **Where:** `PlainCommandBar.m:186`.
- **What:** `SidebarAddress` checks `holder.layer.masksToBounds` before relying on clipping (line 306-307). This file does not. Since macOS 14 views do not clip by default. The bar is transient and the author measured it, so the sheet evidently clips on this macOS; nothing guards a version where it does not.
- **Also:** the row's buttons stay in the key-view loop, so Tab can move focus to a control that is out of sight.
- **Fix:** before moving the row, require an ancestor up to the sheet with `layer.masksToBounds` or `clipsToBounds`; otherwise leave the row in place and fade it.

### R15. SidebarAddress's "full-width block" test fails against our own inset frame (low; reading)

- **Where:** `tweaks/SidebarAddress/SidebarAddress.m:260-261`, with `275`.
- **What:** the test is `NSWidth(content.frame) != NSWidth(container.bounds)`. Since the 2 point side insets were added, our own frame is 4 points narrower. On any pass where Dia did not re-assign the tab area's frame, the function returns before updating the box's frame, `hidden`, text and `onScreen`. It also means `ALInsetFrame`'s "still our frame" branch is unreachable from this caller. Today Dia re-assigns the frame on every pass, so nothing shows.
- **The label and the inset call themselves are sound:** the label's frame is set to the same value on a stable pass (no write), the font is set once in `init`, and the 39/2/2 inset matches the header comment. The inline comment on line 108 ("the text itself starts 3 further in") is 2 for an `NSTextField` label.
- **Fix:** accept either Dia's width or ours: `width == W || (width == W - 2 * kSideInset && NSMinX(frame) == kSideInset)`.

### R16. A tweak that throws on every layout pass logs on every layout pass and keeps going (low; reading)

- **Where:** `Core.m:30-42` and every `@catch` in the reviewed files.
- **What:** `ALLog` is unbounded. A repeating exception (for example after a Dia update the requirement check cannot see) formats and logs a line per layout pass, per view, and in the dev build appends to the stderr file. The tweak continues to half-apply its work each pass.
- **Fix:** a per-tweak strike counter: after a few exceptions set a flag that makes the tweak's hooks call the original only (rule 5), and log once.

### R17. Header and inline comments that no longer match (low; reading)

- `SidebarMetrics.m:15-16`: "Only frames that still have Dia's exact sizes are touched" is true of tiles and highlights only; titles are recognised by font size and the header row by position in a stack. Lines 23-26 ("Touches") omit the toggle's image (replaced), the window buttons' inner stack spacing, and the two extra hooks (`setStringValue:` on every label, `viewDidMoveToWindow` on the window buttons). The "Reads" line is covered in R7.
- `SidebarNavButtons.m:11-12`: see R11, last point.
- `PlainCommandBar.m:20-21`: "one hairline view of our own inside the bar … which never takes clicks" reads as if both views ignore clicks; the divider is a plain `NSView` (line 199). Line 192: "The bar's rounded sheet is our grandparent" but the code takes `self.superview`. "Touches" omits the typing attributes (line 111-115).
- `CommandBarCenter.m:11-13`: does not say that it hooks every `ARCUI.ShadowView` and re-sends the frame of every popover that enters a view (line 125-128).
- `ArcLook.h:69-72`: says use `ALShiftTop` or `ALMoveFrame` on a view, not both. It should also say that `ALMoveFrame` and `ALAdjustFrame` share one record, which `SidebarMetrics.m:202-210` relies on.

---

## PRINCIPLES.md

| Rule | Finding |
|---|---|
| 2 (reads nothing about pages) | R7: tab titles are read to measure them; suggestion text is read and rewritten. Not stored, logged or sent, but outside the two named exceptions. |
| 4 (lists every class and method) | `navigateTabBack:`, `navigateTabForward:` (SidebarNavButtons) are not requirements. `BoostCommandBar.IconContainerView` and `TextContainerView` (`PlainCommandBar.m:153-154`) and `TabUI.TabDockItemView`-sized tiles are used without being listed; all degrade to "nothing happens". Menu titles cannot be listed. |
| 5 (falls back, never crashes) | Kept, except that there is no give-up path after repeated exceptions (R16) and R6 can leave the row narrower than its contents. |
| 6 (fade or move, never remove) | Kept. The bottom row is moved; the header controls are faded. Our own views are added to Dia's `holder`, `content` and header, as the box already is. |
| 7 (header says what it touches) | R17. |
| 1, 3, 8 | Kept. No network, no ivar writes (KVC is used only on `NSTextView`'s own `placeholderAttributedString`, guarded by `respondsToSelector:`), no code patching. |

---

## Suspected problems that turned out not to be problems

- **`ALMoveFrame` then `ALAdjustFrame` on the header row** does not apply the offset twice (traced in R5). The cost is the extra writes, not a wrong position.
- **Two tweaks hooking the same method** (`SidebarHeaderView layout`; the popover's `setFrame:`): `ALHook` chains correctly in either install order. For `setFrame:` both orders give the same top edge and width. The one difference: if CommandBarCenter is the outer hook, its bottom clamp (line 38) uses Dia's height before PlainCommandBar makes the rows taller, so in a short window the list can still run off the bottom.
- **Dia's grid heights against ours** (`RowsForDiaHeight`): 41, 88, 135, 182, 229, 276 against 47, 102, 157, 212, 267, 322. None coincide, so a grown favourites area is never mistaken for a fresh one.
- **12 point window buttons:** the 10-16 range accepts them, and spacing, row left edge and gap are all derived from the measured width.
- **Full screen:** if the three buttons are not in the inner stack, `ArrangeHeaderRow` returns before moving anything and Dia's frame stands. If the buttons' view is merely hidden, the stack collapses it and the toggle moves to the left edge.
- **Second window, incognito window:** all state is per view (associated objects) or in weak tables; nothing is keyed globally. Classes that differ in incognito simply do not match.
- **Light and dark:** our colours are resolved inside `layout` or `updateLayer`, where AppKit has set the view's appearance; the edge colour reads `holder.effectiveAppearance`. It is refreshed only on the next bar layout, which is fine for a transient bar.
- **Casts and signatures:** `RowHeight` is `CGFloat (*)(id, SEL, id, NSInteger)` against `d32@0:8@16q24`; `SetFrameOrigin` takes `NSPoint` against `{CGPoint=dd}16`; `LabelSetString` takes one object. All `(NSStackView *)`, `(NSTextField *)`, `(NSTableView *)`, `(NSImageView *)` casts follow an `isKindOfClass:` test. `CGPathCreateWithRoundedRect` is only reached with a box at least 24 points each way.
- **Leaks per pass:** none. Views of ours are created once per host view and held by association; the notification blocks are registered once at install.
- **`LabelSetString` and renaming inside `layout`/`updateLayer`:** setting "New Tab" passes back through the hook unchanged and is not repeated once the label holds it.
- **`ALTweakInstalled`, `ALSendMenuItem`:** correct as written. `ALTweakInstalled` allocates a string per call (once per pane layout); negligible.
- **A partly installed tweak** (`&&` chain of `ALHook` calls): cannot happen in practice, because every hooked class and selector in these files is in `kNeeds` and was checked first.

---

## Could not check from reading alone

1. Whether a frame, font or spacing write inside a layout hook dirties the parent's layout in Dia's windows. The cases to measure idle: R5's double write on the header row; `label.font` in `StyleTitles` and `NewCellUpdate` if Dia sets the 13 point font again in `layout` or `updateLayer` (`NewTabCellView` has a `titleFontSize` field); `inner.spacing` and the custom spacing if Dia sets its own each pass. A count of layout passes per second with the window idle, tweak on and off, settles all of them.
2. Whether Dia shortens a tab title for the close button or badge (R2), and whether the strip's rows match the 38 point test (R1).
3. The order of "size the panel", "add it to the window" and "reload the table" in Dia (R3, R10), and whether Dia writes the panel's frame from the one it reads back.
4. What layers `ARCUI.ShadowView` really has (R4a, R4b), and whether Dia animates their paths.
5. Whether Dia re-applies fonts to the command bar's text as you type (inline completion), which would show 13 or 15 point characters until the next layout; and whether `text.font = …` on that text view makes Dia re-run its suggestions.
6. Split view: whether there is one `Window.ContentContainerView` or one per pane. With one per pane the bar is centred over the first pane found, not over the page area.
7. Horizontal tabs, full screen and right-to-left were reasoned about, not seen.
8. Whether Dia sets an appearance on a themed or incognito sidebar. If it only paints the colours, `labelColor`-based icons and fills of ours follow the system setting, not the sidebar.
9. Behaviour on a 1x display (half-point offsets, the 0.5 point hairlines).

## Outcome (2026-12-27, after the review)

| Finding | What was done |
|---|---|
| R1 | Fixed for titles: they are restyled only inside the sidebar's tab list. Seen in the dev copy: the horizontal strip uses 12 point titles and other heights, so it was already left alone |
| R2 | Fixed: only a title Dia sized to its text is widened; one Dia cut short keeps Dia's right edge |
| R3, R10 | Fixed: the panel's height is worked out from the bar's own parts with a constant border, so setting the same frame twice changes nothing; the panel is re-sent on entering the window only if it is not yet in place |
| R4 | Fixed: shape and shadow outline handled separately, only for the command bar's panel, and skipped when already ours |
| R5 | Fixed: new read-only `ALDiaFrame`; one frame write per pass |
| R6 | Fixed: a gap outside the known range leaves the row as Dia has it |
| R7 | Documented: headers corrected, the two extra reads added to `docs/PRINCIPLES.md` rule 2 and to the owner's list (item 8). Measuring with AppKit's cell size was tried and cut short titles off, so the title's text is still used to measure |
| R8 | Fixed: both tweaks leave a right-to-left header as Dia has it. Not seen running |
| R11 | Partly: a button now brings its own window forward before sending Dia's action; header comment corrected. The rest accepted |
| R12 | Partly: the toggle is recognised by class; an image that is not a symbol is remembered and not tried again. The rest accepted |
| R14 | Fixed: the bottom row is moved only when the sheet clips |
| R17 | Header comments corrected in the four tweaks |
| R9, R13, R15, R16 | Accepted as they are; no effect seen |

Checked afterwards in the dev copy: header positions, tab titles (short and long), the command bar empty (64 high) and with six suggestions (378 high), ⌘T, split view. `tests/run.sh`: 60 passed, 0 failed.
