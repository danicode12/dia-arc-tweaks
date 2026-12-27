# Tweak review: SidebarAddress, CommandBarCenter, NewTabCommandBar, PageCard, SidebarDoubleClick, ALSendMenuItem, ALShiftTop

Date: 2026-12-27. Scope: the five tweak files under `tweaks/` and the two new helpers in `src/addon/core/Core.m`, checked against `docs/PRINCIPLES.md` and `src/addon/core/ArcLook.h`.

How it was done: everything read in full. Nothing was built, run or launched, and no file other than this report was changed. Facts about Dia come from the brief, and from `research/02-diatweaks-runtime-and-tweaks.md` and `research/04-dia-and-arc-recon.md` where cited.

Confidence labels: **reading** (follows directly from the code), **suspected** (the code has no guard, but whether it triggers depends on Dia behaviour I could not observe).

## Summary

No certain crash was found. The IMP casts, the `NSRect` argument convention, ARC handling and associated-object use are all correct (see "Checked and found sound"). The frame writes inside layout hooks converge in two passes on the layout described in the brief.

The real problems are in behaviour:

- **NewTabCommandBar** is the weakest file. Its pick is opened as if it were a link from another app, so it can leave the window, profile or incognito session it was typed in. Its "this bar is for a new tab" flag is one global that can be cleared or left set by unrelated events. It sends `delete:` to whatever has focus without checking that the bar has it.
- **SidebarAddress** can tuck the toolbar away in cases where the box does not show that page's address (split panes, address field not found, sidebar closed). The header says this cannot happen.
- **ALShiftTop** and **PageCard's `setFrame:`** both apply a relative change to whatever frame arrives. Both work only while Dia always assigns absolute frames. Any frame Dia derives from the current one is shifted or shrunk again, with no limit.

`SidebarDoubleClick.m` has no defects of its own.

---

## Findings, most severe first

### F1. A new-tab pick is opened as an external link, so it can leave the window, profile or incognito session (high, suspected)

- **Where:** `tweaks/NewTabCommandBar/NewTabCommandBar.m:67-70`.
- **What:** The chosen address goes to `-[AppDelegate application:openURLs:]`. That is Dia's entry point for links from other apps. Dia decides where such links go with its own routing (`Window.WindowExternalLinkRoutingController`, `BoostLinkRouting.ExternalLinkRule` with `pattern`, `scope`, `spaceID`; `research/04` line 400). The hook passes no window, profile or tab, so the bar's origin is lost.
- **Scenarios:**
  1. Incognito window (Dia has `newIncognitoWindow:`): press ⌘T, type an address. If Dia opens external links in a regular window, the address is loaded with the normal profile's cookies and written to normal history. This is a privacy leak, and security is the first priority in PRINCIPLES.
  2. A link-routing rule sends the host to another Space: the "new tab" appears in a different Space from the one the user is in.
  3. Two windows or two profiles: the tab opens wherever Dia sends external links, which may not be the window the bar was in.
  4. Addresses Dia refuses from outside apps (internal `dia://` or `chrome://` pages, `javascript:`): nothing opens, and the hook has already returned nil, so the pick is silently lost.
- **Also lost:** the `transition`, `fromAddressBar` and `typedWithHttpScheme` values, so Dia records a typed address as an external link (history ranking, and whatever Dia counts as "opened from another app").
- **Not confirmed:** which window and profile Dia picks. This needs a trial in a dev copy with an incognito window, a second window and a routing rule.
- **Fix:** if the trial shows any of the above, do not take over New Tab in that window (let Dia's own New Tab run), or create the tab in the originating browser as the reference project does (`research/02` line 376: new page from the source contents, original `load:` on the new page's controller). At minimum, never take over in an incognito window.

### F2. `delete:` is sent to whatever has focus, without checking that the command bar has it (high, reading for the missing guard; suspected for the trigger)

- **Where:** `NewTabCommandBar.m:38`.
- **What:** `[NSApp sendAction:@selector(delete:) to:nil from:nil]` runs whenever `ALSendMenuItem` returned YES. YES only means the menu action was sent, not that a bar opened and took focus.
- **Scenario:** the bar is already open and "Open Command Bar" closes it (⌘T pressed twice, or ⌘L then ⌘T), or the action is accepted but mounts nothing. Focus is then in the page or in a sidebar rename field. `delete:` removes the user's selected text in a web form or in that field. Deleting text in a page also breaks rule 2 (the tweak must not touch page content).
- **Fix:** after sending the menu item, take `NSApp.keyWindow.firstResponder`, require it to be an `NSTextView` that has a `kPanelClass` ancestor, and send `delete:` to that object directly. If the check fails, do not set `gForNewTab`; treat the open as failed and fall through to Dia's New Tab.

### F3. `gForNewTab` is one global flag with unreliable set and clear rules (high, mixed)

- **Where:** `NewTabCommandBar.m:25-27, 34-35, 51, 64-65, 82-89`.
- **F3a. Any popover of the shared class clears it (reading; confirmed by notes that the class is shared).** `PanelMovedToWindow` does not check that `self` is the command bar. `kPanelClass` also hosts floating chat (`research/02` line 348). Scenario: ⌘T opens the bar while a floating chat popover is closing, or the user closes one in another window. That popover leaves its window, the timer starts with the current generation, and 0.4 s later `gForNewTab` is NO while the new-tab bar is still open. The pick then loads in the current tab and replaces the page. Fix: remember the panel that mounted during `OpenBarForNewTab` (a weak reference, found with `ALFindSubview` on the key window) and ignore every other instance.
- **F3b. The flag stays set when no bar mounted (reading for the logic; suspected for the trigger).** Same triggers as F2. If the second "Open Command Bar" closes the bar, `gGeneration++` on line 35 cancels the reset that the closing bar had just scheduled, and nothing else clears the flag. The next address-bar load that does not pass through the "Open Command Bar" menu item then opens in a new tab. Examples: a click on the toolbar's address capsule, or an address typed in the new-tab page's own bar in a window made with ⌘N. Fix: set the flag only once the panel is confirmed to be in the window (as in F2).
- **F3c. Multiple windows (reading).** The flag is global and the `load:` hook does not check which tab or window is loading. With a new-tab bar open in window A, ⌘L in window B clears the flag (line 51), and A's pick then loads in A's current tab. In the other direction, an address-bar load in B while A's bar is open is taken as the new-tab pick. This only matters if Dia leaves the bar open when the window loses focus, which I could not confirm. Fix: keep the state per window (an associated object on the window, as the reference does) and act only when the loading controller belongs to that window.
- **F3d. The 0.4 s grace period (suspected).** If Dia takes longer than 0.4 s between removing the panel and calling `load:` (a stalled main thread, or an async step), the pick loads in the current tab. If the load never comes (the pick was a tab switch or a chat query), any address-bar load within 0.4 s is hijacked. The reference notes Dia dismisses and loads in the same run-loop turn (`Navigation.m`, comment in `DPEndBarNavigation`), so `dispatch_async` to the main queue is enough and removes both windows.

### F4. The toolbar is tucked away in cases where the box does not show that page's address (high, reading; one case suspected)

The header (`SidebarAddress.m:13-14`) says "there is always an address to look at". The code does not ensure it. The address is a security indicator, so this ranks above the layout issues.

- **F4a. Split panes (reading).** `refresh` takes the first `NavigationBar.TextView` found depth-first in the window (`SidebarAddress.m:118-121`) and keeps it for as long as it stays in the window (line 114). `ArrangePane` tucks every pane's toolbar (line 250). In a split, only one pane's address is shown, it is not necessarily the focused pane's, and the other pane's address is visible nowhere. The same applies to a Peek card if its pane is a `ContentPaneView` with a clipping holder. If Dia keeps background tabs' panes in the view tree, the cached field can also be a hidden tab's (suspected).
- **F4b. Field not found (reading).** If `source` is nil, the box shows "Search or Enter URL…" and the toolbar is still tucked, because `WindowHasBox` only tests `onScreen`.
- **F4c. Sidebar closed (reading for the weak test; suspected for the trigger).** `onScreen` is computed only inside the container's `layout` from its width and `header.hidden` (line 218). Dia has a hover-out sidebar (`FloatingSidebarContainerView`, `research/02` view tree). If closing the sidebar hides an ancestor, moves the container off screen or re-parents it without a layout pass, `onScreen` stays YES, `box.window` is still the window, and the toolbar stays tucked with no address on screen. From 1.61 the window buttons then sit over the place where the toolbar was.
- **Fix:** in `WindowHasBox`, also require `!box.isHiddenOrHasHiddenAncestor`, a non-empty `box.visibleRect`, and a non-nil `source`. In `ArrangePane`, tuck only the pane whose own toolbar contains the box's `source` (walk `source`'s superviews to the pane), and leave other panes' toolbars in place. Pick the source from the focused pane, not the first one found.

### F5. ALShiftTop shifts again whenever the frame it finds was derived from its own (medium, reading for the logic; suspected for the trigger)

- **Where:** `Core.m:94-108`, used at `SidebarAddress.m:222, 225, 255`.
- **What:** "ours" is recognised only by exact equality with the last rect written (line 101). Any other frame is taken as a fresh frame from Dia and shifted by `delta`.
- **Scenarios that shift twice:**
  1. Dia or AppKit resizes the view from its current frame: an autoresizing mask, `setFrameSize:`, or Swift's `view.frame.size.height = h`. During a window resize the pane would climb 42 pt per step, and the tab list would drop 41 pt per step, without limit.
  2. An animated frame change starts from the shifted frame, so the first frames of the animation are over-shifted (this one converges).
  3. A `setFrame:` override or hook on the same view alters the rect. The stored `want` then never equals `view.frame`, and every layout pass shifts again.
- **Fights Dia's layout:** each pass has two frame writes (Dia's, then ours). If any future Dia relays out the parent when the child's frame changes, this never settles. Nothing bounds it, and the requirements check cannot detect it.
- **Does not happen on 1.63.0 as described:** with absolute frames assigned in the parent's layout, a pass ends after one extra layout (the second call finds `frame == ours` and writes nothing). Restoring with delta 0 is correct.
- **Fix:** make the helper absolute. The caller passes the wanted top edge (`NSMaxY(header.frame) + 41` for the tab list; `-NSHeight(toolbar.frame)` for the pane; the plain top to restore) and the helper keeps the bottom edge. That is idempotent whoever set the frame, and needs no stored rects. Add a limit like the reference's (8 writes per view per run-loop turn, then leave Dia's frame alone and log), so a fight ends in Dia's layout (rule 5). If the relative form is kept, store `view.frame` as read back after the write, not `want`.

### F6. PageCard's `setFrame:` hook is not idempotent (medium, reading for the logic; suspected for the trigger)

- **Where:** `tweaks/PageCard/PageCard.m:18-26`.
- **What:** every `setFrame:` is pulled in by 5/10/5 pt, with no memory of what was already pulled in.
- **Scenario:** Dia writes a frame derived from the current one (`frame.size.width = w`, an offset, a drag of the split divider computed from `view.frame`, or AppKit autoresizing). The card shrinks by another 5 pt wide and 10 pt high on each such call. An animated change starts 5 pt off.
- **Also (reading):** if Dia calls `setFrameOrigin:` or `setFrameSize:` directly, the hook is bypassed and the extra margin disappears until the next `setFrame:`.
- **Fix:** remember Dia's requested rect and the rect written (associated objects, as ALShiftTop does). If the incoming rect equals the one written, pass it through unchanged. Better, compute the inset from the superview's bounds (absolute), as CommandBarCenter does.

### F7. Things Dia anchors to the toolbar are not handled when it is tucked away (medium, suspected; backed by `research/02` §2.8)

- **Where:** `SidebarAddress.m:240-256`.
- **What:** the toolbar is moved above a clipping holder, and nothing else is adjusted.
- **Scenarios:**
  1. A site asks for camera or microphone. Dia shows `WebsitePermissionRequestPopover` (an `NSPopover`) relative to the toolbar's site button, which is now clipped above the card. The prompt points at empty space or sits partly off the window. The reference project had to force the toolbar visible for exactly this ("Lesson for us" in §2.8).
  2. `commandBarCenter` off and `sidebarAddress` on (each tweak has its own switch, rule 7): Dia hangs the ⌘L bar off the address field, which is now above the card.
  3. Dia's Add menu and any other popover on a toolbar button behave the same way.
- **Fix:** hook `-[NSPopover showRelativeToRect:ofView:preferredEdge:]` for views inside a tucked toolbar and untuck that pane while the popover is open. Either do the same for the command bar or state in the header that the tweak needs `commandBarCenter`.

### F8. If Dia hides its own toolbar, the pane is still slid up (medium, suspected)

- **Where:** `SidebarAddress.m:250`.
- **What:** `tuck` requires the toolbar to exist at y = 0, but not that it is visible or that the page starts below it.
- **Scenario:** in some mode (full screen, a Peek, `show-toolbar-in-split-view-enabled` off) Dia sets the toolbar hidden or lets the page start at y = 0 while the toolbar keeps its 42 pt frame. The pane slides up 42 pt and the top of the page is cut off.
- **Fix:** also require `!toolbar.hidden`, `toolbar.alphaValue > 0`, and a sibling whose top edge equals `NSMaxY(toolbar.frame)`.

### F9. CommandBarCenter can catch the floating chat popover, and undoes a user's drag or resize (medium, suspected)

- **Where:** `tweaks/CommandBarCenter/CommandBarCenter.m:19-33`.
- **What:** the panel class is shared with floating chat, which is draggable and resizable (`DynamicPopoverViewController.isDraggable`, `isResizable`; `research/02` line 348, `research/04` line 262). The only test is "contains `BoostCommandBar.RootView`". The reference tells the two apart by `AssistantPanel.AssistantPanelHeaderView`, which suggests the bar class alone may not be enough.
- **Scenario:** if floating chat's composer is a `BoostCommandBar.RootView`, every `setFrame:` on the chat popover is forced to the centre at 765 pt, so it cannot be dragged or resized. For the command bar itself, a drag of its resize handle is silently undone.
- **Related (suspected):** `setFrameOrigin:` is not hooked. The reference hooks it on this class, and notes Dia re-sets the frame from the origin it reads back. If Dia moves the panel with `setFrameOrigin:`, the bar jumps back to Dia's anchor.
- **Fix:** also require that no `AssistantPanel.AssistantPanelHeaderView` is inside, and hook `setFrameOrigin:` with the same absolute x and y.

### F10. The centred bar can run off the bottom of a short window (low to medium, reading for the missing clamp)

- **Where:** `CommandBarCenter.m:28-31`.
- **What:** the top is fixed at 20% of the holder's height and Dia keeps the height it worked out for its own, higher, anchor. Nothing checks that `top + height` fits.
- **Scenario:** window 450 pt tall, bar grown to 400 pt with suggestions: top is 80, bottom is 480, and the last 30 pt of suggestions are outside the window.
- **Fix:** `top = MIN(top, MAX(0, height - NSHeight(frame)))` for the flipped case, and the mirror of it otherwise.

### F11. The fallback for a missing `application:openURLs:` comes too late (medium, reading)

- **Where:** `NewTabCommandBar.m:68`, and `kNeeds` on lines 91-96.
- **What:** the delegate method is a dependency that is not in `kNeeds` (rule 4), and it is only tested at pick time. By then New Tab has already been swallowed. If the test fails, the pick loads in the current tab and replaces the user's page. That is neither Dia's New Tab behaviour nor what was asked for (rule 5).
- **Fix:** test `[NSApp.delegate respondsToSelector:@selector(application:openURLs:)]` in `OpenBarForNewTab` before sending the menu item, and return NO if it fails so Dia's own New Tab runs.

### F12. ALSendMenuItem: YES does not mean the item did anything, and `enabled` can be stale (low, reading; effect suspected)

- **Where:** `Core.m:81-90`.
- **What:** `item.enabled` is whatever the last menu validation left. AppKit validates when a menu opens or a key equivalent is matched, not before this call. `sendAction:` returns YES whenever the target accepts the selector.
- **Scenario:** the last validation happened with a browser window in front. The user then clicks the sidebar "New" button or double-clicks in a state where Dia would disable "Open Command Bar". The action is sent anyway and the caller skips Dia's own behaviour, so the click does nothing. The reverse (stale NO) only causes a harmless fallback.
- **Fix:** call `[item.menu update]` before reading `enabled`. Callers that swallow Dia's behaviour should confirm the effect (the panel is in the window) and not rely on the return value. The header comment in `ArcLook.h:50-52` should say that YES means "sent".

### F13. Exceptions and partial failure in NewTabCommandBar (low, reading)

- **Where:** `NewTabCommandBar.m:58-61` and `47-56`.
- **What:** `NewButtonClick` calls `OpenBarForNewTab` with no `@try`, so an exception from the `delete:` action would leave the hook. In `Perform`, an exception after the bar opened is caught and then falls through to Dia's New Tab, giving both a bar marked "new tab" and a new tab.
- **Fix:** wrap `NewButtonClick` the same way as `Perform`. In both, record whether the bar was opened and return without calling the original if it was.

### F14. Returning nil from the `load:` hook (low, suspected)

- **Where:** `NewTabCommandBar.m:70`.
- **What:** the caller expects an `ArcNavigation`. The reference project also returns nil here, but only on its failure path. This tweak does it on every new-tab pick, so the hand trial has presumably exercised it on 1.63.0 without a crash. Nothing in `kNeeds` can detect a later Dia that uses the result (stores it in a collection, reads a Swift property, or waits on it), and the encoding would not change.
- **Also suspected:** `application:openURLs:` runs inside Dia's own `load:` call, while Dia is finishing the bar's dismissal. The reference recorded crashes from switching tabs inside Dia's own tab flows (`research/02` line 462). Dispatching the open to the next run-loop turn avoids the nesting.

### F15. Smaller points in SidebarAddress (low, reading)

- `SidebarAddress.m:210-216`: if Dia ever strips the container's subviews, the box stays associated but is never added back. The tab list is still pushed down 41 pt, leaving an empty gap. Fix: `if (box.superview != container) [container addSubview:box]`.
- `SidebarAddress.m:167-173`: Back, Forward and Copy URL are always enabled (the target is the box), and do nothing, with no feedback, if `navigateTabBack:`, `navigateTabForward:` or `copyCurrentURL:` are missing or do not apply. Fix: implement `validateMenuItem:` with `[NSApp targetForAction:to:from:]`.
- Each pane layout now runs Dia's pane layout twice at two heights (H, then H + 42), so the web view is resized twice per pass during a live window resize. This is a cost, not a fault. The absolute form in F5 does not remove it; hooking the pane's `setFrame:` would.

### F16. PageCard: smaller points (low, suspected)

- `PageCard.m:28-33`: the radius is lowered only after `layout`. The reference restyles in `updateLayer` and `viewDidMoveToWindow` as well, which suggests Dia sets the radius outside layout. If so, the corners go back to 12 after an appearance change or a pane transition, until the next layout.
- `PageCard.m:20`: if Dia sets the frame before the view has a superview, no inset is applied until the next `setFrame:`. CommandBarCenter handles this case with `viewDidMoveToSuperview`.
- In a split, every pane loses 5 pt on its right, so the gap between panes grows by 5 pt, and shadow, focus-border and platter views sized by Dia no longer match the card.

---

## PRINCIPLES.md

| Rule | Finding |
|---|---|
| 2 (appearance and window behaviour only; never reads tabs or history) | **NewTabCommandBar** hooks Dia's page-load call for every tab, reads the address being loaded, cancels the load and re-issues it through another entry point. The header says so truthfully, but this is navigation behaviour, not appearance, and F1 shows it can move a load between profiles. It needs an explicit owner decision or a rule change. **SidebarAddress** reads the current tab's address from Dia's own field. It is disclosed and display-only; the same decision applies. F2 can alter page content. |
| 4 (lists every class and method) | Not listed: `application:openURLs:` on the app delegate (NewTabCommandBar); `navigateTabBack:`, `navigateTabForward:`, `copyCurrentURL:` on `Window.PlatformWindowController` (SidebarAddress, lines 178-181); `Window.PlatformWindow`, compared by name at `CommandBarCenter.m:21`. If these change, the tweaks report "installed" and do nothing or do less. Menu titles ("Open Command Bar", "New Tab", "Refresh") cannot be expressed as requirements at all. |
| 5 (fall back to Dia's behaviour) | Broken by F11 (pick loads in the current tab), F12 (a swallowed click does nothing), F1.4 (pick lost), F4 (no address shown). The frame helpers have no give-up path (F5, F6). |
| 6 (fade or move, never remove) | Kept by all five. |
| 7 (header says what it touches) | **NewTabCommandBar:** does not mention the `delete:` action sent to the focused view, or that the pick is subject to Dia's external-link routing. **SidebarAddress:** does not mention that it adds its own view to Dia's sidebar container, that it sends three window-controller actions that are not menu items, or that it observes the address field's text storage and every window's update notification. The "always an address" claim is not true (F4). **PageCard:** the radius is changed on the frame view's subviews (the clip view), not on the frame view. **SidebarDoubleClick:** "main menu (read only)" is loose, since it triggers a menu item. **CommandBarCenter:** accurate, though the hooks sit on a class shared by all of Dia's popovers. |
| 1, 3, 8 | Kept. No network use, no writes to Swift internals; associated objects only. |

---

## Checked and found sound

- **IMP casts and calling conventions.** `setFrame:` is called as `void (*)(id, SEL, NSRect)`. On arm64 `NSRect` is four doubles passed in d0-d3 and the cast is right (also right on x86_64). The `load:` cast matches `@48@0:8@16@24q32B40B44`. No `objc_msgSend` variants are used.
- **ARC.** No weak reference is formed to an object that is being deallocated. The hooks take `self` at +0 and store nothing. The `load:` selector is not in a retained-return family, so the `id` result is handled correctly. The observer block holds the box weakly, and `dealloc` removes the observer.
- **Associated objects.** Static-address keys, retained `NSValue`s and the box; main thread only.
- **ALHook.** The original is stored before the replacement goes live. No two tweaks hook the same class and selector.
- **Re-entrancy.** `ArrangePane` writes the pane's frame inside the pane's own `layout`. That costs one more pass, in which `frame == ours` and nothing is written. `ArrangeSidebar` writes child frames inside the parent's layout, which is ordinary. `MovedToSuperview`'s `self.frame = self.frame` goes through the hook once. `OpenBarForNewTab` re-enters `Perform` through the menu item, and `gOpeningBar` handles it.
- **Exceptions.** Every hook body except `NewButtonClick` (F13), `MovedToSuperview` and PageCard's two (which call nothing that throws) is wrapped.
- **ALShiftTop restore.** With delta 0 it puts back Dia's last frame. The tweak's own Show/Hide Toolbar item relays out every pane in every window.
- **SidebarDoubleClick.** If the menu item is missing or disabled, Dia's handler runs. Its only risk is the shared F12.


---

## Outcome (added by the main session, 2026-12-27)

Checked in the dev copy after the fixes; `tests/run.sh` 60 passed, 0 failed.

| Finding | Outcome |
|---|---|
| F1 new tab through the outside-link entry | Tried: from an incognito window the new tab stays in that incognito window; with two windows it opens in the front one. Link-routing rules and Dia-internal addresses not tried. Stated as a known limit in the tweak's header |
| F2 `delete:` to whatever has focus | Fixed: sent only to the command bar's own text field, only if a floating bar opened |
| F3 one global flag | Fixed: the mark is per window, set only once a floating bar is confirmed open, cleared by ⌘L in that window. ⌘T on an open bar turns it into a new-tab bar. The 0.4 s grace is kept, tied to that window's own bar |
| F4 toolbar tucked without a matching address | Fixed: tucked only while the box has an address field to show; with split panes the focused pane's address is shown. Header reworded |
| F5 ALShiftTop | Fixed: a frame derived from our shifted one (same top edge, other size) is recognised and un-shifted first |
| F6 PageCard not idempotent | Fixed for a frame written back unchanged. A frame derived from ours with a new size is still inset again; not seen in use |
| F7 things hanging from toolbar buttons | Not fixed; stated in the header and in `docs/ARC-LIST.md`. "Show Toolbar" is the way out |
| F8 Dia hides its own toolbar | Fixed: no tuck if the toolbar is hidden |
| F9 chat in the same panel class | Tried: Dia's Chat opens in a side panel, not this panel, on 1.63.0. Hand-dragging the centred bar is a stated limit |
| F10 no bottom clamp | Fixed |
| F11 `application:openURLs:` not required | Fixed: checked before opening the bar; without it Dia's own New Tab runs |
| F12 stale `enabled` | Fixed: the menu is updated first. Callers that need the bar to have opened now check for it |
| F13 missing `@try` | Fixed |
| F14 nil from the load call | Accepted; stated in the header |
| F15 box not re-added | Fixed |
| F16 radius, splits | Accepted |
| Rule 2 | `docs/PRINCIPLES.md` now names the two exceptions; the owner is asked to confirm them (`docs/NEEDS-FROM-OWNER.md`, item 8) |
