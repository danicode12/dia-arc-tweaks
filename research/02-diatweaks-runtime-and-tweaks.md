# 02 — DiaTweaks: in-process runtime and Arc-relevant tweaks

Study of the unofficial DiaTweaks project (clone at `research/reference/DiaTweaks`, commit `d39c8c5`, dated 2026-12-27) to learn how in-process changes to Dia's native UI are made. Scope: `src/dylib`, `tweaks/`, `docs/`, and the tests that cover them. Install, signing and update tooling (`cli/`, `src/diapatch`, `install.sh`, `Makefile`) is covered by another report and is only mentioned where the runtime depends on it.

## How to read this report

- **Method.** The repo was read only. Nothing from it was built or run. The repo has no licence, so techniques are described in my own words and code is quoted only where an exact name matters.
- **Paths.** Relative to the DiaTweaks clone. `P/` or a bare folder name such as `CommandBar/` means `src/dylib/Patches/…`. Line numbers are for commit `d39c8c5`.
- **FACT / INFERENCE.** "Fact" means read directly in the source. "Inference" is my reading of what the code implies about Dia. Anything not confirmed is listed in "Not confirmed" at the end.
- **Tests are not evidence about Dia.** The repo's tests build stand-in classes with Dia's names and run the hooks on those. They record what the authors believe and pin regressions; they never run against real Dia.
- **Check against the installed Dia 1.63.0.** I searched the installed binaries (`/Applications/Dia.app/Contents/MacOS/Dia` and `ArcCore.framework`) for the names the code uses. That is a string search only: it shows a name still exists in 1.63.0, not that it still behaves the same. Results are in Part D §D.0.
- **Dia versions the source mentions.** 1.55.1 to 1.62. No source comment mentions 1.63.

## Summary of findings

1. **The add-on is a dylib whose constructor runs before Dia's `main`.** It reads a table of tweak descriptors from a Mach-O section, installs every available tweak's hooks whether the tweak is on or off, and keeps switches in a separate defaults domain, `com.diapatches`.
2. **Almost everything is Objective-C method swizzling on Dia's Swift `NSView` and controller subclasses**, found by mangled class name. There is no Swift function hooking. Four tweaks patch machine code in memory, located by ARM64 byte signatures.
3. **There is no Dia version gating.** A tweak is disabled when a class it lists is missing; a hook is skipped when its selector is missing. Changed argument types, changed Swift ivar layouts and changed behaviour are not detected, except by one tweak that reads Swift type metadata. The backstop is crash-loop detection.
4. **Dia already has `-[TabListView handleBackgroundDoubleClick:]`**, present in 1.63.0. That is the entry point for "double-click empty sidebar space" (Part C ii).
5. **Nothing in DiaTweaks moves the address field or puts the address in the sidebar.** The parts needed exist separately: hosting a custom view in the sidebar, making room under the sidebar header, hiding the toolbar without removing it, and reading a page's URL and title (Part C i).
6. **The floating command bar is Dia's own view, re-parented.** The only programmatic way DiaTweaks opens it is to send the action of the main-menu item titled "Open Command Bar".
7. **The runtime reaches well beyond UI.** It downloads and compiles source from GitHub, replaces Dia's Sparkle updater, interposes `sendto` and `posix_spawn`, and reads page content for some tweaks (Part A §5).

---

# Part A — The runtime framework

## A.1 Start-up, registration, live switching, storage

### Start-up (FACT)

- **Entry point.** One `__attribute__((constructor))` function, `DPInit` (`src/dylib/DiaPatches.m:9-37`). It runs when dyld loads the dylib.
- **Timing.** The dylib uses `__DATA,__interpose` sections (`P/OnePassword/OnePassword.m:26`, `P/SplitClientHello/Send.m:29`). INFERENCE: dyld honours interposing only for images loaded at launch, so the dylib is a launch-time dependency of the Dia executable and the constructor runs before Dia's `main` and before `NSApplication` exists. How it is linked in is the other report's subject.
- **Guards before doing anything** (`DiaPatches.m:10-19`):
  - Exits early in the helper tool process (`diapatch`), which loads the same dylib to write the manifest or build local tweaks.
  - Returns in Chromium child processes: process name starts with "Dia Helper", is `chrome_crashpad_handler`, or any argument starts with `--type=` or `--utility-sub-type=` (`SafeMode/SafeMode.m:55-63`).
  - Returns unless the main bundle identifier is `company.thebrowser.dia` (or `DIAPATCH_FORCE_INIT` is set).
  - Returns at safe-mode level 2.
- **Order of work in the constructor** (`DiaPatches.m:18-30`):
  1. `DPBeginLaunch` — crash bookkeeping (A.3).
  2. `DPMigrateSettings`.
  3. `DPLoadPatches` — read descriptors, compile and load local tweaks, apply class gates.
  4. `DPWatchSavedSettings` — listen for outside changes.
  5. `DPInstallPatches` — only when not in safe mode and not paused.
  6. `DPInstallSettings`, `DPInstallUpdates`, `DPInstallDevTools` — always (below level 2).
- **Work deferred to "after launch".** `DPOnLaunch` registers a block for `NSApplicationDidFinishLaunchingNotification` (`StdPatch/App.m:3-6`). Menus do not exist earlier (`StdPatch.h:238`), and some Swift classes cannot be looked up earlier: `_TtC3ADK18WebContentChromium` is marked "A Swift class: look it up after launch" (`StdPatch/Dia.h:125`).
- **Quit.** Dia posts no `NSApplicationWillTerminateNotification` on a normal quit, so quit work is also registered with `atexit` (`StdPatch/App.m:8-29`).

### Registration (FACT)

- A tweak is one C struct, `DPPatch` (`StdPatch/StdPatch.h:20-53`), declared with the `DP_PATCH(name)` macro (`StdPatch.h:98-103`).
- The macro stores a pointer to the struct in a custom Mach-O section, `__DATA,__dppatches`, and an ABI stamp (`DP_LOCAL_ABI`, `sizeof(DPPatch)`) in `__DATA,__dpabi`.
- At start-up `getsectiondata` reads the section (`StdPatch/Patch.m:211-216`). No central list exists; adding a file adds a tweak.
- Descriptor fields that matter for design:
  - `key` — the defaults key and identity.
  - `classes` — Dia class names the tweak needs (the gate).
  - `requires`, `disabledBy`, `coveredBy` — relations to other tweaks.
  - `relaunch` — takes effect only at next launch.
  - `installLate` — install after all others, so its hooks run outermost.
  - `install` — runs once at launch **whether or not the tweak is on** (`StdPatch.h:44`).
  - `apply` — runs on every switch change.
  - `relayout` — if there is no `apply`, a `progress` value eases 0↔1 and `relayout` runs each frame.
  - `hides` — predicate for the generic "hide this view" engine.
  - `verify` — returns nil if Dia's views match the switch, else a few words.
  - `ready` — returns a reason the tweak cannot turn on.
- **Install order is meaningful.** Hooks install in Settings order, and a later hook runs first; "the sidebar drag tweaks rely on it" (`Patch.m:327`). Window Material installs late because it copies a radius Window Corners sets (`Patch.m:329`).

### Hooks are installed even for tweaks that are off (FACT)

- `DPInstallPatches` calls `install` for every tweak that is not `unavailable` (`Patch.m:328-337`). Hook bodies check `patch.on` or `progress` and call through.
- There is no unhooking anywhere.
- A few expensive hooks are deferred until first switch-on, for example the app-wide `CALayer` hooks of Window Corners (`P/WindowCorners/WindowCorners.m:251-259`), and event monitors are added and removed with the switch (`DPSyncMonitor`, `StdPatch.h:85-93`).
- Consequence (INFERENCE): a tweak that is off can still crash Dia if Dia changes a hooked method's signature, because the replacement still runs.

### Live switching (FACT)

- `DPSetPatch` (`Patch.m:132-142`) saves the bool, sets `on`, then either calls `apply`, or starts the ease timer, or sets `progress` directly.
- The ease is a 120 Hz `NSTimer` in common run-loop modes, critically damped, about 0.5 s; each distinct `relayout` function runs once per frame while any tweak using it is moving (`Patch.m:54-101`).
- After switching on, `ready` is tried up to three times; on failure the tweak is switched off, the saved value is cleared and an alert is shown (`Patch.m:112-130`).
- Changes made outside the process (the CLI) arrive as a Darwin notification named `<domain>.changed`, which re-reads every switch (`Patch.m:301-325`).
- `DPPatchesDidChange` (an `NSNotification`) is posted inside the process after changes (`Patch.m:16`).

### Storage (FACT)

| What | Where |
|---|---|
| Switches, choices, numeric settings | `NSUserDefaults` suite `com.diapatches` (`StdPatch.h:64-67`), overridable with `DIATWEAKS_DOMAIN`. Not Dia's own domain. |
| Switch value | Bool under the tweak's `key`; absent means `defaultOn` (`Patch.m:177-180`) |
| Pause | Empty file `paused` beside the dylib (`SafeMode.m:24, 46-53, 127`) |
| Crash state | `safe-mode.plist` beside the dylib (`SafeMode.m:126`) |
| Local tweaks | `~/Library/Application Support/DiaPatches/local/`, state in `…/DiaPatches/local-state.json`, build cache in `~/Library/Caches/DiaPatches/local/` (`Local/Local.m:21-29`) |
| Leftover-state keys | e.g. `launchFlagsApplied`, `commandBarSpares`, `adoptedOptionalTweaks`, `diaFeed`, `tweaksStartOff`, `devTools`, `localTweaks`, `autoUpdateDia`, `autoUpdateTweaks` |

## A.2 The toolbox

### A.2.1 Objective-C method swizzling — the main technique

- **Where.** `StdPatch/Hook.m` (162 lines). API: `DPHook(className, selector, replacement)`, `DPCallOriginal(...)`, `DPIsHooked`, `DPDiaIMP` (`StdPatch.h:148-160`).
- **How (FACT).**
  - Looks the class up by name; if the instance method does not exist it logs "can't hook … Dia may have renamed it" and does nothing (`Hook.m:81-85`).
  - Adds the replacement to the named class with `class_addMethod`, falling back to `method_setImplementation` (`Hook.m:69`). An inherited method therefore gets an override on the subclass only; the superclass is untouched.
  - Records `(class, selector, replacement) → original IMP` in a fixed table of 1,024 records with a 4,096-slot hash index. Writers take a lock; readers are lock-free (`Hook.m:5-12`).
  - `DPCallOriginal` finds the original for the receiver's class by walking up the class chain. One replacement function can therefore be installed on many classes.
  - A thread-local frame stack handles the case where a subclass and its superclass are both hooked with the same function and the subclass calls `super` (`Hook.m:99-116`).
  - Hooking the same replacement twice on a class chain is refused (`Hook.m:47, 53`).
- **Made safe by.** Skip on missing selector; `.classes` gate; `DPIsHooked` lets `verify` check a hook is in place; nothing is ever unhooked, so there is no removal race.
- **How it fails.**
  - Missing class or selector: silent no-op plus a log line. The tweak looks on but does nothing unless `verify` or `ready` reports it.
  - Same selector, different argument or return types: not detected. The replacement is called with the wrong types.
  - Original not found for a receiver: deliberate `abort()` (`Hook.m:96, 112`).
  - Table full: logged, hook skipped (`Hook.m:55-58`).
- **Breadth.** Many hooks are on AppKit base classes for the whole app, for example `NSMenu addItem:`, `NSTableView reloadData`, `NSPopover showRelativeToRect:ofView:preferredEdge:`, `NSWindow orderFront:`, `NSApplication sendEvent:`, `NSUserDefaults objectForKey:`, `CALayer addAnimation:forKey:`, `NSStackView layoutSubtreeIfNeeded`, `NSLayoutConstraint setConstant:`.

### A.2.2 Swift function hooking — not used

- FACT: there is no inline hooking, trampoline or Swift symbol interposing anywhere in `src/dylib` or `tweaks/`. No Swift mangled function symbol (`$s…`) is referenced.
- Swift code is reached only through these routes:
  1. Objective-C-visible methods of Swift classes (mostly `NSView`/`NSViewController` overrides and `@objc` actions), by swizzling.
  2. Stored properties by ivar name: `class_getInstanceVariable` plus offset (`DPIvar`, `StdPatch/Views.m:204-207`), then raw reads and writes.
  3. `safeSwiftValueForKey:` (A.2.5).
  4. Swift `Mirror` reflection from the dylib's own Swift file, as a fallback when (3) returns nothing (`Commands/GroupTabs/Selection.swift:33-40`).
  5. Calling a Swift closure stored in an ivar by hand, with the Swift calling convention and `swift_retain`/`swift_release` from `dlsym` (`P/ShowAddressField/ShowAddressField.m:7-20`, `P/CompactTabRows/CompactTabRows.m:42-61`).
  6. Reading Swift type metadata to check an enum's layout before writing it (`P/CommandBar/HideTabSwift.m:36-45`; also `P/DiaChatModel/NativeModels.m`).
  7. `swift_unknownObjectWeakLoadStrong` from `dlsym` to load weak references (`P/CommandBar/CommandBar.m:571`, `P/PinnedTabCloseButton/PinnedTabs.m:4-10`).
- C functions are interposed with dyld's `__interpose` section: `posix_spawn` and `sendto`.

### A.2.3 In-memory code patching

- **Where.** Four tweaks:
  - Narrower Sidebar (`tweaks/NarrowerSidebar/NarrowerSidebar.m`).
  - Open Sidebar Instantly (`tweaks/OpenSidebarInstantly/OpenSidebarInstantly.m`).
  - Exclude Sites from AI History Search (`P/AIHistorySearch/AIHistorySearch.m`).
  - Skip Account (`P/SkipAccount/Code.m`, `Startup.m`).
- **How addresses are found (FACT).** By byte signature, never by symbol and never from a per-version table.
  - Find the first loaded image of type `MH_EXECUTE`, take its `__TEXT,__text` section, and scan it as 32-bit ARM64 instruction words.
  - Signatures are arrays of `{value, mask}`; branch targets and frame offsets are masked out (`AIHistorySearch.m:17-60`, `SkipAccount/Code.m:7-11`).
  - The match must be unique (or exactly the expected count); otherwise the tweak marks itself `unavailable`, switches off and logs.
  - One tweak tries a hinted offset window first, then the whole section (`OpenSidebarInstantly.m:65-71`).
  - The Skip Account signature is commented "Dia 1.55.1–1.59.0 arm64" (`SkipAccount/Startup.m:3`).
- **How the write is done.** `mach_vm_protect` to read/write with `VM_PROT_COPY`, write, `sys_icache_invalidate`, protect back to read/execute, roll back if re-protecting fails; the old word is compared first (`NarrowerSidebar.m:41-55`, `SkipAccount/Code.m:43-54`).
- **How it fails.** No match means the tweak is cleanly off. A unique but wrong match would corrupt unrelated code; only the signature length and uniqueness test guard against that. ARM64 only.
- **Fragility.** Very high. Two of the four say "May need an update after some Dia releases" in their own descriptions.
- INFERENCE: making `__TEXT` writable needs the process to allow it (code-signing and hardened-runtime state). That depends on how the app is re-signed, which is the other report's subject.

### A.2.4 View-hierarchy walking

- **Where.** `StdPatch/Views.m`.
- **Functions.** `DPFindView` (depth-first with a predicate), `DPFindViews` / `DPFindAllViews` (all views of a class across windows), `DPSubview` (direct child of a class), `DPIsKind`.
- **Class lookup.** By name through a 256-slot cache. Misses are remembered until another image loads, because "looking a missing Swift name up walks Swift's metadata, slow enough to stall layout" (`Views.m:25-27`). Dotted names (`Module.Class`) are matched against `_TtC…` names (`Views.m:8-23`).
- **Identifying views without a class.** Accessibility label (`DPHasLabel`), tooltip, control action selector, child structure, and geometry (edges within 0.5 pt).
- **Tab helpers.** Tab state from `viewModel` → `stateSubject` → `currentValue` (`Views.m:225-227`); a tab's context menu obtained by synthesising a right-click and calling `menuForEvent:` (`Views.m:218-223`).
- **Developer aids** (`DevTools/DevTools.m`, enabled by defaults key `devTools`): copy the front window's view tree with classes, frames and labels; dump all windows; list a class's methods; hit-test a point; driven by distributed notifications `com.diapatches.dev.*`. `DevTools/LayoutLoops.m` traces views that lay out repeatedly when `DIAPATCH_LAYOUT_LOOPS=1`.
- **How it fails.** A renamed class or an inserted wrapper view makes lookups return nothing; tweaks then do nothing.

### A.2.5 `safeSwiftValueForKey:` — an Apple-private method, not Dia's

- FACT: `DPSwiftValue` calls `-safeSwiftValueForKey:` on any object that responds, inside `@try` (`StdPatch/Views.m:209-216`). A large share of the model reads depend on it (tab state, tab IDs, space IDs, the front browser of a window).
- FACT (my check): the string `safeSwiftValueForKey` does not occur in Dia 1.63.0's main binary, `ArcCore`, or its bundled dylibs. On this Mac (macOS 26.6.2) `NSObject` responds to it once Foundation, AppKit and SwiftUI are loaded.
- Conclusion: it is a private macOS method on `NSObject`, not something Dia provides. Which system framework supplies it, and since which macOS version, is not confirmed.
- Risk for us: it is private API tied to the macOS version, not the Dia version. DiaTweaks' Swift `Mirror` fallback exists only in one file.

### A.2.6 NSView / CALayer mutation

- **Frames.** Changed inside hooks on `layout`, `setFrame:`, `setFrameSize:`, `setFrameOrigin:`, `viewWillLayout`, `viewDidLayout`.
- **"Dia's value / our value" pair.** Each changed value is stored on the view as an associated pair (`DPOverride`, `DPDiaValue`, `Views.m:372-382`). Later passes can tell "Dia set a new value" from "this is still ours", and switching off restores exactly.
- **Layout-loop guard.** `DPMayAdjust` allows 8 adjustments per view per run-loop turn, then yields to Dia for that turn and retries 0.1 s later. Reason given: "if Dia keeps restoring it, the two loop until AppKit aborts Dia" (`StdPatch.h:175-176`, `Views.m:179-202`).
- **Animation control.** `DPWithoutAnimation` wraps work in a `CATransaction` with actions disabled (`StdPatch.h:57-62`).
- **Generic hide engine** (`StdPatch/Hide.m`, `HideHosts.m`).
  - "Hide hosts" (toolbar, sidebar header, sidebar footer, new tab page, plus the sidebar and tab-strip controllers) have `layout` hooked.
  - Each pass tests descendants against every tweak's `hides` predicate, with per-view caching of hits and misses.
  - A matching view gets `setHidden:`, `isHidden` and `viewDidMoveToWindow` hooked on its class, so Dia's later `setHidden:NO` becomes `YES`.
  - Before the window is visible, `isHidden` answers NO to callers whose return address is inside `/Dia.app/` (uses `__builtin_return_address` and `dladdr`, `Hide.m:121-128`), because Dia only hides views that report visible.
- **Layers.** Corner radii, masked corners, shape-layer paths, shadows; some through private Core Animation API (`CABackdropLayer`, `CAFilter`, `setCornerRadii:`, `CAMeshTransform`).
- **How it fails.** Frame fights (bounded by the guard), views that reappear, or visible glitches when Dia's padding constants change.

### A.2.7 Notifications, KVO, events, menus

- **Notifications.** Only AppKit notifications are observed (window key/update/full-screen/close, `NSMenuWillSendActionNotification`, text change). FACT: no Dia-defined notification name appears anywhere in `src/dylib` or `tweaks/`.
- **KVO.** Two uses: a layer's `cornerRadius` (`P/WindowCorners/WindowCorners.m:152`), and `ArcWebContents` keys `selectedText`, `isLoading`, `url`, `title`, `favicon` (`P/NativePeek/NativePeek.m:696-700`). Little Dia does not use KVO and polls once a second instead (`P/LittleDia/Bar.m:250, 314-323`). Whether KVO on `ArcWebContents` fires reliably is not confirmed.
- **Events.** `NSEvent` local monitors for keys and mouse; a few hooks on `-[NSApplication sendEvent:]` and `nextEventMatchingMask:…`. Comment: "Dia dispatches shortcuts ahead of menus" (`P/TurnOffAI/TurnOffAI.m:181`).
- **Menus.** Items are found by English title in `NSApp.mainMenu`; their action is sent with `-[NSApp sendAction:to:from:]`, or the item is re-targeted (`StdPatch/App.m:40-68`). Dia's closure-backed menu items are class `_TtC5ARCUI16CallbackMenuItem`.
- **Launch flags and extensions.** `-[ArcBrowserApplicationConfiguration init:argv:…]` is hooked to add, drop and merge Chromium flags and `--load-extension=` folders (`StdPatch/Extensions.m:56-90`).
- **AppleScript model.** `NSApp.delegate` → `appleScriptWindows` → tabs, read by KVC; used for tab URL, title, focus and close.

### A.2.8 SwiftUI hosting views — not used

- FACT: there is no reference to `NSHostingView`, SwiftUI or `_TtGC7SwiftUI…` in `src/dylib` or `tweaks/`.
- INFERENCE: every part of Dia's chrome DiaTweaks touches (sidebar, toolbar, command bar, page container, window frame, settings) is AppKit: Swift subclasses of `NSView`, `NSViewController`, `NSCollectionView`, `NSTableView`. That is why swizzling works throughout. I did not check whether other Dia surfaces use SwiftUI.

## A.3 Detecting that Dia changed, and switching off

| Mechanism | What it catches | Where |
|---|---|---|
| `.classes` gate | A named class is gone → tweak `unavailable`, shown as such in Settings; dependants too | `Patch.m:266-291` |
| `DPHook` selector check | A selector is gone → that hook skipped, logged | `Hook.m:81-85` |
| Ivar lookup by name | An ivar is gone → that read or write skipped | `Views.m:204-207` and each caller |
| `instancesRespondToSelector:` in `verify` | Selector-level gating before use | `tweaks/MouseBackForward/MouseBackForward.m` |
| Signature uniqueness | Machine-code site moved or changed → tweak off | A.2.3 |
| Swift metadata check | Enum case counts or field types changed → tweak off | `P/CommandBar/HideTabSwift.m:36-45`, `HideTab.m:241-247` |
| `ready` | Preconditions at switch-on and at launch; failure switches the tweak off with an alert | `Patch.m:112-130, 333-335` |
| `verify` | Compares Dia's live views with the switch, using `DPFindViews` rather than the tweak's own hooks | Run by the test harness only (`Test/Test.m:37-49`) |
| `DPMayAdjust` | Layout fights | `Views.m:179-202` |
| Crash-loop detection | Everything else | `SafeMode/SafeMode.m` |

Points to note:

- **No version gating (FACT).** No code compares Dia's version. The only read of `CFBundleShortVersionString` is for the test report (`Test/Test.m:20`). Version differences are handled by structural probes, for example "does the 1.60 Peek class exist" (`Views.m:288-291`).
- **`verify` does not run in normal use (FACT).** It runs only in test mode (`DIAPATCH_TEST`), where Dia is driven through all-off, all-on, each-alone and pairwise combinations (`Test/Scenarios.m`, `CONTRIBUTING.md:44`). In daily use a silently dead hook is not reported.
- **Crash-loop detection (FACT, `SafeMode.m:122-151`).**
  - State is keyed to the dylib's own build UUID, so a new DiaTweaks build starts clean. It is not keyed to Dia's version.
  - Each launch writes `launching = YES`, a timestamp and the pid.
  - If the previous launch never cleared `launching`, it counts as a crash when there is no timestamp, or when a Dia crash report (`.ips` in `~/Library/Logs/DiagnosticReports`, modified after that launch, containing that pid) exists (`SafeMode.m:79-96`).
  - `launching` is cleared after 180 s alive, or at quit. The comment explains the length: "patches often crash only on a first resize or new tab" (`SafeMode.m:5-6`).
  - At 2 counted crashes: first, local tweaks alone are turned off; next time, level 1; then level 2.
  - Level 1: no tweak hooks are installed, but the Settings pane, updater and dev tools still load. Level 2: the constructor returns immediately. One clean launch at level 2 steps down to 1.
  - Crashes while paused are not counted.
- **Pause.** A `paused` file makes every tweak read as off and skips hook installation at launch.
- **Gaps (INFERENCE).** A hang, a broken layout, or a hook that silently stopped working never trips anything. A crash later than 180 s after launch is not attributed. A Dia update that breaks a tweak is only noticed if it crashes Dia twice within 180 s of launch.

## A.4 Compile-on-launch "local tweaks"

### How it works (FACT)

- **Folder.** `~/Library/Application Support/DiaPatches/local/`. Accepted items: `.m` file, folder of `.m`/`.h`, `.patch`/`.diff`, `.zip`/`.diatweak`, prebuilt `.dylib` (`Local/Local.m:133-176`, `docs/local-tweaks.md`).
- **When.** Inside the constructor, during `DPLoadPatches` → `DPLocalLoad` (`Patch.m:215`, `Local.m:450-471`). Compilation therefore blocks Dia's launch when a source changed.
- **Headers.** The dylib carries its own headers in a `__TEXT,__dp_headers` section and unpacks them to the cache, so a local tweak compiles against the installed version (`Local/Build.m:43-76`).
- **Toolchain.** `clang` and the SDK from the selected Xcode or Command Line Tools, else `xcrun`; overridable with `DIAPATCH_CLANG` (`Build.m:82-113`).
- **Compile.** `clang -arch arm64 -fobjc-arc -O2 -dynamiclib -undefined dynamic_lookup …` run through `NSTask` (`Build.m:115-177`, `Local.m:94-109`). A precompiled header is built when two or more tweaks compile.
- **Cache.** Output is `bin/<id>-<hash>.dylib`; the hash covers the host dylib's header digest, a revision number, and each source file's path, mtime and size (`Local.m:216-242`). Unchanged sources reuse the cached dylib.
- **Load.** The quarantine attribute is removed, then `dlopen(RTLD_NOW | RTLD_LOCAL)` (`Local.m:326-342`). The ABI stamp is checked after loading; then the tweak's `__dppatches` entries are read.
- **Prebuilt dylibs.** Checked for Mach-O 64-bit arm64, copied to the cache, ad-hoc signed with `/usr/bin/codesign --force --sign -`, quarantine removed (`Local.m:244-267`).
- **Archives.** Unpacked with `/usr/bin/tar`; path components `..` and absolute paths are refused, and symlinks are handled because "tar refuses to write through a symlink but still unpacks one" (`Local/Extract.m:13-15, 228, 242`).
- **Limits and checks.** At most 64 local tweaks; a key that collides with a built-in one is dropped; dangling or circular `requires` links are dropped (`Local.m:404-448, 473-502`).
- **Switches.** Master switch `localTweaks` (default on when the folder has content). Local tweaks do not load when paused, at safe-mode level 1 or higher, or after the crash counter turned them off (`Local.m:31-35`).

### Optional tweaks from the network (FACT)

- A catalogue is fetched from `https://raw.githubusercontent.com/JaceThings/DiaTweaks/main/tweaks/index.json` (overridable with `DIAPATCH_CATALOG_URL`), then each listed `.m`/`.h` file from the same place (`Local/Catalog.m:3-9, 138-162, 208-233`).
- Entries are validated for shape and path safety only (`Catalog.m:64-107`). There is no signature or hash check on the downloaded source.
- **Automatic install.** If a tweak the user had on was moved out of the built-in set (keys listed at `Catalog.m:308-311`), the constructor queues `DPLocalAdopt`, which downloads, builds and enables it with no prompt (`DiaPatches.m:23-24`, `Catalog.m:327-359`).

### Security implications (INFERENCE, from the facts above)

- **Persistence and code execution inside the browser for anything that can write to the user's folder.** Any process running as the user can drop a `.m` or `.dylib` into the local folder (or replace a cached dylib in `~/Library/Caches/DiaPatches/local/bin/`). At next launch it runs inside Dia's main process with access to every tab, cookie store and session. No prompt, no signature, no allow-list.
- **The constructor of a loaded dylib runs before any check.** The ABI stamp is read after `dlopen`, so a hostile prebuilt dylib has already executed.
- **Cache poisoning.** The cache key uses mtime and size, not content. A replaced cached dylib whose record still matches is loaded without recompiling.
- **Quarantine is stripped on purpose** for compiled and prebuilt dylibs.
- **Environment variables steer the build** (`DIAPATCH_CLANG`, `DIAPATCH_HOME`, `DIAPATCH_CATALOG_URL`, `DEVELOPER_DIR`). Anything that controls Dia's environment controls what gets compiled and with which compiler.
- **Supply chain.** The catalogue path means whoever controls the `main` branch of that GitHub repo can deliver source that is compiled and loaded into the browser, in one case automatically.
- **The safe-mode backstop does not help against malice.** It reacts to crashes only.
- For our own tool: if we want user-editable tweaks at all, the safer shapes are data-only configuration, or code that is signed and verified before load. Compiling from a user-writable folder at launch should be treated as equivalent to "any local malware owns the browser".

## A.5 Network, user data and Chromium internals touched by the runtime

Not an exhaustive audit: I read the framework fully and grepped the patches; the password-manager, passkey and agent-transport tweaks were only skimmed.

### Network (FACT)

| What | Where | Notes |
|---|---|---|
| Update checks and downloads for both Dia and DiaTweaks | `Updates/Updates.m` | Done by spawning `…/DiaPatches/bin/diapatch`. Automatic check 3 s after launch unless both levels are off; the default level is "install" (`Updates.m:54-57`), applied at quit (`:375-385`). |
| Dia's Sparkle updater neutralised | `Updates.m:421-424` | Hooks `SPUUpdater` `startUpdater:`, `checkForUpdates`, `checkForUpdatesInBackground`, and forces `automaticallyChecksForUpdates` to NO. Dia's feed URL is saved to defaults key `diaFeed`. |
| Optional-tweak catalogue and source files | `Local/Catalog.m` | See A.4. |
| Settings preview media | `Settings/Preview.m:8, 85` | From `raw.githubusercontent.com/wiki/JaceThings/DiaTweaks/previews/`. |
| TLS ClientHello splitting | `P/SplitClientHello/` | Interposes `sendto`; adds `--enable-features=NetworkServiceInProcess2`, which runs Dia's network service inside the browser process, outside its sandbox (the tweak's own description says so). Experimental, off by default. |
| DNS block list for AI hosts | `P/TurnOffAI/TurnOffAI.m:195-203` | `--host-resolver-rules` mapping six `*.diabrowser.engineering` hosts to `~NOTFOUND`. |

### Processes and IPC (FACT)

- `posix_spawn` is interposed process-wide; a spawn of `1Password-BrowserSupport` is redirected to `diapatch` (`P/OnePassword/OnePassword.m:13-28`).
- `-[NSTask launchAndReturnError:]` is hooked and Unix sockets are used to relay native-messaging hosts (`P/AgentTransport/`).
- Passkey and iCloud Passwords tweaks start "the original Dia that DiaTweaks keeps" briefly (their own descriptions, `P/Passkeys/Passkeys.m:137`, `P/ICloudPasswords/ICloudPasswords.m:172`); Passkeys loads a bundled extension (`P/Passkeys/extension/`).
- `NSTask` runs `clang`, `xcrun`, `codesign`, `tar` for local tweaks.

### User data (FACT)

- **Tabs.** URLs and titles of open tabs through the AppleScript model and `ArcWebContents` (`url`, `title`).
- **History-derived suggestions.** `-[ArcBrowser autocomplete:cursorPosition:preventInlineAutocomplete:startFresh:keyword:error:completion:]` is hooked and results filtered (`P/HideHistorySuggestions/HideHistorySuggestions.m:41-48`). The result object has KVC keys `perProviderMatches`, `combinedMatches`; matches have `providerType`, `matchType`, `hasTabMatch`.
- **Page content.** Native Peek hooks `ArcWebContents` methods `executeJavascript:completion:`, `executeJavascript:reason:completion:`, `selectedText`, `captureViewport:`, `captureFullPage:`, `captureRegion:completion:`, `accessibilityTreeForTreeId:`, and `-[ArcBrowserContextPageContentExtraction getExtractedContentForWebContents:completion:]` (`P/NativePeek/NativePeek.m:849-883`), to point Dia's chat at a different page.
- **Tab titles and URLs to an on-device model.** Tidy Tabs sends them to Apple's FoundationModels on the Mac (`P/TidyTabs/Model.swift`).
- **Account state.** Skip Account answers YES for Dia defaults key `hasPresentedOnboardingIntro` by hooking `NSUserDefaults` app-wide, reads `hasUserAuthenticated`, and patches start-up code (`P/SkipAccount/SkipAccount.m:7-13, 34-36`).
- **Cookies, saved passwords, history database.** I found no direct access to these in the grep. Not exhaustively audited.

### Chromium bridge classes used (FACT)

`ArcBrowser`, `ArcBrowserContext`, `ArcBrowserApplicationConfiguration`, `ArcBrowserContextPageContentExtraction`, `ArcWebContents`, `ArcWebContentsConfiguration`, `ArcWebContentsNavigationController`, `ArcWebContentsMediaSession`, `ArcTabGroupProperties`, and Chromium's own `RenderWidgetHostViewCocoa`, `WebContentsViewCocoa`, `WebContentsHostView`. These are plain Objective-C names (in `ArcCore.framework`), which makes them the most stable-looking part of the surface. Selectors are listed in Part D.

---

# Part B — How the Arc-relevant tweaks are implemented

Part B is in three sections, each with its own names list:

- **B1** — Command bar family (Open New Tabs in Command Bar, Scroll Page Behind, Shadow, Blur/Darken, Hide New Tab Until Opened, Open the Bar Instantly, Compact Command Bar), plus New Tab Next to Current and Zoom on Double-Click.
- **B2** — Hide Toolbar and its options, Always Show Address Field, Edge-to-Edge / Square Corners, Window Corners, Drag Window from Page, Window Material, Hide Window Controls.
- **B3** — Sidebar tweaks (Compact Tab Rows, Compact Sidebar Header, Collapse Pinned Tabs, Narrower Sidebar, Window Controls in Sidebar, Translucent Sidebar, Sidebar Grain), Little Dia, Turn Off AI and the hide-AI-button tweaks.

### Quick reference

| Tweak | Key | Main Dia objects | Technique | Fragility | Approx. size |
|---|---|---|---|---|---|
| Open New Tabs in Command Bar | `commandBar` | DynamicPopover `RootView`, `NewTabPageContentView`, `AssistantPanelRootView`, `ArcWebContentsNavigationController` | Re-parent Dia's panel into own overlay view; menu action "Open Command Bar"; redirect the bar's navigation into a new page | High | ~2,150 lines |
| Scroll Page Behind / Shadow / Blur / Darken | `commandBarInteractive`, `commandBarShadow`, `commandBarBlur`, `commandBarDarken` | Overlay only; page card found by layer shape | Event forwarding; `NSShadow`; private `CABackdropLayer` | Low to medium | ~15–110 lines each |
| Hide New Tab Until Opened | `commandBarHideTab` | `TabListCollectionViewLayout`, `TabBackgroundView`, `TabShapeView` | Layout-attribute rewriting; raw Swift enum writes behind a metadata check | Very high (experimental) | ~1,130 lines |
| Open the Bar Instantly | `commandBarSpare` | "New Tab" menu item | Pre-creates a hidden tab on a timer | High (experimental) | ~380 lines |
| Hide Toolbar (+ options) | `hideToolbar` | `ContentPaneView`, `NavigationBarView`, `BookmarkBarView`, `SidebarCornerView` | After pane layout: alpha 0, no hit-testing, lifted above the pane, page shifted up. Never hidden or removed | Medium | ~1,560 lines |
| Always Show Address Field | `showAddressField` | `AssistantBarView`, `ViewHoverTracker` | Forces hover ivars; calls a Swift closure by hand | High | 147 lines |
| Edge-to-Edge Web Pages | `edgeToEdge` | `ContentContainerView`, `FlippedView`, `PaneFrameView` | Enlarges the frame Dia sets; writes Swift ivar `cornerRadius` | High (1.61/1.62 branches) | ~1,220 lines with Square Corners |
| Compact Tab Rows | `compactTabRows` | `TabListCollectionViewLayout`, `TabListView`, `TabShapeView` | Rewrites cached layout attributes; raw ivars; hand-called closure | High | ~495 lines |
| Compact Sidebar Header | `compactSidebarHeader` | `SidebarContainerViewController`, `SidebarHeaderView` | Rewrites rects in `setFrame:` | Medium-high | ~212 lines |
| Collapse Pinned Tabs | `collapsePinned` | `CollectionView`, layout, `TabListView` | Own header view inside the collection view; attribute shifting | High | ~503 lines |
| Narrower Sidebar | `narrowerSidebar` | Main executable code | Byte-signature code patch (190 → 164) | Very high | 95 lines |
| Window Controls in Sidebar | `windowControlsInSidebar` | `WindowStandardButtons`, `SidebarCornerView`, `NavigationBarViewController` | Forces hidden state; shifts toolbar leading group | Medium-high | ~300 lines |
| Translucent Sidebar / Window Material | `translucentSidebar`, `windowMaterial` | `PlatformWindowThemeFrame`, `WindowBackgroundOverlayTintView` | Hides fills, retunes or inserts effect views | Medium-high | 17 + 292 lines |
| Sidebar Grain | `sidebarGrain` | `SidebarContainerViewController` | Own subview at the back of the sidebar, re-framed in `viewDidLayout` | Low-medium (hosting) | ~1,200 lines |
| Little Dia | `littleDia` | `PlatformPopupWindow`, `PopupNavigationBarView`, `AssistantBarTitleView`, `ArcWebContents` | Helper extension creates a popup; own bar built in Dia's popup toolbar | Medium (page API), high (window claiming) | ~3,000 lines |
| Turn Off AI | `turnOffAI` | Many views; `NSMenu`, `NSTableView` | Resolver-rule launch flag; hide engine; title matching | Medium (fails soft) | ~620 lines |
| Hide-AI-button tweaks | `hideChatButton` etc. | One class or label each | `.hides` predicate only | Low | 15–25 lines each |
| Window Corners | `windowCorners` | `PlatformWindow` and seven view classes | Private `-[NSWindow _setCornerRadius:]`; app-wide `CALayer` hooks | High (against macOS) | 389 lines |
| Drag Window from Page | `dragWindowFromPage` | `WebContentsHostView` | Event monitor only | Low | 83 lines |

Two corrections were applied to the sections below after cross-checking:

- `safeSwiftValueForKey:` is Apple-private, not Dia's (A.2.5).
- Little Dia polls, but Native Peek registers KVO on `ArcWebContents` (A.2.7).

Notes for reading B1–B3:

- "This slice" means the set of files that section covers.
- Where a section says a name was not checked against Dia 1.63.0, the check was done afterwards and is in Part D §D.0.
- Section numbers inside B1, B2 and B3 restart in each.

## B1 — Command bar family, New Tab Next to Current, Zoom on Double-Click

Paths are relative to `src/dylib/` in the DiaTweaks clone (commit d39c8c5) unless they start with `tests/`. `CB.m` = `Patches/CommandBar/CommandBar.m`. Class macros (`DPDia…`) resolve to the names in `StdPatch/Dia.h`; the resolved names are in the catalogue at the end.

Everything under "Facts" was read in the source. Nothing was run. "Inference" items are my reading of intent or of Dia's behaviour and are not confirmed against Dia 1.63.0.

---

### 0. The key answer: how the floating command bar is opened, owned, shown and dismissed

#### Facts

**Dia has two command-bar surfaces, and DiaTweaks never constructs one itself. It always makes Dia build one, then re-parents Dia's view.**

1. **New-tab-page bar.** When Dia makes a new tab it mounts `NewTabPage.NewTabPageContentView` inside the tab's `_TtC11ContentPane15ContentPaneView`. Somewhere inside that page is `_TtC20AssistantPanelUIBase22AssistantPanelRootView` (the "panel"), which contains `_TtC15BoostCommandBar8RootView` (the bar), which contains the input/text/suggestions/toolbar views.
2. **⌘L popover bar.** Dia's "Open Command Bar" action mounts `_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView` (the "popover") into the main window's view tree. It is found by searching from `window.contentView.superview` (the theme frame), so it is a view in the same window, not a child window (`CB.m:183`). The same popover class also hosts floating chat; the code tells them apart by looking for `_TtC14AssistantPanel24AssistantPanelHeaderView` inside (`StdPatch/Views.m:135-138`). The popover also contains an `AssistantPanelRootView`.

**Triggers DiaTweaks uses to make Dia open a bar (three, all indirect):**

| Trigger | Code | What it does |
|---|---|---|
| Send the main-menu item titled **"Open Command Bar"** | `CB.m:1163-1167`: finds the item by title in `NSApp.mainMenu`, then `[NSApp sendAction:address.action to:address.target from:address]` | Dia mounts the ⌘L popover synchronously. The real action selector is never named in the source; it is read off the menu item at run time. |
| Send the main-menu item titled **"New Tab"** | `Patches/CommandBar/CommandBarSpareMaker.m:59-69`, same `sendAction:to:from:` pattern | Dia creates a new tab and mounts its new tab page. |
| Let Dia's own key event / click through | `CB.m:1187-1237` (local key monitor returns the event), `CB.m:1107-1120` (button / double-click hooks call original) | Same as the user doing it. |

There is no direct call to a Dia command-bar controller method anywhere in scope. The menu item is the only programmatic entry point used.

**How DiaTweaks notices that a bar exists** — `viewDidMoveToWindow` swizzles:
- on the popover class (`CB.m:1281-1290`, installed `CB.m:1519`)
- on the new tab page class (`CB.m:1336-1382`, installed `CB.m:1527`)

**How it is presented ("lifting", `DPLiftBar`, `CB.m:833-869`):**
- Creates its own `DPCommandBarOverlay` (an `NSView` subclass, flipped, declared in `Patches/CommandBar/CommandBarOverlay.h:5-20`) sized to `window.contentView.bounds`, autoresizing, added as the topmost subview of `window.contentView`.
- Finds Dia's `AssistantPanelRootView` inside the page/popover, remembers its original superview in an associated object, and moves the panel into the overlay with `addSubview:`.
- Un-hides any hidden `_TtC5ARCUI10ShadowView` children of the panel and remembers them to re-hide later.
- Hides the source page (`page.hidden = YES`) and marks ancestors of class `ContentPaneView` `needsLayout`.
- Positions the panel with `frameForPanelSize:` (`CB.m:358-374`): Spotlight-like (fraction of window height from top, default 0.3), window centre or page-card centre, clamped 12 pt inside the content view.
- Installs a per-overlay `NSEvent` local monitor (keys + mouse) and `NSTextDidChangeNotification` / `NSTextStorageDidProcessEditingNotification` observers on the bar's `NSTextView`.

So the floating bar is **an overlay view inside the main window's content view holding Dia's real panel view**. It is not a child window or `NSPanel`. A verify check exists specifically because the bar must stay inside `contentView` or hover highlighting of suggestions breaks (`CB.m:1477`).

**Two operating modes:**

- **"In place" (`overlay.inPlace`) — the main ⌘T path** (`DPTryOpeningInPlace`, `CB.m:1162-1185`). On ⌘T the code swallows the key event, sends "Open Command Bar" instead (so no tab is created), and lifts the ⌘L popover's panel. To make the chosen result open in a **new** tab rather than the current one, it swizzles `ArcWebContentsNavigationController -load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:` (`Patches/CommandBar/Navigation.m:52-53`). When that fires with `fromAddressBar == YES` on the current tab's controller, the hook builds a fresh page from the source web contents (`DPMakeTabPage`, defined in `Patches/NativePeek/NativePeek.m:224`), calls the original load on the **new page's** navigation controller, then hands the page to the browser delegate with `browser:didCreateNewWebContents:isActive:` (`Navigation.m:17, 19-43`). If anything is missing it beeps and returns nil rather than navigating the current tab (`Navigation.m:38-40`).
  - In-place is skipped when: New Tab Next to Current is on, the source page is in a split, there is no browser delegate responding to the create selector, a Peek card is visible, a side panel has focus, or a spare exists (`Navigation.m:45-61`, `CB.m:1219-1220`).
- **"Over a new tab" — fallback path.** Dia really creates the tab. When its new tab page mounts, `DPPresentCommandBar` (`CB.m:921-969`) lifts the page's panel, records `openedTab` and `returnTab`, then calls `-focus:` on the previous tab's AppleScript object so the old page shows again behind the bar (`DPGoBack`, `CB.m:773-803`). If the user cancels, the bar's tab is closed with `-close:` on its AppleScript object (`Patches/CommandBar/Tabs.m:115, 131-135`). A 1-second repeating timer plus hooks watch for the tab "being taken" (URL changed, text emptied after submit, or chat started) and then dismiss the overlay and focus the new tab (`CB.m:620-674, 971-977`).

**Dismissal (`DPDismiss`, `CB.m:493-514`; `DPCancelCommandBar`, `CB.m:527-547`):**
- Panel is put back into its original superview; overlay removed; shade removed; shadows re-hidden; page un-hidden.
- For the ⌘L popover, cancel is done by sending `cancelOperation:` to the bar's `NSTextView` via `doCommandBySelector:` (`CB.m:185, 535`). That is how Dia is told to close its own popover.
- Dia removing the popover itself is detected because `viewDidMoveToWindow` fires again on a popover that already has an overlay (`CB.m:1283-1284`).
- Escape, the "Close Tab" shortcut, a click on the overlay background (`mouseDown:` on the overlay, `CB.m:401`) and ⌘T again all cancel.

**Reading and setting the typed text:**
- The input is found as the first `NSTextView` descendant of the lifted panel (`DPBarText`, `CB.m:166-174`), cached per overlay.
- Read: `text.string`.
- Write: `-insertText:replacementRange:` over the whole range, then `selectAll:` or `selectedRange` (`CB.m:951-952, 1181-1182`; `CommandBarSpare.m:148, 196`). The comment at `CB.m:723` notes Dia sometimes resets the field by editing text storage directly without posting `NSTextDidChangeNotification`, which is why text storage is observed too.
- Focus: `[window makeFirstResponder:textView]` (`CB.m:176-179`).

**Reading the current tab / URL** — through Dia's AppleScript model objects, by KVC, never through Chromium directly in this slice:
- `NSApp.delegate` → `appleScriptWindows` (array). Each has `windowId` (matched against `NSWindow.identifier`), `activeTab`, `appleScriptTabs`, `appleScriptProfiles` (one per space/profile, each with `appleScriptTabs`). Each tab has `tabId`, `URL`, and responds to `focus:` and `close:` (`Tabs.m:25-135`, `Tabs.h:3-6`).
- A new scripted tab can be created with `newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:` on the script window, class `DiaAppleScriptTab`, key `appleScriptTabs` (`Patches/NewTabNextToCurrent/NewTabNextToCurrent.m:190-208`).
- The code never sets a URL into the bar and never reads the page address from the toolbar in this slice.

**Sidebar double-click is already hooked.** Dia's `_TtC7TabList11TabListView` has an ObjC-visible method `handleBackgroundDoubleClick:` taking a gesture recogniser (the code calls `locationInView:` on it, `CommandBarOverlay.h:24-31`). DiaTweaks swizzles it in three places (`CB.m:1117-1120, 1523`; `AutoPip.m:39-42, 53`; `Patches/CollapsePinned/CollapsePinned.m:484`). In the Command Bar tweak the hook calls `DPClickedNewTab`, which only short-circuits when a spare or blank tab can be shown; otherwise it lets Dia's original run, which opens a new tab, which then gets the bar lifted over it.

#### Inferences
- Dia's stock behaviour for a double-click on empty sidebar space is "new tab" (the hook is grouped with the New Tab button hooks and both go through `DPClickedNewTab`). So with "Open New Tabs in Command Bar" on, sidebar double-click already ends in the floating bar, by the slower over-a-new-tab path, not the in-place path. Not confirmed on 1.63.0.
- For our own tool the shortest route to "double-click empty sidebar → floating bar" is: swizzle `-[TabListView handleBackgroundDoubleClick:]`, do not call original, and send the "Open Command Bar" menu item's action. Whether the popover then appears where we want depends on the toolbar being hidden; `CB.m:1287` shows DiaTweaks only lifts the ⌘L popover when the toolbar is not showing or it triggered the open itself.
- The code comment at `CB.m:1217, 1228, 1236` implies that when Dia's toolbar is visible, ⌘L focuses the toolbar's address field rather than showing a popover. Unconfirmed beyond the code's branching.

---

### 1. Open New Tabs in Command Bar

| | |
|---|---|
| Patch | `DPCommandBar`, key `commandBar`, default off, `CB.m:1647-1664` |
| Choice | `commandBarPosition` = `macos` (default) / `window` / `page` |
| Setting | `commandBarHeight` 0–0.5, default 0.3 |
| Other defaults keys | `commandBarSpares`, `commandBarOpenTabs` (arrays of tab IDs left over, cleaned at next launch, `CommandBarSpare.m:8-9`) |
| `.classes` gate | `ContentPaneView`, `NewTabPageContentView`, `AssistantPanelRootView`, `SuggestionsView` (`CB.m:1655`) |
| Size | `CommandBar.m` 1734 lines; with Tabs/Navigation/Swap/TabLayout/AutoPip about 2150 |

**Hooks installed (`CB.m:1503-1537`, all ObjC swizzles via `DPHook`):**

| Dia class | Selector | Purpose |
|---|---|---|
| DynamicPopover RootView | `viewDidMoveToWindow` | Lift ⌘L bar, or dismiss when Dia removes it |
| DynamicPopover RootView | `hitTest:` | Clicks inside the lifted bar's rect return the popover so Dia does not treat them as outside clicks (`CB.m:1269-1279`) |
| DynamicPopover RootView | `layoutSubtreeIfNeeded` | Run Dia's queued opening layout without animation (`CB.m:1292-1302`, installed lazily `CB.m:1401`) |
| `NewTabCellView` | `mouseDown:` | Sidebar New Tab button |
| `TabSurfaceButton` | `mouseDown:` | "+" in the top tab strip (only when its superview is `TabStripContainerView`) |
| `TabListView` | `handleBackgroundDoubleClick:` | Sidebar empty-space double-click |
| `TabListView` | `viewDidMoveToWindow` | Detect sidebar/top-tabs layout switch |
| `TabStripContainerView` | `viewDidMoveToWindow` | Same |
| `ContentPaneView` | `viewDidMoveToWindow` | Track active tab, splits, watch bar tab |
| `NewTabPageContentView` | `viewDidMoveToWindow` | Present bar over new tab |
| `AssistantPanelRootView` | `setFrame:` | Re-place the panel whenever Dia resizes it; strip position/bounds animations (`CB.m:1007-1019`) |
| `SuggestionsView` | `invalidateIntrinsicContentSize` | Refit panel height to suggestions |
| `AssistantCapabilitiesToolbarItemView` | `mouseDown:` | Replace the "add tabs" button with typing "@" when the bar is not over its own tab (`CB.m:1065-1071`) |
| `TabContentView` | `closeButtonClicked` | Timestamp a close so the replacement tab is not treated as a new tab |
| `AttachmentCollectionView` (if present) | `viewDidMoveToWindow`, `removeFromSuperview`, `setHidden:` | Refit for pasted attachments |
| `ResponseCommandGroupView` and **`NSStackView`** (AppKit) | `layoutSubtreeIfNeeded` | Skip layout of off-window controls during in-place open (`CB.m:1384-1406`) |
| `ArcWebContentsNavigationController` | `load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:` | Redirect in-place submission to a new tab (`Navigation.m`) |
| `ArcWebContentsMediaSession` | `requestPictureInPicture:`, `exitPictureInPicture:error:` | Hold auto-PiP for 0.6 s so the tab round-trip does not trigger it (`AutoPip.m`) |

**Other mechanisms:**
- App-wide `NSEvent` local key-down monitor, added only while the tweak is on (`CB.m:1394-1408`). Shortcuts are matched against the live menu items titled "New Tab", "Open Command Bar", "Close Tab" (so user-rebound shortcuts work), with a physical-key fallback for non-Latin layouts (`CB.m:63-73`).
- `NSMenuWillSendActionNotification` observer reading `userInfo[@"MenuItem"].title` with prefixes "New Tab", "Close Tab", "Close Other Tabs", "New Group" (`CB.m:1490-1501`).
- `NSWindowWillCloseNotification` cleanup.
- Raw Swift ivar reads on the bar's objects to detect "a chat started" (`CB.m:559-617`): bar `viewModel` → weak existential `delegate` (loaded with `swift_unknownObjectWeakLoadStrong` looked up by `dlsym`) → that controller's `supertabSessionID` (16 bytes) and its `delegate` → `pendingCliaCommandBarResult` (16 bytes), `isTornDown` (BOOL), `viewModel.cliaOnboardingViewModel`.
- Raw Swift ivar **writes** to restyle the ⌘L bar like the new-tab bar: `font` on `TextContainerView`, first `double` of `layoutConfiguration` on the bar `RootView` (`CB.m:805-820`).
- Class-name string checks not in Dia.h: `"WebContentsHostView"` (`CB.m:774`), `"RenderWidgetHostViewCocoa"` (`CB.m:790`), substring `"ExtensionSidePanel"` (`CB.m:1129`), substrings `"TabSidebar"`, `"TabStrip"`, `"TabDockItemView"` (`CommandBarTabLayout.m:10, 36`), `"_TtC5ARCUI15HoverableButton"` (`CB.m:691`).
- Peek card selectors called by name if present: `closing`, `toolbar`, `host` (`CB.m:1148`, `CommandBarSpare.m:159`). These are on DiaTweaks' own `DPPeekCard`, not Dia.

**Safety measures:**
- `.classes` gate; `DPHook` logs and skips a missing selector.
- Ivar reads are bounds-checked against `class_getInstanceSize` (`CB.m:559-565`), and every ivar/KVC miss degrades to "not detected".
- `verify` (`CB.m:1460-1483`) checks the overlay is in `contentView`, the panel is in the overlay, shadow state, blank pages hidden, and the bar is not left over a foreign tab.
- Deliberate bail-outs to Dia's own page for tabs with history, split views, new groups, closing last tab (`CB.m:933-938, 1353-1370`).
- Key replay is guarded so "a bar Dia never shows cannot loop" (`CommandBarSwap.m:73-79`); catch-up times out at 800 ms.
- Failed in-place submit beeps instead of navigating the wrong tab.

**How it fails:**
- If "Open Command Bar" is renamed or localised, in-place opening silently falls back to the new-tab path. If "New Tab" is renamed, shortcut matching and spares stop. All menu matching is by English title.
- If the popover or panel class is renamed, nothing lifts; Dia behaves as stock (and `.classes` marks the tweak unavailable for the four gated classes only; the popover class is **not** in the gate).
- If `load:initiatorOrigin:…` changes signature, the hook is not installed, `DPBeginBarNavigation` returns NO and the tweak uses the slower path.
- The ivar writes at `CB.m:805-820` have no layout verification. If `layoutConfiguration`'s first field stops being the top inset, a wrong double is overwritten. This is the riskiest line in the file.
- Comments record three crash classes found the hard way: returning to a split mid-switch (`CB.m:933`), calling `DPGoBack` inline during Dia's tab switch (`CB.m:963`), returning to a closing tab (`CB.m:1353`), closing a tab Dia is still activating (`CommandBarSpare.m:218`).

**Fragility: high.** The feature is a state machine racing Dia's own tab lifecycle with timers (50 ms polls, 150/200/300/600/800 ms delays, 1 s watch timer). The test file for it is larger than the source (`tests/command-bar-lifecycle.m`, 2044 lines) and cites issues #598, #606, #618, #619, #622, #623, #628, #685, #791.

**Version comments:**
- `tests/command-bar-lifecycle.m:1766`: "#685: Dia 1.60+ Chat submits from the lifted command bar without clearing text or setting tab.URL." This is why the Swift ivar probing in `DPChatStarted` exists.
- `tests/command-bar-lifecycle.m:1678`: "#598: Hide New Tab Logo matches Dia 1.58's logo view".
- No Dia version numbers appear in the CommandBar source files themselves.

### 2. Scroll Page Behind

- `DPCommandBarInteractive`, key `commandBarInteractive`, default **on**, requires `commandBar` (`CB.m:1712-1723`).
- No hooks. The overlay's own `scrollWheel:` (`CB.m:403-410`) sets a `passingThrough` flag so its `hitTest:` returns nil, hit-tests `contentView` at the event location, and forwards `scrollWheel:` to whatever is underneath. Clicks are not forwarded: `mouseDown:` cancels the bar, `rightMouseDown:` is swallowed.
- `DPContinueMomentum` (`CB.m:1153-1160`) dequeues one pending momentum scroll event either side of the synchronous open so an in-flight scroll does not stall.
- Fragility: low. ~15 lines. Fails harmlessly (no scroll).

### 3. Shadow Behind Bar

- `DPCommandBarShadow`, key `commandBarShadow`, default on; setting `commandBarShadowIntensity` 0–0.8, default 0.3 (`CB.m:1697-1710`).
- Sets `panel.shadow` to an `NSShadow` (black, blur 32) on Dia's panel view while lifted; cleared on dismiss (`CB.m:301-309, 507`). Separately un-hides Dia's own hidden `ARCUI.ShadowView` children (`CB.m:849-855`).
- Verified in `DPVerifyCommandBar`. Fragility: low. ~15 lines.

### 4. Blur Page Behind / Darken Page Behind

- `DPCommandBarBlur`, key `commandBarBlur`, default on; settings `commandBarBlurRadius` 0–60 (default 4), `commandBarBlurWindow` bool (`CB.m:1666-1680`).
- `DPCommandBarDarken`, key `commandBarDarken`, default on; setting `commandBarDarkness` 0–0.8 (default 0.24) (`CB.m:1682-1695`).
- Technique: a click-through `NSView` (`hitTest:` returns nil) carrying layers is added as a subview of the **page card**. The card is found by walking up from the visible `ContentPaneView` to the first ancestor whose layer has a corner radius, masked corners and `masksToBounds` (`DPCardIn`, `CB.m:203-208`). Blur uses private Core Animation classes `CABackdropLayer` and `CAFilter` (`+filterWithType:` with `gaussianBlur`, KVC keys `inputRadius`, `inputNormalizeEdges`), per the comment "the only blur that reaches GPU-composited web content" (`CB.m:234-249`). Darken is a plain black layer with alpha. "Blur Sidebar Too" puts a second blur view under the panel across the whole overlay (`CB.m:278-284`).
- Shade is not shown when the tab behind is a "blank" (`CB.m:326-343`).
- Safety: returns nil and skips if the private classes are missing. No Dia hooks of its own.
- Fragility: medium-low. Depends on private QuartzCore classes (Apple, not Dia) and on the card-detection heuristic. ~110 lines.

### 5. Hide New Tab Until Opened

| | |
|---|---|
| Patch | `DPCommandBarHideTab`, key `commandBarHideTab`, **experimental**, default off, requires `commandBar` (`HideTab.m:264-278`) |
| `.classes` gate | `TabListView.CollectionView`, `TabListCollectionViewLayout`, `TabStripContainerView`, `TabView`, `TabContentView`, `TabBackgroundView`, `NewTabCellView`, `TabSurfaceButton` |
| Size | 12 files, about 1130 lines |

Applies to the over-a-new-tab path: while the bar is open the new tab's row must not appear, and the New Tab button is drawn selected instead.

**Hooks:**
- `TabListCollectionViewLayout`: `layoutAttributesForItemAtIndexPath:`, `layoutAttributesForElementsInRect:`, `collectionViewContentSize`, `initialLayoutAttributesForAppearingItemAtIndexPath:`, `finalLayoutAttributesForDisappearingItemAtIndexPath:` (`HideTabLayout.m:120-126`), `prepareLayout` (`HideTabParked.m:59`). Rows for hidden tabs get zero height, hidden, alpha 0; rows below shift up. Before a new tab is expected the whole list's frames are snapshotted ("frozen") so nothing jumps.
- Row identity: the collection view's `dataSource` has an ivar `_impl` responding to `itemIdentifierForIndexPath:` (an `NSDiffableDataSource` shape). The identifier's `description` is parsed for `".tab("` followed by a UUID, and for `"SectionID.pinned"` (`HideTabRows.m:3-13, 55`).
- Top tab strip: `TabStripContainerView -layout`, `TabView -setFrame:`, `TabSurfaceButton -setFrame:`, plus a run-loop observer re-pinning frames each turn (`HideTabStrip.m`). Tab ID for a strip tab comes from `safeSwiftValueForKey:` chain `viewModel` → `delegate` → `tabID` on the `TabContentView` (`HideTabStrip.m:8-13`).
- `TabBackgroundView`: `updateLayer`, `layout`, `prepareForReuse` (`HideTabButton.m:135-139`, `HideTabFront.m:57`).
- `NewTabCellView -mouseDown:` a second time for a spring press animation, installed on the next run-loop turn so it wraps the Command Bar hook (`HideTabPress.m:58-61`).
- Notifications: `NSMenuWillSendActionNotification` ("New Tab"), `NSWindowWillCloseNotification`, `NSWindowWillEnter/ExitFullScreenNotification` (`HideTab.m:250-258`).

**Direct Swift memory writes** (the most invasive part): to draw the New Tab button as selected and the front tab as unselected, the code writes the `selectionStyle` ivar of `TabBackgroundView` (a Swift `SelectionStyle?` enum stored in one word) and the `shape` byte of the lazily stored `TabShapeView` (`$__lazy_storage_$_tabShapeView`), manually retaining/releasing the `NSColor` payload (`HideTabLook.m:6-23`, `HideTabButton.m:21-46`, `HideTabFront.m:25-48`). Encoding assumed: 0 = translucent fill, 1 = secondary, 2…65535 = none, ≥ 65536 = `NSColor*`.

**Safety:** this is the one place in scope with a real ABI check. `DPSelectionLayoutKnown` (`HideTabSwift.m:36-45`) reads the Swift type metadata of `TabBackgroundView` (nominal type descriptor, field descriptor records, symbolic references) and confirms: class named `TabBackgroundView`; field `selectionStyle` is an optional of enum `SelectionStyle` with 1 payload case and 1 empty case; its `primary` payload is enum `SelectedTabBackgroundStyle` (1 payload, 1 empty) whose `opaque` case is `NSColor` (mangled `So7NSColorC`); `$__lazy_storage_$_tabShapeView` is an optional class `TabShapeView` whose `shape` is enum `SelectedTabShape` with 0 payload and 2 empty cases. If any check fails, the patch marks itself `unavailable`, turns off and logs (`HideTab.m:241-247`). Other measures: hidden-tab entries are reaped when the tab disappears from Dia's lists (`HideTab.m:51-69`); restored writes are only undone if the slot still holds the value written.

**How it fails:** metadata mismatch → cleanly off. A changed row-identifier description format → rows not recognised, so nothing hidden (benign). A changed enum **discriminator numbering** with the same case counts would pass the check and corrupt the style word; this is the residual risk.

**Fragility: very high**, and the authors mark it experimental.

### 6. Open the Bar Instantly

- `DPCommandBarSpare`, key `commandBarSpare`, **experimental**, default off, requires `commandBarHideTab` (`CommandBarSpareMaker.m:133-147`). `.classes`: `NewTabPageContentView`, `TabListView.CollectionView`, `TabListCollectionViewLayout`.
- No new Dia hooks. A 1-second timer (only while Dia is the active app) checks many idle conditions: no input for 2 s, not full screen, no overlay, no visible child window, front tab has a URL, first responder is `RenderWidgetHostViewCocoa`. It then sends the "New Tab" menu action itself, lets the bar get lifted over the new tab, immediately hides and "parks" that overlay as a spare, and restores first responder (`CommandBarSpareMaker.m:32-80`). ⌘T later un-hides the parked overlay (`DPShowSpare`, `CommandBarSpare.m:169-205`).
- Spare tab IDs are persisted to defaults (`commandBarSpares`, `commandBarOpenTabs`) so empty leftover tabs can be closed after a crash or relaunch, at 0 s, 3 s and 12 s after launch (`CommandBarSpare.m:83-100`).
- Comment: "Never in full screen: the spare's tab switch exits it" (`CommandBarSpareMaker.m:31`).
- Fragility: high. It creates real hidden tabs in the user's session on a timer. Size about 380 lines. Tests: `tests/command-bar-spare.m` (635 lines).
- Inference: the in-place path (section 0) appears to be the newer answer to the same latency problem, since in-place is tried first and spares are bypassed when it succeeds (`CB.m:1219-1220`).

### 7. Remember What You Typed (found in scope, not in the directive's list)

- `DPCommandBarKeepText`, key `commandBarKeepText`, default off (`CB.m:1725-1734`). On cancel, copies `text.string` to an associated object on the window; on next open, re-inserts and selects it. No hooks.

### 8. Compact Command Bar and options

| Patch | Key | Notes |
|---|---|---|
| `DPCompactCommandBar` | `compactCommandBar` | `CompactCommandBar/CompactCommandBar.m:120-132` |
| `DPCompactWithChat` | `compactCommandBarWithChat` | requires `compactCommandBar`, `WithChat.m` |
| `DPHideCommandBarChat` | `hideCommandBarChat` | "Hide Chat in Command Bar", `HideChat.m:12-23` |

- `.classes` gate (9): popover RootView, `AssistantPanelRootView`, `NewTabPageContentView`, bar `RootView`, `InputContainerView`, `TextContainerView`, `SuggestionsView`, `ToolbarView`, `ToolbarButton`.
- Extra defaults key: `commandBarChatLocked` (cached bool, `CompactCommandBar.m:37`).
- Hooks (`CompactCommandBar/Layout.m:139-149`, `NewTab.m:21-23`): popover `setFrameSize:` / `setFrameOrigin:`; bar `RootView` `setFrameSize:` / `layout`; `ToolbarButton` `setAccessibilityLabel:` / `layout`; `InputContainerView` `layout`; `ToolbarView` `hitTest:`; `AssistantPanelRootView` `setFrameSize:`.
- Technique: shrink the container (popover or panel) by the toolbar row height while giving the inner bar its full height back so the container clips the row; move the toolbar frame up beside the input; narrow the text container to leave room for Go; set alpha 0 on the other toolbar stack items; make the toolbar's `hitTest:` return only the Go button. Go is identified structurally: the toolbar's first subview is an `NSStackView`, Go is its last arranged view (`CompactCommandBar.m:61-64`).
- "No chat usage" is detected from an accessibility label suffix: `"only available when you have chat usage"` (`CompactCommandBar.m:20`).
- Safety: `DPMayAdjust` guards each frame write against layout ping-pong (`Layout.m:47, 75, 91, 105`); the Dia-size/our-size pair is stored with `DPOverride`/`DPDiaValue` so the original size is recoverable; `verify` checks Go is beside or under the input and whether the new-tab panel is trimmed.
- Fails by leaving the bar at stock height, or with misplaced Go if the toolbar structure changes. Fragility: medium. About 340 lines.

### 9. Open New Tabs Next to Current

- `DPNewTabNextToCurrent`, key `newTabNextToCurrent`, default off (`Patches/NewTabNextToCurrent/NewTabNextToCurrent.m:359-371`). `.classes`: `ContentPaneView`, `NewTabPageContentView`, `NewTabCellView`. 372 lines.
- Entry points: retargets the "New Tab" **menu item** (saves and replaces `target`/`action` with a relay object, `:232-255`); swizzles `NewTabCellView -mouseDown:` (only with no modifiers); swizzles `viewDidMoveToWindow` on content pane and new tab page to observe tab changes.
- Creates the tab through the AppleScript model: `newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:` with class `DiaAppleScriptTab` and key `appleScriptTabs` (`:190-208`).
- Dia has no "move tab to index" call the code could use, so it abuses tab groups (`Commands/GroupTabs/Order.m:49-63`): create a one-tab group with `browser:createTabGroupWithSessionIds:properties:completion:` (properties object of class `ArcTabGroupProperties`), move it with `browser:moveTabGroupWithId:toNewIndex:completion:`, then remove the tab from the group. It first moves to index 0 to learn where unpinned tabs begin, queries `browser:getAllTabGroupsWithCompletion:` and each group's `tabSessionIds` to step over folders.
- Mutually exclusive with in-place bar opening and with spares (`Navigation.m:46`, `CommandBarSpareMaker.m:92`).
- `verify` only checks the menu item is or is not relayed.
- Fragility: high. Async multi-step moves with retries (20 × 50 ms, 30 × 100 ms), URL-based matching of script tabs to Chromium session IDs, and a transient tab group visible to sync/session state. Inference: the momentary group may flash in the UI; not verified.

### 10. Zoom on Double-Click

- `DPZoomOnDoubleClick`, key `zoomOnDoubleClick`, default off; `.classes`: `_TtC6Window14PlatformWindow` (`Patches/ZoomOnDoubleClick/ZoomOnDoubleClick.m:61-72`). 72 lines.
- **Interception:** one app-wide `NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown` installed at launch and never removed; the handler checks the patch's `on` flag (`:52-55`). No swizzling.
- **Which view:** none of Dia's views receives it. The monitor inspects the event before dispatch: `clickCount == 2`, no modifiers, window is a `PlatformWindow`, no sheet or modal, not full screen, resizable. It converts the location into `window.contentView.superview` (the theme frame, `PlatformWindowThemeFrame`) and requires the point to be within **7 pt of the top edge** ("Dia keeps a 6 point border around the window's content", `:4`). It then hit-tests the frame view and walks up the hit view's ancestors; if any is an `NSControl`, `NSText`, or one of nine Dia classes (traffic lights, pinned extension, library button, downloads button, page-indicator dot, bookmarks bar, content pane, split pane, `RenderWidgetHostViewCocoa`), the event is left alone (`:22-34`).
- **Action:** reads the system default `AppleActionOnDoubleClick`; if "None", does nothing. Otherwise calls the private AppKit frame-view method `_handlePossibleDoubleClickWithModifiers:` after checking by runtime introspection that it takes exactly one `NSUInteger` argument; else falls back to public `performMiniaturize:` / `performZoom:` (`:9-18`). Returns nil to consume the event.
- Comment (`:36`): the first click starts Dia's border-resize tracking loop, but a local monitor still sees the second click.
- Comment (`:20-21`): Dia's toolbar, sidebar header and tab strip override `mouseDown:` themselves, which is why the tweak only claims the thin border strip.
- Fragility: low. The only Dia dependencies are the window class name and the allow-list. It fails by doing nothing.
- **Relevance to our sidebar double-click goal (inference):** this tweak deliberately avoids the sidebar. It shows the event-monitor pattern (app-wide local monitor, hit-test, ancestor class allow-list, consume by returning nil) as a hook-free alternative to swizzling `handleBackgroundDoubleClick:`. A monitor would have to decide what counts as "empty" sidebar space by itself; Dia's own gesture handler already makes that decision, so the swizzle is the more reliable entry point.

---

### 11. What the tests reveal (skimmed)

- The tests build **mock** classes with Dia's mangled names and exercise the hooks; they do not run against Dia. Selectors like `newTab:` and `openBar:` in `tests/command-bar-lifecycle.m:868-869` are the mock menu's actions, not Dia's real selectors. Do not treat them as Dia facts.
- `tests/command-bar-lifecycle.m:252-255` declares `-handleBackgroundDoubleClick:(id)gesture` on the mock tab list, consistent with the source.
- A Dia class seen only in tests: `_TtC5Popup19PlatformPopupWindow` (4 occurrences in the three test files), used as a child-window class. Inference: suggestion/menu popups are child windows of this class, which is what the Escape handler's `childWindows` intersection check (`CB.m:764-765`) is guarding.
- Also in tests: `_TtC10NewTabPage8LogoView`.

---

### 12. Names catalogue (this slice)

#### Dia classes (resolved names; macro in parentheses is from `StdPatch/Dia.h`)

Command bar
- `_TtC15BoostCommandBar8RootView` (DPDiaCommandBar) — `CB.m:367, 576, 807`; `CompactCommandBar/Layout.m:143-144`
- `_TtC15BoostCommandBar18InputContainerView` (DPDiaCommandBarInput) — `CompactCommandBar/Layout.m:147`
- `_TtC15BoostCommandBar17TextContainerView` (DPDiaCommandBarText) — `CB.m:808`; `Layout.m:101`
- `_TtC15BoostCommandBar15SuggestionsView` (DPDiaCommandBarSuggestions) — `CB.m:189, 1529`
- `_TtC15BoostCommandBar11ToolbarView` (DPDiaCommandBarToolbar) — `CB.m:693, 1257`; `Layout.m:148`
- `_TtC15BoostCommandBar24ResponseCommandGroupView` (DPDiaCommandBarResponseGroup) — `CB.m:694, 1402`
- `_TtC15BoostCommandBar13ToolbarButton` (DPDiaCommandBarButton) — `CB.m:697`; `Layout.m:145-146`
- `_TtC20AssistantPanelUIBase22AssistantPanelRootView` (DPDiaAssistantPanel) — `CB.m:835, 1528`; `CompactCommandBar/NewTab.m:22`
- `_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView` (DPDiaPopover) — `CB.m:183, 1519-1520`; `Layout.m:140-141`
- `_TtC14AssistantPanel24AssistantPanelHeaderView` (DPDiaChatHeader) — `CB.m:1127`
- `_TtC23AssistantCapabilitiesUI36AssistantCapabilitiesToolbarItemView` (DPDiaCapabilityButton) — `CB.m:1530`
- `_TtC11Attachments24AttachmentCollectionView` (DPDiaAttachmentList) — `CB.m:194, 1532-1535`
- `_TtC5ARCUI10ShadowView` (DPDiaShadowView) — `CB.m:851`
- `_TtC5ARCUI15HoverableButton` — `CB.m:691` (literal)

Page container
- `NewTabPage.NewTabPageContentView` (DPDiaNewTabPage) — `CB.m:459, 490, 1527`
- `_TtC11ContentPane15ContentPaneView` (DPDiaContentPane) — `CB.m:204, 449, 1524`
- `_TtC5ARCUI24SplitViewContentPaneView` (DPDiaSplitPane) — `CB.m:160-161`
- `WebContentsHostView` — `CB.m:774` (literal)
- `RenderWidgetHostViewCocoa` (DPDiaRenderWidget) — `CB.m:790`; `CommandBarSpare.m:131`; `CommandBarSpareMaker.m:58`
- class-name substring `ExtensionSidePanel` — `CB.m:1129`

Toolbar
- `_TtC13NavigationBar17NavigationBarView` (DPDiaToolbar) — `CB.m:451, 1241`
- `_TtC11BookmarkBar15BookmarkBarView` (DPDiaBookmarksBar) — `CB.m:451`; `ZoomOnDoubleClick.m:25`

Sidebar / tabs
- `_TtC7TabList11TabListView` (DPDiaTabList) — `CB.m:1523, 1525`; `AutoPip.m:53`
- `_TtCC7TabList11TabListView14CollectionView` (DPDiaTabListCollection) — `HideTabLayout.m:20`; `HideTabRows.m:24`
- `_TtC7TabList27TabListCollectionViewLayout` (DPDiaTabListLayout) — `HideTabLayout.m:122-126`; `HideTabParked.m:59`
- `_TtC7TabList14NewTabCellView` (DPDiaNewTabButton) — `CB.m:1521`; `HideTabPress.m:60`; `NewTabNextToCurrent.m:339`
- `_TtC10TabSurface16TabSurfaceButton` (DPDiaTabSurfaceButton) — `CB.m:1522`; `HideTabStrip.m:155`; `AutoPip.m:54`
- `TabStrip.TabStripContainerView` (DPDiaTabStripTabs) — `CB.m:476, 1526`; `HideTabStrip.m:153`
- `_TtC5TabUI7TabView` (DPDiaTabView) — `HideTabStrip.m:154`; `CommandBarTabLayout.m:19`
- `_TtC5TabUI14TabContentView` (DPDiaTabContentView) — `CB.m:1531`; `HideTabStrip.m:9`
- `TabUI.TabBackgroundView` (DPDiaTabBackground) — `HideTabButton.m:136-137`; `HideTabFront.m:57`; `HideTabSwift.m:38`
- class-name substrings `TabSidebar`, `TabStrip`, `TabDockItemView` — `CommandBarTabLayout.m:10, 36`
- Swift type names checked in metadata: `TabBackgroundView`, `SelectionStyle`, `SelectedTabBackgroundStyle`, `TabShapeView`, `SelectedTabShape`; mangled `So7NSColorC` — `HideTabSwift.m:40-45`

Window / app / Chromium bridge
- `_TtC6Window14PlatformWindow` (DPDiaWindow) — `CB.m:1189, 1492`; `ZoomOnDoubleClick.m:41, 69`
- `_TtC5ARCUI21WindowStandardButtons`, `_TtC16PinnedExtensions19PinnedExtensionView`, `_TtC10DiaLibrary17LibraryButtonView`, `_TtC10TabSurface19DownloadsButtonView`, `_TtC8TabStripP33_B0CB782161153EFE9133A89C9E1DF5E27DotView` — `ZoomOnDoubleClick.m:24`
- `ArcWebContentsNavigationController` (DPDiaWebContentsNavigationController) — `Navigation.m:53`
- `ArcWebContentsMediaSession` (DPDiaMediaSession) — `AutoPip.m:51-52`
- `ArcTabGroupProperties` (DPDiaTabGroupProperties) — `Commands/GroupTabs/Order.m:50` (used by New Tab Next to Current)
- `DiaAppleScriptTab` — `NewTabNextToCurrent.m:190`
- Tests only: `_TtC5Popup19PlatformPopupWindow`, `_TtC10NewTabPage8LogoView`

#### Dia selectors

- `handleBackgroundDoubleClick:` on TabListView — `CB.m:1523`; `AutoPip.m:53`
- `closeButtonClicked` on TabContentView — `CB.m:1531`
- `load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:` on ArcWebContentsNavigationController — `Navigation.m:52`
- `browser:didCreateNewWebContents:isActive:` on the browser delegate — `Navigation.m:17`
- `browser:getAllTabGroupsWithCompletion:` — `NewTabNextToCurrent.m:73-74`
- `browser:createTabGroupWithSessionIds:properties:completion:`, `browser:moveTabGroupWithId:toNewIndex:completion:`, `groupId` — `Commands/GroupTabs/Order.m:54-58`
- `tabSessionIds` on tab-group info — `NewTabNextToCurrent.m:81`
- `url` on web contents — `NewTabNextToCurrent.m:103`
- `close` on a page / web contents — `Navigation.m:36`
- `requestPictureInPicture:`, `exitPictureInPicture:error:` — `AutoPip.m:51-52`
- `focus:`, `close:` on AppleScript tab objects — `Tabs.m:115, 132-134`
- `newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:` on the AppleScript window (standard Cocoa scripting) — `NewTabNextToCurrent.m:191`
- `itemIdentifierForIndexPath:` on the data source's `_impl` — `HideTabRows.m:6-7`
- `safeSwiftValueForKey:` (NOT a Dia method: it is an Apple-private `NSObject` method supplied by macOS; see A.2.5 above) — `StdPatch/Views.m:210-215`, used at `HideTabStrip.m:11`
- `didClickAskButton:` — `StdPatch/Views.m:144` (framework, relevant to bar buttons)
- AppKit private: `_handlePossibleDoubleClickWithModifiers:` on the theme frame — `ZoomOnDoubleClick.m:10`
- Standard selectors swizzled on Dia classes: `viewDidMoveToWindow`, `hitTest:`, `layoutSubtreeIfNeeded`, `mouseDown:`, `setFrame:`, `setFrameSize:`, `setFrameOrigin:`, `layout`, `updateLayer`, `prepareForReuse`, `setHidden:`, `removeFromSuperview`, `invalidateIntrinsicContentSize`, `setAccessibilityLabel:`, and the six `NSCollectionViewLayout` methods listed in section 5
- Sent to Dia's text view: `cancelOperation:` via `doCommandBySelector:` — `CB.m:185, 535`; `insertText:replacementRange:` — `CB.m:951, 1070, 1181`

#### KVC keys, Swift ivars and properties

AppleScript model (KVC through `valueForKey:`)
- `appleScriptWindows` on `NSApp.delegate`; ivars `_appleScriptWindows` / `appleScriptWindows` — `Tabs.m:25, 48`
- `windowId`, `activeTab`, `appleScriptTabs`, `appleScriptProfiles` — `Tabs.m:29, 51, 80, 113`; `Tabs.h:4`; `CB.m:94, 110`
- `tabId`, `URL` — `Tabs.m:72, 110`; `CB.m:75, 955`
- `navigationController`, `nativeView` on web contents — `Navigation.m:29, 48, 51`

Swift ivars read by offset
- bar RootView `viewModel` → `delegate` (weak existential) — `CB.m:578-580`
- command-bar controller `delegate` (weak existential), `supertabSessionID` (16 bytes) — `CB.m:584, 594`
- new-tab-page controller `pendingCliaCommandBarResult` (16 bytes), `isTornDown` (BOOL), `viewModel` → `cliaOnboardingViewModel` — `CB.m:595, 610-614`
- data source `_impl` — `HideTabRows.m:4`

Swift ivars written
- TextContainerView `font` — `CB.m:810, 816`
- bar RootView `layoutConfiguration` (first double treated as top inset; 19 for ⌘L, 21 for new tab, font 16 pt) — `CB.m:805, 811, 817`
- TabBackgroundView `selectionStyle`, `$__lazy_storage_$_tabShapeView`; TabShapeView `shape` — `HideTabLook.m:17-19`

Via `safeSwiftValueForKey:`
- TabContentView `viewModel` → `delegate` → `tabID` — `HideTabStrip.m:11`
- window controller `viewModel` → `delegate` → `committedFocusedBrowserContextID` → `profileID` → `directoryBasename` — `Commands/GroupTabs/Tracking.m:80-83` (helper used by this slice)

Row-identifier description fragments: `.tab(`, `SectionID.pinned` — `HideTabRows.m:11, 55`

Swift runtime symbol: `swift_unknownObjectWeakLoadStrong` (by `dlsym`) — `CB.m:571`

Private Apple (not Dia): `CABackdropLayer`, `CAFilter`, `filterWithType:`, `gaussianBlur`, `inputRadius`, `inputNormalizeEdges` — `CB.m:239-246`

#### Menu item titles matched (English, main menu)

- `New Tab` — `CB.m:70, 1203, 1494`; `CommandBarSpareMaker.m:59`; `AutoPip.m:56`; `HideTab.m:254`; `NewTabNextToCurrent.m:235`
- `Open Command Bar` — `CB.m:1163, 1204`
- `Close Tab` (also as prefix) — `CB.m:756, 1192, 1356, 1498`
- `Close Other Tabs` (prefix) — `CB.m:1498`
- `New Group` (prefix) — `CB.m:1499`
- `Unpin` (tab context menu) — `StdPatch/Views.m:312`

#### Accessibility labels / tooltips

- suffix `only available when you have chat usage` — `CompactCommandBar/CompactCommandBar.m:20`
- `Chat with this tab`, `chat fill` — `StdPatch/Views.m:142-146`

#### Notifications (all AppKit; no Dia-specific notification names in this slice)

- `NSMenuWillSendActionNotification` (userInfo key `MenuItem`) — `CB.m:1505`; `AutoPip.m:55`; `HideTab.m:251`
- `NSWindowWillCloseNotification` — `CB.m:1506`; `HideTab.m:256`
- `NSWindowWillEnterFullScreenNotification`, `NSWindowWillExitFullScreenNotification` — `HideTab.m:257`
- `NSApplicationDidBecomeActiveNotification`, `NSApplicationDidResignActiveNotification` — `CommandBarSpareMaker.m:113`
- `NSTextDidChangeNotification`, `NSTextStorageDidProcessEditingNotification` — `CB.m:719, 724`
- DiaTweaks' own: `DPPatchesDidChange` — `CommandBarSpareMaker.m:112`

#### Defaults keys (DiaTweaks domain `com.diapatches`)

- Switches: `commandBar`, `commandBarBlur`, `commandBarDarken`, `commandBarShadow`, `commandBarInteractive`, `commandBarKeepText`, `commandBarHideTab`, `commandBarSpare`, `compactCommandBar`, `compactCommandBarWithChat`, `hideCommandBarChat`, `newTabNextToCurrent`, `zoomOnDoubleClick`
- Values: `commandBarPosition`, `commandBarHeight`, `commandBarDarkness`, `commandBarBlurRadius`, `commandBarBlurWindow`, `commandBarShadowIntensity` — `CB.m:17-19, 1656-1659`
- State: `commandBarSpares`, `commandBarOpenTabs` — `CommandBarSpare.m:8-9`; `commandBarChatLocked` — `CompactCommandBar.m:37`
- System default read: `AppleActionOnDoubleClick` in standard defaults — `ZoomOnDoubleClick.m:46`

#### Could not confirm

- The real action selector and target behind Dia's "Open Command Bar" and "New Tab" menu items. The source never names them.
- Whether any of these names still exist in Dia 1.63.0. Nothing here was checked against the installed app.
- Whether Dia's stock `handleBackgroundDoubleClick:` opens a new tab in every sidebar state (pinned area, folders).

## B2 — Toolbar, page container and window tweaks

All paths are relative to `src/dylib/Patches/` unless they start with `StdPatch/`, `tests/` or `Commands/`. Line numbers are for commit d39c8c5. "FACT" = read directly in the code. "INFERENCE" = my reading of what the code implies about Dia. Nothing here was run against Dia.

Important caveat about the tests in scope (FACT): they do not run against real Dia. Each test file declares stand-in Objective-C classes with Dia's mangled names (for example `tests/hide-toolbar-off.m:18-31`, `tests/window-patches.m:197-216`) and exercises the tweak on those. They document what the authors believe Dia's layout is, and they pin regressions, but they are not evidence that the hooks work on Dia 1.63.

---

### 1. View hierarchy around the toolbar, as the code reveals it

FACT unless marked.

```
PlatformWindow (_TtC6Window14PlatformWindow)                        NSWindow subclass
 └ PlatformWindowThemeFrame (_TtC6Window24PlatformWindowThemeFrame)  = window.contentView.superview
    └ contentView
       ├ WindowFrameBackgroundView<WindowBackgroundBaseView>         window background, tiles of
       │    └ WindowBackgroundBaseView (tile)                        _TtC15WindowTreatment24WindowBackgroundBaseView
       │         └ … WindowBackgroundOverlayTintView → BackgroundColorView ("wash")
       ├ SidebarCornerView (_TtC10TabSidebar17SidebarCornerView)      1.61+: holds a SidebarHeaderView over the
       │    └ SidebarHeaderView → NSStackView row                    toolbar's left end when sidebar is closed
       │         └ WindowStandardButtons (traffic lights), "Toggle sidebar" button, profile label
       ├ sidebar (SidebarContainerViewController.view)
       │    ├ SidebarHeaderView → NSStackView row (lights, toggle, profile…)
       │    ├ … tab list …
       │    └ SidebarContainerFooterView
       ├ FloatingSidebarContainerView (_TtC6Window28FloatingSidebarContainerView)   hover-out sidebar
       └ ContentContainerView (_TtC6Window20ContentContainerView)     the page card; Swift ivar `cornerRadius`
            └ (1.61: outer FlippedView that clips) …
               └ TabPaneDropContainerView (_TtC15TabPresentation24TabPaneDropContainerView)
                  └ FlippedView (_TtC5ARCUI11FlippedView)            1.62: this carries the 5 pt page padding
                     ├ WorkspacePlatterView (a FlippedView subclass; behind split panes)
                     └ PaneFrameView (_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView), one per split pane
                        └ clip view (masksToBounds, cornerRadius 12)
                           └ ContentPaneView (_TtC11ContentPane15ContentPaneView)   one per tab pane
                              ├ NavigationBarView (_TtC13NavigationBar17NavigationBarView)   the toolbar
                              │    └ content view (plain container)
                              │         ├ back / forward / reload buttons (ReloadIconView inside reload)
                              │         ├ AssistantBarView (_TtC13NavigationBar16AssistantBarView)  = address field
                              │         │    └ ToggleControl (Chat/Google destination toggle), text, site buttons
                              │         ├ NavigationBarCapsuleButton(s) (chat/"Ask" button etc.)
                              │         └ LoadingIndicatorView (MTKView delegate; Metal glow)
                              ├ BookmarkBarView (_TtC11BookmarkBar15BookmarkBarView)   optional, directly under toolbar
                              └ page host view(s) stacked below → … WebContentsHostView → RenderWidgetHostViewCocoa
                                   (NewTabPage.NewTabPageContentView appears as a grandchild of the pane on new tabs)
```

Evidence for each edge:
- Toolbar is a direct subview of ContentPaneView: `DPSubview(pane, DPDiaToolbar)` everywhere, e.g. `HideToolbar/Layout.m:145`, and the toolbar's `hitTest:` hook uses `self.superview` as the pane (`HideToolbar/HideToolbar.m:7`).
- Bookmarks bar is a sibling of the toolbar in the pane, found by "its top equals the toolbar's bottom" (`HideToolbar/Layout.m:28-33`).
- Other pane subviews form a vertical column starting at the bars' bottom edge; the one that reaches the pane's bottom is the page (`HideToolbar/Layout.m:211-223`).
- New tab page is two levels under the pane (`HideToolbar/Layout.m:41-46`).
- ContentPaneView sits somewhere under ContentContainerView (ancestor walk, `HideToolbar/Layout.m:35-39`).
- The toolbar has an inner content view whose subviews are the buttons and the AssistantBarView; everything whose right edge is left of the address field is the "leading group" (`WindowControlsInSidebar/CornerGap.m:78-104`). The test's model of 1.61 names them back, forward, reload, title view, chat (`tests/window-patches.m:196-216`): INFERENCE that these are the real five; the names are the test author's.
- The toolbar is owned by `NavigationBarViewController`, whose `viewWillLayout` positions the toolbar's subviews (`CornerGap.m:112-115,134`). Comment: "Dia reserves the leading space from a width it measured once with the lights" (`CornerGap.m:77`) and "Dia places toolbar buttons in window coordinates but lays the toolbar out again only when it resizes" (`EdgeToEdge/EdgeToEdge.m:399`, `HideToolbar/Hover.m:165`).
- Sidebar header row is the first `NSStackView` subview of SidebarHeaderView (`CornerGap.m:16-20`); the traffic lights view is an arranged view of that stack (`HideTrafficLights/HideTrafficLights.m:34-37`). The "corner header" is a SidebarHeaderView whose superview is a SidebarCornerView (`CornerGap.h:3`).
- "Dia centres each header's row (window buttons, sidebar toggle, profile label) on the toolbar beside it" (`EdgeToEdge/EdgeToEdge.m:332-334`).
- 1.61 vs 1.62 page padding and clipping: `EdgeToEdge/EdgeToEdge.m:12-13, 59, 111-112, 161, 265`; `EdgeToEdge/Restyle.m:64`; `EdgeToEdge/SquareCorners.m:203, 235, 250, 333`.
- Web page host class is `WebContentsHostView` (plain ObjC name; `DragWindowFromPage/DragWindowFromPage.m:20,65`).
- Tabs-at-top vs sidebar layout is detected by absence of any SidebarHeaderView/SidebarContainerFooterView in the window (`HideToolbar/Layout.m:48-53`).
- Peek card hosts an ordinary ContentPaneView with its own toolbar (`PeekURLBar/PeekURLBar.m:5-11`).

---

### 2. Hide Toolbar and its options

#### 2.1 Hide Toolbar (parent)

| | |
|---|---|
| Patch | `DPHideToolbar`, key/defaults key `hideToolbar`, title "Hide Toolbar", section "Toolbar", default off (`HideToolbar/HideToolbar.m:102-115`) |
| Class gate | `ContentPaneView`, `NavigationBarView` (`:110`) |
| Mode | animated: no `.apply`; `.relayout = DPRelayoutPanes` runs every ease frame while `progress` goes 0↔1 |
| Size | folder ≈ 1,560 lines total; core = HideToolbar.m 115 + Layout.m 439 + Hover.m 256 |

Hooks (FACT):
- `-[ContentPaneView layout]` → call original, remember pane in weak table `DPPanes`, then `DPApplyToolbar(pane)` (`HideToolbar.m:19-23,27`).
- `-[NavigationBarView hitTest:]` and `-[BookmarkBarView hitTest:]` → return nil while fully hidden (`HideToolbar.m:5-13,28-29`).
- `-[SidebarCornerView hitTest:]` → nil while the corner is faded (`HideToolbar.m:15-17,30`).
- `-[SidebarHeaderView layout]`, `-[SidebarHeaderView viewDidMoveToWindow]` (`Layout.m:358-430`).
- `-[<class of the header's lights row> setFrame:]`, hooked lazily per discovered class (in practice NSStackView or a subclass) (`Layout.m:324-354`).
- `-[NSPopover showRelativeToRect:ofView:preferredEdge:]` on NSPopover itself, plus the same selector and `popoverDidClose:` on `WebsitePermissionRequestPopover` (`Permission.m:49-61`).

Technique, in my words:
1. The toolbar is never set hidden and never removed. Comment: "Hidden bars stay in Dia's layout: hiding them makes Dia reflow in ways it won't undo" (`HideToolbar.m:4`). Instead, after Dia's own pane layout:
   - toolbar (and bookmarks bar unless "Keep Bookmarks Bar") get `alphaValue` 0 (`Layout.m:125-135`);
   - they are re-ordered to the back of the pane's subviews when hidden, and to the front when revealed (`Layout.m:179-189`);
   - when fully hidden they are moved up out of the pane by their own height ("Hidden bars wait above the pane so the address field's text cursor can't reach the page", `Layout.m:192-193`);
   - every other pane subview in the vertical column under the bars is shifted up by `shift = barsHeight × progress`; the one that reaches the pane bottom also grows by `shift` (`Layout.m:191, 211-228`);
   - a child of such a view that exactly filled it before is kept filling it (tagged with an associated object), so the web view follows (`Layout.m:229-241`).
2. Dia's intended frame for each touched view is remembered as an associated `[diaFrame, ourFrame]` pair (`DPOverride`/`DPLaidOutFrame`, `Layout.m:13-23`), so on the next pass the code can tell "Dia has not moved it" from "Dia set a new frame", and restore exactly when turned off (`Layout.m:199-202, 225-228`).
3. Reveal state per pane lives in a `DPToolbarHover` object associated to the pane (`Hover.m:22-33`): `progress` (hover/focus reveal, 0.25 s smoothstep timer at 120 Hz, `Hover.m:6-15`), `inPlaceProgress` (options that keep it shown), permission popovers.
4. Cmd+L / focus: the hover object observes `NSWindowDidUpdateNotification` for the pane's window and compares `window.firstResponder` to the last one seen; if the first responder (or the field editor's delegate) is a descendant of the toolbar, it reveals and arms a 0.2 s polling timer that hides again when focus and pointer have left (`Hover.m:108-160, 117-133, 232-233`). So the address field keeps working exactly as Dia built it; the bar simply fades back in over the page (it is re-ordered to front; the page does not move back down while `hover.revealed`, because `shift` depends on `DPHidden(hover)` = `progress × (1 − inPlaceProgress)` only (`Layout.m:119-123, 166, 191`)). INFERENCE: a hover/focus reveal overlays the page; an "in place" reveal pushes the page down.
5. Resets on `NSWindowDidResignKeyNotification` and `NSApplicationDidResignActiveNotification` (`Hover.m:37-39, 79-87`).
6. Window buttons: with the sidebar closed in 1.61+, the traffic lights live in the SidebarCornerView over the toolbar's left end, so the corner's alpha is multiplied down with the toolbar (`Layout.m:65-99`, comment `:65` "From 1.61 the lights sit in a corner view over the toolbar, so with the sidebar closed they fade with it"). With the sidebar open, the sidebar header's row is nudged so the lights sit at a fixed 14 pt inset from the window corner (`DPTopTabsButtonInset`, `StdPatch/StdPatch.h:178`; `Layout.m:358-416`), with up to 8 delayed retries 0.25 s apart if the lights have not settled (`Layout.m:406-415`).
7. Little Dia interplay: when a Little Dia window is "over", bars get alpha 0 even with the tweak off (`Layout.m:126-155`).

Safety:
- `.verify` checks alpha, that the bar no longer takes clicks, that it is above the pane, and that a page view moved into its place, else returns strings such as "page didn't move up into the toolbar's place" / "no page found below the toolbar" (`HideToolbar.m:43-100`).
- `DPMayAdjust` (8 adjustments per view per run-loop turn, then yield to Dia) guards the header-row frame writes (`Layout.m:405`).
- Everything is skipped if the pane has no NavigationBarView subview (`Layout.m:145-146`).
- Permission prompts force the bar visible (below).

How it fails (INFERENCE): if Dia inserts a wrapper between pane and toolbar, `DPSubview` returns nil and the tweak silently does nothing (verify reports "no toolbar found"). If Dia stops laying the page out as a sibling column in the pane, the bars fade but the page does not move (verify catches it). Frame fights are bounded by the Dia/ours pair and `DPMayAdjust`.

Fragility: medium. Depends on two class names and on geometric relations (sibling order, 0.5 pt edge matches) rather than ivars. The window-button handling is the brittle part and has already needed 1.61-specific code.

Version comments in scope: `Layout.m:65` (1.61 corner view); `tests/hide-toolbar-focus-bookmarks.m:374,380` (1.61 corner behaviour).

#### 2.2 Show Toolbar on Hover
`DPRevealToolbarOnHover`, key `revealToolbarOnHover`, requires `hideToolbar` (`RevealOnHover.m:14-25`). No hooks of its own. Two `NSTrackingArea`s are added to the ContentPaneView, owned by the hover object: an 8 pt strip at the top of the pane (grows to bar height + 8 pt once revealed) and the whole pane (`Hover.m:3, 217-255`). `mouseEntered:` reveals; `mouseExited:` arms the hide timer; a fast upward exit that skipped the strip is detected by comparing `NSEvent.mouseLocation` to the window top (`Hover.m:96-106, 195-215`). Verify: a tracking area exists iff it should (`RevealOnHover.m:3-12`). Fragility: low (pure AppKit).

#### 2.3 Show Toolbar on New Tabs / with Sidebar / with Tabs at the Top
Keys `showToolbarOnNewTab`, `showToolbarWithSidebar`, `showToolbarWithTopTabs`; all require `hideToolbar`; 14 lines each; `.apply = DPApplyRelayoutPanes`, `.verify = DPVerifyKeptInPlace` (`ShowOnNewTab.m`, `ShowWithSidebar.m`, `ShowWithTopTabs.m`). They are three predicates ORed in `DPKeptInPlace` (`Layout.m:101-104`):
- new tab: a visible `NewTabPage.NewTabPageContentView` two levels under the pane;
- sidebar docked: the ContentContainerView's left edge in window coordinates is more than 7 pt from the window edge (`EdgeToEdge/SquareCorners.m:138-143`, `DPWindowPadding = 6` at `EdgeToEdge/EdgeToEdge.m:6`);
- top tabs: no sidebar header/footer anywhere in the window.
When true, `inPlaceProgress` eases to 1 and the bar is restored in its normal slot with the page below it.

#### 2.4 Toggle Toolbar Visibility
`DPToggleToolbarVisibility`, key `toggleToolbarVisibility`, shortcut stored under `toggleToolbarShortcut`, default Ctrl+D (keyCode 2) (`ToggleVisibility.m:5, 23-38`). An `NSEvent` local key-down monitor flips the `hideToolbar` switch and saves it. No Dia internals.

#### 2.5 Keep Bookmarks Bar
`DPKeepBookmarksBar`, key `keepBookmarksBar`, gate ContentPaneView + NavigationBarView (`KeepBookmarks.m:16-28`). Only changes which bars `DPApplyToolbar` manages (`Layout.m:159-161`) and the bookmarks alpha (`Layout.m:130`). INFERENCE: with this on, the bookmarks bar is shifted up into the toolbar's place like any other column view.

#### 2.6 Show Loading Progress
`DPShowLoadingProgress`, key `showLoadingProgress`, default ON, choice key `loadingProgressColor` (default `dia`), gate `ArcWebContents` + `ReloadIconView` (`LoadingProgress.m:90-107`).
- Hooks `-[ArcWebContents setIsLoading:]` and `-[ArcWebContents setLoadProgress:]` (`LoadingProgress.m:71-72`); records loading contents in a weak table and the last progress as an associated object.
- Reads `-[ArcWebContents visibility]` (value 2 = visible, `:4,19`) and `-[ArcWebContents hasFocus]` (`:20`) to choose which contents' progress to draw.
- Reads the Swift stored property `isLoading` (a Bool ivar) of the toolbar's `ReloadIconView` directly from memory to decide whether a given pane is loading (`:10-14`). Comment: "The reload button changes after Chromium's own updates, so poll" → 0.1 s timer while loading (`:45-49`).
- Draws its own line view in the pane with a `CAMetalLayer` shader (`ProgressLine.m`, `ProgressShader.m`). For the "dia" colour choice it hooks `-[LoadingIndicatorView drawInMTKView:]` and, on the Metal render encoder's class, `setFragmentBytes:length:atIndex:` to capture the colours Dia passes to its own glow shader (`ProgressColors.m:51-54, 88-104`).
- Fragility: high for the colour sampling (depends on Dia's shader uniform layout) and the `isLoading` ivar; moderate for the ArcWebContents setters (ObjC, stable-looking).

#### 2.7 Copy toast
`CopyToast.m` (90 lines) defines an `NSVisualEffectView` pill ("checkmark" + message) that drops in at the top of a pane and fades after 1.4 s, exposed as `DPShowCopyToast(pane, message)`. FACT: there is no caller anywhere in `src/dylib` at this commit, and no DP_PATCH for it. It is dead code or kept for a pending "copied URL" feature. No Dia internals.

#### 2.8 Permission popover / Add menu reveal
Not a separate switch; installed by Hide Toolbar (`Permission.m`, 62 lines). When a `WebsitePermissionRequestPopover` (an NSPopover subclass) or any NSPopover whose `contentViewController` is a `TabAdditionGalleryPopoverViewController` is shown anchored to a view inside a ContentPaneView, the popover is recorded on that pane's hover object *before* calling the original show, which forces the bar fully visible so AppKit positions the popover against a real on-screen button (`Permission.m:30-42`, comment `:31` "AppKit positions the popover synchronously against Dia's site menu button"; `:51` "Dia's Add menu, which its Chat shortcut opens, is a plain popover on a toolbar button"). Released on `popoverDidClose:` / `NSPopoverDidCloseNotification`. If the permission class lacks either selector the hook is skipped (`:58-59`). This is the subject of the HEAD commit ("open Dia's Add menu from its shortcut with the toolbar hidden (#802)").
Lesson for us: anything in Dia that anchors a popover to a toolbar button breaks if the toolbar is truly gone; a hidden-toolbar design must handle this.

#### 2.9 Hide Site Color in Tab Bar ("plain tab")
`DPPlainSelectedTab`, key `plainSelectedTab`, gate `BackgroundColorView`, `TabShapeView`, tab-strip `RootView` (`PlainTab.m:124-137`). Top-tabs only. Hooks `-[ARCUI.BackgroundColorView updateLayer]` (`:81`) and, for fills whose grandparent is a `TabShapeView` inside the tab strip, blends `layer.backgroundColor` toward `NSColor.textBackgroundColor` while the toolbar is invisible; also clears the `appearance` override on the TabView's parts (`:26-39`, walking four superviews up to `_TtC5TabUI7TabView`). Not relevant to a sidebar-only Arc layout.

#### 2.10 Hide URL Bar in Peek
`DPHidePeekURLBar`, key `hidePeekURLBar` (`PeekURLBar/PeekURLBar.m:36-49`). Reuses the whole Hide Toolbar machinery for panes that have a `PeekHostView` ancestor (1.60 name `_TtC15TabPresentation12PeekHostView`, 1.59 name `_TtC15TabPresentation21WorkspacePeekHostView`). Marks itself unavailable at install if the Peek classes are missing (`:13-19`). Hint text: "Works with Dia's built-in Peek in Dia 1.59 Early Birds and later" (`:48`).

---

### 3. Always Show Address Field (`ShowAddressField/ShowAddressField.m`, 147 lines)

| | |
|---|---|
| Patch | `DPShowAddressField`, key `showAddressField`, title "Always Show Address Field", section "Toolbar", `disabledBy = hideToolbar` (`:134-147`) |
| Gate | `AssistantBarView`, `ARCUI.ViewHoverTracker` |

What it does: Dia's address field shows its background and its bookmark / split view / site buttons only while hovered. The tweak forces the hovered look permanently. It does NOT move, resize, or read the field.

What it reveals about `AssistantBarView` (FACT from code; structure confirmed only by the test's stand-ins, `tests/show-address-field.m:14-41`):
- Swift stored property `hoverTracker` on AssistantBarView → an object the comment calls `DelayedHoverTracker` (`:6, 24-27`), with stored properties `isHoverActive` (Bool), `isIncidentalHover` (Bool), and `onUpdate`, a Swift closure `(Bool, Bool) -> Void` stored as two words {function pointer, context} (`:36-50`).
- The field also has an `NSTrackingArea` whose owner is an `ARCUI.ViewHoverTracker` with stored properties `isHovered` (Bool) and `view` (weak reference to the tracked view) (`:29-33, 43, 55-68`).

Technique:
- Hooks `-[AssistantBarView layout]`; after the original, if the hover state is not active, writes `isHovered = isHoverActive = YES`, `isIncidentalHover = NO` straight into the ivars and calls the Swift closure by hand using the Swift calling convention (`__attribute__((swiftcall))`, context passed as `swift_context`), bracketed by `swift_retain`/`swift_release` found with `dlsym` (`:7-20, 41-50, 91-102`).
- Hooks `mouseEntered:`, `mouseMoved:`, `mouseExited:` on `ViewHoverTracker` and swallows them when the tracker's `view` is an AssistantBarView, so Dia cannot un-hover it (`:55-78, 128-130`). This hook sits on every hover tracker in the app, so the ivar offset is cached per class.
- Turning off: recomputes real hover by hit-testing the pointer (`:81-89, 98-101`).

Safety: every ivar is looked up by name with `class_getInstanceVariable`; if any is missing the function returns without writing (`:45`). Verify reads `isHoverActive` back (`:117-124`).
How it fails: silently does nothing if an ivar is renamed. If the closure's signature changes while the ivar name stays, calling it with the wrong ABI could crash; nothing detects that. Fragility: high (raw Swift ivars + hand-called closure).

What it does NOT tell us (gap): how the field stores or displays the URL/title text, its model object, or any KVC key for the URL. No code in the repo reads text out of AssistantBarView. The only other touches are:
- `DestinationToggleEngineName` hooks `-[AssistantBarView layout]` and `-[ToggleControl updateLayer]` and rewrites the word "Google" in descendant text views / tooltips / accessibility labels (`DestinationToggleEngineName.m:313-314`); a comment notes the field shows the page title: "the address field never is, and its page title can read 'Google' too" (`:170`). INFERENCE: the field displays the page title (not only the URL) when idle.
- `CornerGap.m:56-58, 78-104` moves and widens the AssistantBarView's frame inside the toolbar's content view after `NavigationBarViewController.viewWillLayout`, and it survives. So FACT: the field tolerates having its frame set by outside code after each controller layout pass, provided Dia's frame is remembered and reapplied logic is idempotent.

Reparenting: nothing in the repo moves the AssistantBarView (or the toolbar) to a different superview. The closest precedents are (a) re-ordering the toolbar among its siblings and moving it outside the pane's bounds (Hide Toolbar) and (b) Little Dia, which per its file list builds its own address bar (`LittleDia/Address.m`, `Bar.m`; see B3) rather than reusing Dia's. INFERENCE: the authors judged reparenting Dia's field unsafe or unnecessary; given the comments that the controller positions buttons "in window coordinates" and lays out only on resize, a reparented field would likely be re-framed incorrectly by `NavigationBarViewController.viewWillLayout`.

---

### 4. How the current page URL / title is obtained (pointers; details in B1 and B3)

None of the toolbar/page/window tweaks read the URL. Elsewhere in the dylib (FACT, grep only, not read in depth):
- A page/web-contents object answers `-url` (NSURL) and `-title`, plus `-canGoBack`, `-canGoForward` (`LittleDia/Window.m:54-59`, `LittleDia/Address.m:60,65`).
- `ArcWebContents` has `-title` (hooked in `TabTitles/TabTitles.m:21`), `-url` (`Commands`/`TidyTabs/Action.m:75`), `-visibility`, `-hasFocus`, `setIsLoading:`, `setLoadProgress:`.
- From a sidebar tab view: `viewModel` → `stateSubject` → `currentValue` via `safeSwiftValueForKey:` (`StdPatch/Views.m:225-227`); content controller keys `webContentURL`, `attributesController` → `active` → `url`, `tabID` (`PinTabShortcut/PinTabShortcut.m:77-90`).
- AppleScript-bridge tab objects answer KVC `URL` and `-title` (`CommandBar/CommandBar.m:75,621`; `TidyTabs/Tabs.m:33,37`).
- The browser object for a window comes from a tracking table (`DPBrowserOfWindow`, `Commands/GroupTabs/Tracking.m:95`); `browser.context.preferences.getDefaultSearchEngine.name` gives the search engine (`DestinationToggleEngineName.m:19`).

---

### 5. Edge-to-Edge Web Pages and options (`EdgeToEdge/`, ≈ 1,220 lines)

#### 5.1 Edge-to-Edge Web Pages
| | |
|---|---|
| Patch | `DPEdgeToEdge`, key `edgeToEdge`, section "Page", animated (`.relayout = DPRelayoutContainers`) (`EdgeToEdge.m:477-489`) |
| Gate | `ContentContainerView`, `ARCUI.ShadowView` |

Hooks:
- `-[ContentContainerView setFrame:]` (`EdgeToEdge.m:260-286, 469`)
- `-[ARCUI.FlippedView setFrame:]`, only if both drop-container and FlippedView classes exist (`:288-305, 470`). Note this is a hook on a generic ARCUI utility class used all over Dia; each call first checks whether the instance is "the 1.62 page view" (`:14-27`).
- `-[SidebarHeaderView layout]` (`:335-376, 471`)
- `-[ContentContainerView layout]`, `updateLayer`, `viewDidMoveToWindow`; `-[ShadowView layout]`; `-[PaneFrameView layout]`, `updateLayer`, `viewDidMoveToWindow` (`Restyle.m:91-100`)
- `-[DynamicPopover RootView setFrame:]`, `setFrameOrigin:` (`Popover.m:42-45`)
- `-[NavigationBarViewController viewWillLayout]`, `-[FloatingSidebarContainerView layout]` via `DPInstallCornerGap` (`CornerGap.m:133-135`)
- Observers: the four `NSWindow{Will,Did}{Enter,Exit}FullScreenNotification` (`Restyle.m:102-107`)

Technique:
- Intercept the frame Dia is about to give the page card and enlarge it: any gap to the superview's bounds that equals Dia's padding (6 pt, or 5 pt on 1.62; `EdgeToEdge.m:59-60`) is closed, scaled by `progress` (`:71-86`). Dia's requested frame is stored as an associated object so it can be restored and so verify can compare (`:49-51, 245-249`).
- On 1.61 the subject is ContentContainerView; on 1.62+ it is the unmasked FlippedView directly under TabPaneDropContainerView (`:12-32, 265-278`).
- Corner radius: writes the Swift stored property `cornerRadius` (CGFloat) of ContentContainerView directly in memory (`:88-101, 146-159`) and sets `layer.cornerRadius` on the clip layers (page clip, each PaneFrameView's clip, the platter) so the page corner stays concentric with the window corner (`:111-131, 160-176`). "Dia 1.62 clips its pages at 12 pt inside a container that reports 10 pt" (`:111`).
- If Dia is animating the frame (implicit animation context), the remaining duration and timing function are captured so the corner changes animate in step (`:232-243, 201-213`).
- Because the page top moves up, the toolbar inside moves with it; the sidebar header rows (which Dia aligns to the toolbar) are then lifted by the same amount, with retries (`:215-230, 307-376`), and the toolbar's leading group is slid left to close the gap left by missing lights (`CornerGap.m:26-104`).
- Popovers positioned by Dia relative to the un-enlarged container are shifted by the same delta, with Dia's origin remembered because "Dia may re-set the frame from the shifted origin it reads back" (`Popover.m:22-31`).
- A docked chat card inside the container suppresses the enlargement (`:73`; heuristic in `ChatCard.m:15-33`: a masked, rounded view wider than min(width/4, 240) and taller than half).

Safety: `DPMayAdjust` on every frame override (`:250`); verify strings "never saw Dia place the web content", "web content doesn't reach the window's edge", "padding left around web content" (`:403-428`); restores when off.

Fragility: high. It depends on exact padding constants, on which view carries the padding, on which layers clip, and on a Swift ivar. It has needed explicit rework for 1.61 and 1.62 and hooks a generic class's `setFrame:`.

Version comments (all FACT): `EdgeToEdge.m:12-13` (1.62 stopped clipping above TabPaneDropContainerView and moved padding to its FlippedView; 1.61 has both), `:59` (1.61 pads 6 pt; 1.62 5 pt on the page view), `:111-112`, `:161`, `:265`, `:413`; `Restyle.m:64` (1.62 PaneFrameView resets radius and corner mask in its own layout/updateLayer); `SquareCorners.m:203, 235, 250, 333`; `tests/edge-to-edge-fullscreen.m:104`.

#### 5.2 Only in Full Screen
`DPFullScreenOnly`, key `fullScreenOnly`, requires `edgeToEdge` (`FullScreenOnly.m:14-25`). No hooks; scales the edge-to-edge amount to 0 for windows without `NSWindowStyleMaskFullScreen` (`EdgeToEdge.m:66-69`).

#### 5.3 Square Corners Next to Sidebar
`DPSquareSidebarCorners`, key `squareSidebarCorners`, requires `edgeToEdge` (`SquareCorners.m:404-415`; file 415 lines). No hooks of its own; applied from the Edge-to-Edge hooks via `DPApplySquareCorners` (`:324-343`).
- Sets per-corner radii on the page clip layer using private CALayer API `setCornerRadii:` / `cornerRadii` / `_usesCornerRadii` when available, else `maskedCorners` (`:13-35, 123`). Left corners squared when the page is beside the sidebar; right corners squared in full screen (`:161-175`).
- Each PaneFrameView clip and the WorkspacePlatterView are squared only on the edges they share with the page (`:235-270`).
- Border/shadow shape layers under the container have their `path`/`shadowPath` rewritten by scaling only the control points near corners, keeping the same element sequence "so Dia's animations still interpolate" (`ReshapeCorners.m:18-67`); Dia's own path is remembered per layer and restored (`SquareCorners.m:70-100, 177-188`).
- Sets `cornerCurve` continuous on the clip (`:190-201`).
- Toolbar controls near the page's top corners get enlarged per-corner radii so they nest in the page corner (`DPRoundCornerControls`, `:301-322`).
Fragility: high (private CA API, path surgery, 1.61/1.62 branches).

---

### 6. Window Corners (`WindowCorners/WindowCorners.m`, 389 lines)

| | |
|---|---|
| Patch | `DPWindowCorners`, key `windowCorners`, number setting `windowCornerRadius` (0–26, default 26), section "Window" (`:375-389`) |
| Gate | `PlatformWindow`, `NavigationBarView`, `FloatingSidebarContainerView`, `WindowBackgroundBaseView`, `WindowFrameBackgroundView<…>`, tab-strip RootView, `SidebarHeaderView`, `SidebarContainerFooterView` (`:383`) |

Hooks: `-[PlatformWindow becomeKeyWindow]`, `-[PlatformWindow orderWindow:relativeTo:]` ("Dia restores or opens background windows without making them key", `:245`), `-[FloatingSidebarContainerView layout]`, `-[WindowBackgroundBaseView setFrame:]`, `-[NavigationBarView layout]`, `layout` on tab strip / sidebar header / footer (`:357-364`); and, only once the tweak is first switched on, app-wide `-[CALayer addAnimation:forKey:]`, `-[CALayer setShadowPath:]`, `-[CAShapeLayer setPath:]` ("Every layer in Dia pays for these hooks, so they wait until the tweak is first on", `:251-259`). Full-screen notifications observed (`:366-369`).

Technique: calls private AppKit `-[NSWindow _setCornerRadius:]`, reads `_cornerRadius`, then `_updateWindowCornerMask` or the older `_cornerMaskChanged` and `invalidateShadow` (`:11-66`). Comments: "AppKit takes a radius under 1 as its default" (`:33`); "macOS 26.7 has no _updateWindowCornerMask" (`:58`); test notes macOS 27.3 quirks (`tests/window-patches.m:123`). The difference between chosen and Dia's radius ("growth") is then added to the floating sidebar's layers and mask paths (with a KVO-style watch object, `:140-192`), to rounded items in the corner bars, and to the page clips through the Edge-to-Edge code (`DPWindowCornerGrowth`, `:27-31`). Background tiles are stretched to the full background bounds because "Rounder corners expose Dia's tiled background seams as the sidebar slides" (`:216-221`).

Safety: `respondsToSelector:` on every private selector (`:11-13, 49, 59`); verify compares the window's reported radius with the target (`:287-305`); disabled in full screen.
Fragility: high against macOS updates (private NSWindow API) more than against Dia updates; the Dia side needs seven classes to exist.

---

### 7. Drag Window from Page (`DragWindowFromPage/DragWindowFromPage.m`, 83 lines)

`DPDragWindowFromPage`, key `dragWindowFromPage`, section "Window", no class gate (`:72-83`).
No swizzling. An `NSEvent` local monitor for left mouse down/dragged/up (`:58-62`):
- on a single unmodified mouse-down, hit-test the window; walk up from the hit view looking for a `WebContentsHostView` (looked up with `objc_getClass`, `:20`); accept if the click is within the top 56 pt of that view, not within 16 pt of its right edge (scroller), cursor is the arrow, window is titled, not full screen, no sheet, not inside a Peek container (`:14-30`);
- swallow the mouse-down; if the pointer then moves ≥ 3 pt, call `-[NSWindow performWindowDragWithEvent:]` with the saved event; otherwise replay the saved mouse-down with `-[NSWindow sendEvent:]` when the next non-drag event arrives (`:32-56`).
Verify: reports "WebContentsHostView is missing" if the class is gone (`:65`).
Trade-off (INFERENCE): the click is delivered late (on mouse-up) for the top 56 pt of every page, and text selection that starts there by dragging becomes a window drag; relying on the arrow cursor filters links and text. Fragility: low (one Chromium-side class name).

---

### 8. Window Material (`WindowMaterial/WindowMaterial.m`, 292 lines)

`DPWindowMaterial`, key `windowMaterial`, choice key `windowMaterialChoice`, section "Sidebar & Tab Bar"; gate `PlatformWindowThemeFrame`, `WindowBackgroundOverlayTintView`, `WindowBackgroundBaseView`, `FloatingSidebarContainerView` (`:276-292`).

Hooks: `-[PlatformWindowThemeFrame layout]` ("A hidden tint stops laying out, the theme frame doesn't", `:203`), `-[FloatingSidebarContainerView layout]`, `-[WindowBackgroundBaseView updateLayer]` (`:270-274`); lazily `setHidden:` on the class of any view it hides, to remember what Dia wanted (`:53-78`).

Technique: finds the `WindowBackgroundOverlayTintView` two levels under a background tile (`:85-90`) and its `BackgroundColorView` "wash" (`:92-95`); hides Dia's opaque fill views; retunes existing `NSVisualEffectView`s (material / blendingMode / state, with Dia's values saved) or inserts an `NSGlassEffectView` (looked up with `NSClassFromString`, macOS 26) and sets its private `_variant` and `cornerRadius` by KVC (`:21-31, 104-181`; "Index is AppKit's `_variant` value: don't reorder", `:21`); makes the window non-opaque with a clear background and remembers Dia's values (`:174`). A state key avoids redoing the work on every resize repaint (`:183-195`). Install order matters: marked `installLate` so it hooks the floating sidebar after Window Corners (`StdPatch/Patch.m:329`).
Fragility: medium-high (depends on Dia's background view stack and private glass API).

---

### 9. Hide Window Controls (`HideTrafficLights/HideTrafficLights.m`, 101 lines)

`DPHideTrafficLights`, key `hideTrafficLights`, title "Hide Window Controls", section "Window"; gate `ARCUI.WindowStandardButtons`, `SidebarHeaderView` (`:89-101`).
- `.hides` predicate: view is a `WindowStandardButtons` (`:8`), so the generic hide engine (`StdPatch/Hide.m`) forces it hidden in toolbar, sidebar header/footer and new-tab hosts.
- Plus a `-[SidebarHeaderView layout]` hook (`:31-65`): finds the lights and their parent `NSStackView`; sets the stack's visibility priority for the lights to `NSStackViewVisibilityPriorityNotVisible` (detaching them so the row closes up) or back to `MustHold`; after Dia's layout, moves the stack's left edge to x = 6 so the profile button lines up with the pinned tabs (`DPPinnedTabsInset`, `:5, 58-64`). Because a detached view is no longer a subview, the lights and stack are cached on the header (`:30-35`). On restore the stack's subview order is re-sorted ("A stack re-adds a view leaving NotVisible on top of its siblings", `:10-26`).
- Calls `DPInstallCornerGap` so the toolbar's leading buttons slide left into the freed space when the sidebar is closed (`:69`).
Safety: `DPMayAdjust(stack)` (`:57`); only writes a priority that differs ("Writing a priority the stack already has re-invalidates its layout", `:41`). Fragility: medium.

---

### 10. Others skimmed

- Hide Link Address (`HideLinkAddress/HideLinkAddress.m`, 18 lines): key `hideLinkAddress`; `.hides` = view is `_TtC10StatusText14StatusTextView`; registers that class as its own hide host by hooking its `layout`. The hover-link status bubble is therefore a native view, not Chromium's.
- Keep Windows Active (`KeepWindowsActive/KeepWindowsActive.m`, 132 lines): key `keepWindowsActive`; hooks `-[NSWindow _hasActiveAppearance]` and `-[NSWindow hasKeyAppearance]` on NSWindow itself; calls private `_windowChangedKeyState` on views and `_setShadowParameters` on windows to refresh (`:38-59, 105-118`); identifies the Settings window by `SidebarPreferencesWindowViewController` (`:23-25`).
- Search Engine Name in Chat Toggle (`DestinationToggleEngineName.m`, 334 lines): key `destinationToggleEngineName`, `disabledBy = hideToolbar`, gate `ArcBrowser`, `AssistantBarView`, `ToggleControl`. Hooks `-[AssistantBarView layout]`, `-[ToggleControl updateLayer]`, `-[NSPopover showRelativeToRect:ofView:preferredEdge:]`, `-[DynamicPopover RootView layout]`, `-[NSMenu popUpMenuPositioningItem:atLocation:inView:]`, `+[NSMenu popUpContextMenu:withEvent:forView:]` (`:313-318`). Replaces the literal strings "Google"/"Chat" in view text, tooltips, accessibility labels and menu titles, keeping Dia's originals for restore because "Dia writing its own word back over ours on every layout would otherwise relabel and relayout until AppKit aborts it" (`:82`). Reads `browser.context.preferences.getDefaultSearchEngine.name` (`:19`).

---

### 11. Cross-cutting patterns worth copying as ideas (own words)

1. Never remove or hide Dia's toolbar; make it transparent, non-hit-testable and out of the way, and let Dia keep laying it out. Removing it makes Dia reflow irreversibly (author's comment) and breaks popovers anchored to toolbar buttons.
2. Run after Dia's layout (`layout` / `viewWillLayout` / `setFrame:` hooks), and store "what Dia wanted" next to "what we set" on the view itself. This gives exact restore, lets later passes distinguish Dia's new value from our stale one, and lets verification compare the two.
3. Bound every frame fight (`DPMayAdjust`: 8 writes per view per run-loop turn, then give up for that turn and retry 0.1 s later).
4. Identify views by class name plus geometry, and read Swift ivars only by name with a nil check; every tweak declares the classes it needs and is switched off as "unavailable" when one is missing.
5. Each tweak has a `verify` that inspects the live view tree independently of its hooks.
6. Version differences are handled by structural probes (does this class exist, is this layer masked), not by Dia version numbers. No code in this slice reads Dia's version string.

---

### 12. Names catalogue (this slice)

#### Dia classes (mangled name; macro in `StdPatch/Dia.h`; one use site)
| Class | Use |
|---|---|
| `_TtC13NavigationBar17NavigationBarView` (DPDiaToolbar) | HideToolbar/HideToolbar.m:28; WindowCorners.m:362 |
| `_TtC13NavigationBar27NavigationBarViewController` (DPDiaToolbarController) | WindowControlsInSidebar/CornerGap.m:134 |
| `_TtC13NavigationBar16AssistantBarView` (DPDiaAddressField) | ShowAddressField.m:131; CornerGap.m:57; DestinationToggleEngineName.m:313 |
| `_TtC13NavigationBar13ToggleControl` (DPDiaToggleControl) | DestinationToggleEngineName.m:314 |
| `_TtC13NavigationBar26NavigationBarCapsuleButton` (DPDiaCapsuleButton) | StdPatch/Views.m:143 |
| `_TtC13NavigationBar14ReloadIconView` (DPDiaReloadIcon) | HideToolbar/LoadingProgress.m:11 |
| `_TtC13NavigationBar20LoadingIndicatorView` (DPDiaLoadingIndicator) | HideToolbar/ProgressColors.m:52,95 |
| `_TtC13NavigationBar31WebsitePermissionRequestPopover` | HideToolbar/Permission.m:58 |
| `_TtC18TabAdditionGallery39TabAdditionGalleryPopoverViewController` (DPDiaAddMenu) | HideToolbar/Permission.m:38 |
| `_TtC11BookmarkBar15BookmarkBarView` (DPDiaBookmarksBar) | HideToolbar/HideToolbar.m:29; Layout.m:31 |
| `_TtC11ContentPane15ContentPaneView` (DPDiaContentPane) | HideToolbar/HideToolbar.m:27 |
| `_TtC6Window20ContentContainerView` (DPDiaContentContainer) | EdgeToEdge/EdgeToEdge.m:469; Restyle.m:92-94 |
| `_TtC15TabPresentation24TabPaneDropContainerView` (DPDiaDropContainer) | EdgeToEdge/EdgeToEdge.m:466 |
| `_TtC5ARCUI11FlippedView` (DPDiaFlippedView) | EdgeToEdge/EdgeToEdge.m:470 |
| `_TtC15TabPresentation20WorkspacePlatterView` (DPDiaWorkspacePlatter) | EdgeToEdge/EdgeToEdge.m:468; SquareCorners.m:251 |
| `_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView` (DPDiaPaneFrame) | EdgeToEdge/Restyle.m:96-99 |
| `_TtC5ARCUI10ShadowView` (DPDiaShadowView) | EdgeToEdge/Restyle.m:95 |
| `_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView` (DPDiaPopover) | EdgeToEdge/Popover.m:43-44 |
| `_TtC15TabPresentation21WorkspacePeekHostView` / `_TtC15TabPresentation12PeekHostView` (1.59 / 1.60) | PeekURLBar.m:7; DragWindowFromPage.m:11 |
| `_TtC15TabPresentation27WorkspacePeekViewController` / `_TtC15TabPresentation18PeekViewController` | PeekURLBar.m:14 |
| `NewTabPage.NewTabPageContentView` (DPDiaNewTabPage) | HideToolbar/Layout.m:44 |
| `_TtC10TabSidebar17SidebarHeaderView` (DPDiaSidebarHeader) | HideToolbar/Layout.m:427; EdgeToEdge.m:471; HideTrafficLights.m:68 |
| `_TtC10TabSidebar17SidebarCornerView` (DPDiaSidebarCorner) | HideToolbar/HideToolbar.m:30; CornerGap.h:3 |
| `_TtC10TabSidebar26SidebarContainerFooterView` (DPDiaSidebarFooter) | HideToolbar/Layout.m:51; WindowCorners.m:8 |
| `_TtC5ARCUI21WindowStandardButtons` (DPDiaTrafficLights) | HideTrafficLights.m:8; Layout.m:340 |
| `_TtC6Window28FloatingSidebarContainerView` (DPDiaFloatingSidebar) | WindowCorners.m:360; WindowMaterial.m:272; CornerGap.m:135 |
| `_TtC6Window14PlatformWindow` (DPDiaWindow) | WindowCorners.m:358-359 |
| `_TtC6Window24PlatformWindowThemeFrame` (DPDiaWindowFrame) | WindowMaterial.m:271 |
| `_TtC15WindowTreatment24WindowBackgroundBaseView` (DPDiaWindowBackgroundTile) | WindowCorners.m:361; WindowMaterial.m:273 |
| `_TtGC5ARCUI25WindowFrameBackgroundViewC15WindowTreatment24WindowBackgroundBaseView_` (DPDiaWindowBackground) | WindowCorners.m:220,262 |
| `_TtC15WindowTreatment31WindowBackgroundOverlayTintView` (DPDiaWindowTint) | WindowMaterial.m:88 |
| `_TtC5ARCUI19BackgroundColorView` (DPDiaColorView) | HideToolbar/PlainTab.m:81; WindowMaterial.m:93 |
| `_TtC5ARCUI12GradientView` (DPDiaGradientView) | tests/window-patches.m:146 (WindowMaterial fixture) |
| `_TtC5ARCUI16ViewHoverTracker` (DPDiaHoverTracker) | ShowAddressField.m:128-130 |
| `_TtC5TabUIP33_903BE4B7F5DFD8B21A7A465D1A9EF8E412TabShapeView` (DPDiaTabShape) | HideToolbar/PlainTab.m:7 |
| `_TtCC8TabStrip31TabStripContainerViewControllerP33_466228EC43BE4F33691D8E9BB7BFDE208RootView` (DPDiaTabStrip) | HideToolbar/PlainTab.m:9; WindowCorners.m:8 |
| `_TtC5TabUI7TabView` (DPDiaTabView) | HideToolbar/PlainTab.m:28 |
| `_TtC10StatusText14StatusTextView` (DPDiaStatusText) | HideLinkAddress.m:3 |
| `_TtC11Preferences38SidebarPreferencesWindowViewController` (DPDiaSettingsController) | KeepWindowsActive.m:24 |
| `ArcWebContents` (DPDiaWebContents) | HideToolbar/LoadingProgress.m:71-72 |
| `ArcBrowser` (DPDiaBrowser) | DestinationToggleEngineName.m:330 |
| `WebContentsHostView` (plain ObjC, Chromium side) | DragWindowFromPage.m:20,65 |
| `DelayedHoverTracker` (name from a comment only; class of AssistantBarView.hoverTracker) | ShowAddressField.m:6 |

#### Dia selectors hooked or called
| Selector | On | Site |
|---|---|---|
| `layout` | ContentPaneView | HideToolbar.m:27 |
| `hitTest:` | NavigationBarView, BookmarkBarView, SidebarCornerView | HideToolbar.m:28-30 |
| `layout`, `viewDidMoveToWindow` | SidebarHeaderView | Layout.m:427-429; EdgeToEdge.m:471; HideTrafficLights.m:68 |
| `setFrame:` | class of the header's lights row (lazy) | Layout.m:352 |
| `showRelativeToRect:ofView:preferredEdge:` | NSPopover; WebsitePermissionRequestPopover | Permission.m:52,60; DestinationToggleEngineName.m:315 |
| `popoverDidClose:` | WebsitePermissionRequestPopover | Permission.m:61 |
| `setIsLoading:`, `setLoadProgress:` | ArcWebContents | LoadingProgress.m:71-72 |
| `visibility`, `hasFocus` | ArcWebContents (called) | LoadingProgress.m:19-20 |
| `drawInMTKView:` | LoadingIndicatorView | ProgressColors.m:95 |
| `setFragmentBytes:length:atIndex:` | Metal render encoder class | ProgressColors.m:104 |
| `updateLayer` | BackgroundColorView; ToggleControl; WindowBackgroundBaseView; ContentContainerView; PaneFrameView | PlainTab.m:81; DestinationToggleEngineName.m:314; WindowMaterial.m:273; Restyle.m:93,98 |
| `mouseEntered:`, `mouseMoved:`, `mouseExited:` | ViewHoverTracker | ShowAddressField.m:128-130 |
| `layout` | AssistantBarView | ShowAddressField.m:131; DestinationToggleEngineName.m:313 |
| `viewWillLayout` | NavigationBarViewController | CornerGap.m:134 |
| `setFrame:` | ContentContainerView; FlippedView; WindowBackgroundBaseView | EdgeToEdge.m:469-470; WindowCorners.m:361 |
| `layout`, `viewDidMoveToWindow` | ContentContainerView; PaneFrameView; ShadowView (`layout` only) | Restyle.m:92-99 |
| `setFrame:`, `setFrameOrigin:`, `layout` | DynamicPopover RootView | Popover.m:43-44; DestinationToggleEngineName.m:316 |
| `becomeKeyWindow`, `orderWindow:relativeTo:` | PlatformWindow | WindowCorners.m:358-359 |
| `layout` | FloatingSidebarContainerView; NavigationBarView; tab strip RootView; SidebarContainerFooterView; PlatformWindowThemeFrame; StatusTextView | WindowCorners.m:360-364; WindowMaterial.m:271-272; CornerGap.m:135; HideLinkAddress.m:5 |
| `addAnimation:forKey:`, `setShadowPath:` | CALayer (app-wide, lazy) | WindowCorners.m:255-256 |
| `setPath:` | CAShapeLayer (app-wide, lazy) | WindowCorners.m:257 |
| `_hasActiveAppearance`, `hasKeyAppearance` | NSWindow | KeepWindowsActive.m:108-109 |
| `popUpMenuPositioningItem:atLocation:inView:`, `+popUpContextMenu:withEvent:forView:` | NSMenu | DestinationToggleEngineName.m:317-318 |
| `context`, `preferences`, `getDefaultSearchEngine`, `name` | ArcBrowser chain (called) | DestinationToggleEngineName.m:19 |
| `didClickAskButton:` | action of the toolbar chat capsule button | StdPatch/Views.m:144 |

#### Private AppKit / QuartzCore API used
`-[NSWindow _cornerRadius]`, `_setCornerRadius:`, `_updateWindowCornerMask`, `_cornerMaskChanged` (WindowCorners.m:12,48-49); `-[NSWindow _setShadowParameters]`, `-[NSView _windowChangedKeyState]` (KeepWindowsActive.m:47,59); `-[CALayer cornerRadii]`, `setCornerRadii:`, `_usesCornerRadii` (SquareCorners.m:14,24,123); `NSGlassEffectView`, KVC `_variant`, `cornerRadius` (WindowMaterial.m:31,151,164); `swift_retain` / `swift_release` via dlsym (ShowAddressField.m:14-15).

#### Swift stored properties read or written by name
| Ivar | Owner | Site |
|---|---|---|
| `cornerRadius` (CGFloat, written) | ContentContainerView (or nearest ancestor that has it) | EdgeToEdge.m:93,99,148,159 |
| `isLoading` (Bool, read) | ReloadIconView | LoadingProgress.m:12 |
| `hoverTracker` (object) | AssistantBarView | ShowAddressField.m:25 |
| `isHoverActive`, `isIncidentalHover` (Bool, written), `onUpdate` (closure, called) | DelayedHoverTracker | ShowAddressField.m:37,43-44 |
| `isHovered` (Bool, written), `view` (weak, read) | ViewHoverTracker | ShowAddressField.m:43,61 |
| `shouldDisplayWindowControls`, `isLeadingControlsHidden` (Bool) | SidebarHeaderView (seen only in a test fixture; used by Window Controls in Sidebar, outside this slice) | tests/window-patches.m:233-237 |

#### Notifications observed (all AppKit; no Dia-specific notification appears in this slice)
`NSWindowDidResignKeyNotification`, `NSApplicationDidResignActiveNotification` (Hover.m:38-39); `NSWindowDidUpdateNotification` (Hover.m:140); `NSPopoverDidCloseNotification` (Permission.m:53); `NSWindowWillEnterFullScreenNotification`, `NSWindowDidEnterFullScreenNotification`, `NSWindowWillExitFullScreenNotification`, `NSWindowDidExitFullScreenNotification` (Restyle.m:102-103; WindowCorners.m:366-367); `NSWindowDidBecomeKeyNotification` (KeepWindowsActive.m:111); DiaTweaks' own `DPPatchesDidChange` (LoadingProgress.m:73).

#### Accessibility labels, tooltips, literal UI strings matched
"Toggle sidebar" (accessibility label of the sidebar toggle button; CornerGap.m:42); "Chat with this tab" (label/tooltip of the Ask button), "chat fill" (label of its icon) (StdPatch/Views.m:142-146); "Google", "Chat" (destination toggle text; DestinationToggleEngineName.m:7-8); "Click to toggle between Chat and Google" (onboarding tooltip sentence, quoted in a comment; DestinationToggleEngineName.m:108); "Unpin" (tab context-menu item title; StdPatch/Views.m:312).

#### DiaTweaks defaults keys (domain `com.diapatches`) in this slice
`hideToolbar`, `revealToolbarOnHover`, `showToolbarOnNewTab`, `showToolbarWithSidebar`, `showToolbarWithTopTabs`, `toggleToolbarVisibility`, `toggleToolbarShortcut`, `keepBookmarksBar`, `showLoadingProgress`, `loadingProgressColor`, `plainSelectedTab`, `showAddressField`, `hidePeekURLBar`, `hideLinkAddress`, `destinationToggleEngineName`, `edgeToEdge`, `fullScreenOnly`, `squareSidebarCorners`, `windowCorners`, `windowCornerRadius`, `dragWindowFromPage`, `windowMaterial`, `windowMaterialChoice`, `hideTrafficLights`, `keepWindowsActive`.

#### Constants about Dia's layout
Page padding 6 pt (1.61) / 5 pt (1.62) (EdgeToEdge.m:6,59-60); container reports radius 10, pane clips 12 (1.62) (EdgeToEdge.m:111); default AppKit window radius assumed 16 (WindowCorners.m:5); traffic-light corner inset 14 pt (StdPatch/StdPatch.h:178); pinned-tabs left inset 6 pt (HideTrafficLights.m:5); docked chat min width 320 pt (ChatCard.m:15); `ArcWebContents.visibility == 2` means visible (LoadingProgress.m:4).

#### Not confirmed
- Whether any of these names still exist in Dia 1.63.0 (not checked against the installed app in this slice).
- The real class name and module of `DelayedHoverTracker`.
- How AssistantBarView stores/display the URL or title; no code in the repo reads it.
- Whether the NavigationBarView or AssistantBarView survives being moved to another superview; no code attempts it.

## B3 — Sidebar tweaks, Little Dia, Turn Off AI

Paths are relative to the DiaTweaks repo. `P/` = `src/dylib/Patches/`. `Dia.h` = `src/dylib/StdPatch/Dia.h` (the `DPDia…` macros map to the mangled class names listed in the catalogue at the end). Everything under "Facts" was read in the source; "Inference" is my reading. Nothing was run; nothing was checked against Dia 1.63.0 itself.

---

### 0. Cross-cutting findings (most useful for our design)

#### 0.1 Sidebar view hierarchy, as the code reveals it

Facts:

- **`_TtC10TabSidebar30SidebarContainerViewController`** (`DPDiaSidebarController`) owns the sidebar. Its `view` is the sidebar container; tweaks hook its `viewWillLayout` (P/CompactSidebarHeader/CompactSidebarHeader.m:172) and `viewDidLayout` (src/dylib/StdPatch/HideHosts.m:78, P/SidebarGrain/SidebarGrain.m:43).
- The controller's `view` has, as **direct subviews**, a `_TtC10TabSidebar17SidebarHeaderView` (header), a `_TtC10TabSidebar26SidebarContainerFooterView` (footer), and other sibling views that sit between them (the tab list area). Evidence: `DPSubview(sidebar, DPDiaSidebarHeader)` (CompactSidebarHeader.m:21,121), `DPSubview(sidebar, DPDiaSidebarFooter)` (HideHosts.m:40), and the sibling loop at CompactSidebarHeader.m:137-144 / HideHosts.m:57-61.
- The sidebar container view is **flipped** (y grows downward): code requires `sidebar.isFlipped` before doing frame arithmetic (HideHosts.m:42; CompactSidebarHeader.m:187). The sibling directly below the header is recognised by `NSMinY(frame) == NSMaxY(headerFrame)` (CompactSidebarHeader.m:123); the sibling directly above the footer by `NSMaxY(sub.frame) == NSMinY(footer.frame)` (HideHosts.m:58).
- Dia lays these children out by calling **`setFrame:`** on them (frame-based, not Auto Layout), from the controller's layout pass. Evidence: Compact Sidebar Header works purely by rewriting the rect passed to `setFrame:` of the header and of each sibling (CompactSidebarHeader.m:100-132), with a comment that doing it in `setFrame:` rather than after layout avoids a second pass "that jitters during resize" (line 115).
- **Header contents**: the header holds an `NSStackView` row (`DPHeaderRow`, P/WindowControlsInSidebar/CornerGap.m:16-20; `DPSubview(header, "NSStackView")`, CompactSidebarHeader.m:22). That row contains the traffic lights view `_TtC5ARCUI21WindowStandardButtons` and the sidebar toggle button (accessibility label `"Toggle sidebar"`, P/HideSidebarButton/HideSidebarButton.m:9; CornerGap.m:41-42). The "Recent tabs" button (label `"Recent tabs"`, P/HideRecentTabsButton/HideRecentTabsButton.m:3) lives in the header or in the top tab strip (its `.classes` gate names both, line 13). The traffic lights' parent row may be a different view than the header itself (`row != header`, CompactSidebarHeader.m:49).
- **Header height**: tests model it as 50 pt tall (`NSMakeRect(0, 550, 128, 50)`, tests/hide-sidebar-button.m:75; tests/sidebar-tab-bugs.m:1494) with the buttons row at `(18, 7, 104, 34)` "as measured in Dia 1.60" (tests/sidebar-tab-bugs.m:1496). Compact Sidebar Header trims 10 pt off it (`DPHeaderTrim = 10`, CompactSidebarHeader.m:5). Target close-button inset is 14 pt from the window's top-left (`DPTopTabsButtonInset`, src/dylib/StdPatch/StdPatch.h:178).
- **Two headers since Dia 1.60**: "Dia 1.60 draws the window buttons and sidebar toggle in a second 50 pt header over the sidebar's corner" (tests/sidebar-tab-bugs.m:1489). That second `SidebarHeaderView` is a child of **`_TtC10TabSidebar17SidebarCornerView`** (`DPIsCornerHeader`, P/WindowControlsInSidebar/CornerGap.h:3). The corner view is a sibling of `_TtC6Window20ContentContainerView` under a common parent (`DPSubview(self.superview, DPDiaSidebarCorner)` from a ContentContainerView, CompactSidebarHeader.m:161). Dia re-uses the corner header when the sidebar slides away and does **not** re-lay it out when the sidebar opens/closes (comments at CompactSidebarHeader.m:156 and WindowControlsInSidebar.m:82), so tweaks force `needsLayout` from a `ContentContainerView setFrame:` hook.
- **Sidebar open/closed detection** has no model hook: it is geometric. The sidebar is "closed" when no visible `ContentContainerView` has its left edge at or right of the corner view's right edge (CornerGap.h:5-15).
- **Floating sidebar** (hover-revealed overlay when the sidebar is hidden): `_TtC6Window28FloatingSidebarContainerView`; a `SidebarHeaderView` can be a descendant of it (`DPInFloatingSidebar`, CornerGap.m:10-14). Hooked selector: `layout`.
- **Tabs-at-top vs sidebar** detection: a window has vertical tabs iff a `SidebarHeaderView` or `SidebarContainerFooterView` exists in its content view (P/HideToolbar/Layout.m:49-53; src/dylib/StdPatch/Views.m:113-120).
- **Footer**: `SidebarContainerFooterView` contains `_TtC10TabSidebar17SpaceSwitcherView` (HideHosts.m:8) plus buttons; the switcher has Swift property `itemViews` (dictionary keyed by space id) whose values are `_TtC10TabSidebar21SpaceSwitcherItemView` with `isSelected`; the switcher's superview has `focusedSpaceID` (P/SidebarGrain/GrainSettings.m:55-58). If every footer item is hidden, StdPatch hides the footer and grows the sibling above it (HideHosts.m:38-68).
- **Tab list**: `_TtC7TabList11TabListView` (`DPDiaTabList`) contains (as a descendant, inside a scroll view) `_TtCC7TabList11TabListView14CollectionView` (an `NSCollectionView` subclass) whose layout is `_TtC7TabList27TabListCollectionViewLayout`. Evidence: walking `layout.collectionView` superviews up to `TabListView` (P/CompactTabRows/CompactTabRows.m:46-47), `enclosingScrollView` (line 59), `DPFindView(tabList, … DPDiaTabListCollection)` (line 232).
  - Layout ivars: `contentHeight` (a Swift `Double`, read/written raw by offset; CompactTabRows.m:73, P/CollapsePinned/CollapsePinned.m:222). The layout "builds a cache of attribute objects in prepareLayout and its own code reads that cache directly" (tests/sidebar-tab-bugs.m, comment above the fake layout; CollapsePinned.m:218), so tweaks mutate the cached `NSCollectionViewLayoutAttributes` objects in place after `prepareLayout`.
  - TabListView ivar `onPreferredHeightUpdated` (a Swift closure, two words: function + context; CompactTabRows.m:48) and selector `scrollViewDidScroll` (CollapsePinned.m:212).
  - TabListView Swift chain `viewModel` → `delegate` → `spaceID` gives the profile/space id of a list (CollapsePinned.m:19); `viewModel` → `presenter` leads to tab-list controllers (src/dylib/Commands/GroupTabs/Selection.m:124).
  - Section 0 of the collection view holds the pinned rows followed by one thin "line" item (< 20 pt high) separating pinned from unpinned (CollapsePinned.m:157-170). A folder's first row starts 3 pt up into its header (CompactTabRows.m:96).
  - Row heights: 37 pt before Dia 1.57 ("as short as before Dia 1.57", CompactTabRows.m:484; `DPOldRowHeight = 37`, line 7); current Dia rows are taller (the tweak cuts the difference). Tests use 44 and 51 pt rows (tests/view-reuse-layout.m:796,869).
  - Other row classes: `_TtC5TabUI7TabView` (tab row), `_TtC5TabUI15TabDockItemView` (pinned icon tile), `_TtC5TabUI16TabGroupCellView` / `_TtC5TabUI12TabGroupView` / its private `HeaderView` and `ContainerBackgroundView` (folders), `_TtC7TabList20TabListSeparatorView`, `_TtC7TabList14NewTabCellView` (the "New Tab" row), `_TtC5TabUIP33_…12TabShapeView` (the selected-tab shape), `_TtC10TabSidebar15LibraryCellView` (Chats row).
- Other sidebar roots named in Dia.h but **not used by the tweaks in this section** (the optional Delete Profile tweak hooks `menuForEvent:` on both; see C.ii): `_TtC10TabSidebar15SidebarRootView` (Dia.h:22) and `_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView` (Dia.h:23). Their exact position in the tree is not confirmed by the files I read.

Inference — where to put a custom address view at the top of the sidebar:

1. Add our view as a direct subview of `SidebarContainerViewController.view`, just under the header, and make room for it the way Compact Sidebar Header does in reverse: hook `setFrame:` on the classes of the header's siblings and push down / shorten the sibling whose `minY == header.maxY` by our view's height. Keep it placed from a `viewDidLayout`/`viewWillLayout` hook on the controller. This is the same mechanism DiaTweaks ships and tests, so it is known to hold against Dia's frame-based layout. Caveats seen in the code: classes of the siblings are discovered at runtime and hooked per class (CompactSidebarHeader.m:134-145), so unrelated instances of the same class must be filtered with an associated-object flag; a per-turn adjust limit (`DPMayAdjust`, Views.m:181) is used to stop fights with Dia's layout.
2. Alternative with less layout risk: insert into the collection view itself, as Collapse Pinned Tabs does with its "Pinned" header (adds an `NSView` subview to the `CollectionView`, shifts every cached attribute down by the header height, adds to `contentHeight`, and hooks `hitTest:` so the header receives clicks; CollapsePinned.m:148-190, 220-239, 302-307). Downside: it scrolls with the tabs, and it needs four layout hooks plus drag-point translation.
3. The floating sidebar and the 1.60 corner header are separate instances; anything we add must handle both, and the corner header when the sidebar is closed.

#### 0.2 Sidebar width

Facts: nothing in the code sets the sidebar width through an Objective-C or Swift API. The only control is **Narrower Sidebar**, which patches a hard-coded minimum (190 pt → 164 pt) in Dia's main executable machine code (tweaks/NarrowerSidebar/NarrowerSidebar.m:9-11). No width property, defaults key or notification is named anywhere in scope.

Inference: Dia clamps the user's drag to a minimum in compiled Swift; the width itself is presumably user-resizable and persisted by Dia. Could not confirm where.

#### 0.3 Click interception in the sidebar

Facts:

- **Dia already has a background double-click handler on the tab list**: `-[_TtC7TabList11TabListView handleBackgroundDoubleClick:]`, taking an `NSGestureRecognizer` (CollapsePinned.m:408-414, 484; tests/view-reuse-layout.m:452). Three places hook it:
  - Collapse Pinned swallows it when the click lands on its own "Pinned" header (CollapsePinned.m:408-414).
  - `P/CommandBar/CommandBar.m:1117-1120` (see B1): when "Open New Tabs in Command Bar" is on, the hook calls its own `DPClickedNewTab(window)` and only falls through to Dia if that declines. So with that tweak, **double-clicking empty tab-list space already opens the command bar instead of a new tab page**.
  - `P/CommandBar/AutoPip.m:39-42` uses it as a "user asked for a new tab" signal.
- Inference from the above: Dia's stock behaviour for a double-click on empty tab-list space is "new tab" (the tweak treats it exactly like the New Tab button and the + button). The receiver of clicks on empty space **below the tabs** is therefore the `TabListView`'s gesture recognizer (the collection view fills the list and has no item there). Not confirmed: whether the recognizer is attached to `TabListView`, its scroll view, or the `CollectionView`; and whether empty space in the header/footer (outside the tab list) triggers anything.
- `hitTest:` on the `CollectionView` is hooked by Collapse Pinned (CollapsePinned.m:302-307, 478) and Tidy Tabs (P/TidyTabs/Separator.m:199-209) to route clicks to views they added inside the list.
- `mouseDown:` / `mouseDragged:` / `mouseUp:` are hooked on `TabGroupCellView` and the folder `HeaderView` (P/KeepFoldersOpen/KeepFoldersOpen.m:192-200) — observation only, always calling through.
- `-[_TtC7TabList14NewTabCellView mouseDown:]` and `-[_TtC10TabSurface16TabSurfaceButton mouseDown:]` are hooked by the command-bar tweak (CommandBar.m:1107-1115) — see B1.
- Local event monitors (`+[NSEvent addLocalMonitorForEventsMatchingMask:handler:]`, wrapped by `DPSyncMonitor`, StdPatch.h:85-93):
  - Sidebar Grain: right-mouse-down; it hit-tests the sidebar host, lets the event through if it lands on a collection item or control, otherwise shows its own menu merged with Dia's (`menuForEvent:`) (P/SidebarGrain/SidebarGrain.m:50-58; GrainMenu.m:103-125). This is the working model for "is this click on empty sidebar space": `[collection indexPathForItemAtPoint:]` returning nil.
  - Little Dia "over" mode: any mouse-down in the covered main window closes the little window and swallows the event (P/LittleDia/Over.m:57-64).
  - Little Dia Tab Links: left-mouse-down, records the hovered link (P/LittleDia/TabLinks.m:118-125).
  - Mouse Back/Forward: other-mouse and swipe (tweaks/MouseBackForward/MouseBackForward.m:63-73).
  - Turn Off AI and Little Dia Escape: key-down monitors.
- Drag-and-drop on the list: `draggingEntered:`, `draggingUpdated:`, `draggingExited:`, `prepareForDragOperation:`, `performDragOperation:` on `TabListView`, with an `NSProxy` standing in for `NSDraggingInfo` to translate the pointer (CompactTabRows.m:146-257; CollapsePinned.m:349-406). Dia's drag preview lives in a window whose class name contains `ArcDraggingWindow`; Dia's `ArcDraggingInfo` asks `draggingDestinationWindow` before `draggingLocation` (CompactTabRows.m:178, 201).
- Context menus of tab rows are obtained by synthesising a right-mouse-down and calling `menuForEvent:` on the tab view (src/dylib/StdPatch/Views.m:218-223); item title `"Unpin"` distinguishes pinned rows (Views.m:312).

#### 0.4 How Little Dia reads/navigates pages (the reusable part for an Arc-style address field)

Facts (all reached through Objective-C selectors on Chromium-bridge classes; no Swift symbols):

- Page object = `ArcWebContents` (`DPDiaWebContents`). Selectors used: `url` (NSURL), `title` (NSString), `canGoBack`, `canGoForward`, `navigationController`, `nativeView` (NSView), `visibility`, `setVisibility:`, `hasFocus`, `zoomFactor` / `setZoomFactor:`, `print`, `rootBackgroundColor` and `themeColor` (objects with `r`,`g`,`b`,`a`), `sessionId`, `clone` (P/LittleDia/Window.m:54-59; Address.m:59-67; Bar.m:32-41; Shortcuts.m:34-36,73; tweaks/MouseBackForward/MouseBackForward.m:11; src/dylib/Commands/GroupTabs/Tracking.m:8,137).
- Navigation = `ArcWebContentsNavigationController`, from `[page navigationController]`: `goBack`, `goForward`, `reload`, `reloadWithoutCache`, and **`load:initiatorOrigin:`** (NSURL, nil) to navigate to a URL (P/LittleDia/Navigate.m:5-13, 28-29; Shortcuts.m:22-23).
- Typed text → URL is decided by DiaTweaks' own parser (`DPAddressURL`, src/dylib/StdPatch/TypedURL.m); non-URL text is sent as a search via the helper extension (`chrome.search.query`), or for the launcher via the profile's default engine template: `[browser context]` → KVC `preferences` → `getDefaultSearchEngine` → KVC `url` containing `{searchTerms}` (P/LittleDia/Launcher.m:207-221).
- Browser object = `ArcBrowser` (`DPDiaBrowser`). Selectors: `context`, `type` (value 2 = popup; Window.m:160), `setDelegate:`, `setWindow:`, `createWebContents:`, `takeOwnershipOfWebContents:`, `triggerExtensionOmniboxInput:inputText:disposition:` (Tracking.m:131-134; Extension.m:137,195). `[browser context]` is `ArcBrowserContext` with `userVisibleName`, `id` (which has `isIncognito`, `directoryBasename`), `extensions` (which has `isExtensionSystemReady`, `getExtensionInfo:` → `enabled`), and KVC `preferences`.
- Browser delegate = `_TtC3ADK15ChromiumBrowser` (`DPDiaBrowserDelegate`): `browser:didCreateNewWebContents:isActive:`, `browser:didRestoreWebContents:withSessionId:`, `browser:getAllTabGroupsWithCompletion:` (Window.m:262; Tracking.m:135-136, 102).
- Page delegate = `_TtC3ADK18WebContentChromium` (`DPDiaWebContent`, "A Swift class: look it up after launch", Dia.h:125 — it is hooked inside `DPOnLaunch`): `webContents:decidePolicyForNavigationAction:` (returns a disposition; action has KVC `navigationDisposition`, `navigationType`, `url`), `webContents:didChangeStatusText:`, `webContents:willShowContextMenu:withElement:` (element has KVC `linkURL`), `webContents:didCreateNewWebContent:targetURL:disposition:` (Window.m:264; TabLinks.m:130-131; LinkMenu.m:79; Tracking.m:139).
- Disposition enum is Dia's own numbering: 0 ignore, 1 current tab, 2 foreground tab, 3 background tab, 5 new window, 6 popup, 9 split view, 11 peek (Dia.h:138-139).
- **No change notifications**: "The page has no change notifications that reach here, so the bar looks at it a few times a second" — in fact a 1 s repeating `NSTimer` re-reads `url`/`title`/`canGoBack` (P/LittleDia/Bar.m:250, 314-323). No KVO on `ArcWebContents` is used anywhere in this slice (but Native Peek, outside this slice, does register KVO on `ArcWebContents` for `selectedText`, `isLoading`, `url`, `title`, `favicon`: `src/dylib/Patches/NativePeek/NativePeek.m:696-700`).
- There is **no direct "browser → active page" selector used**. DiaTweaks keeps its own weak tables (browser ↔ window ↔ contents ↔ delegate) filled from the hooks above (Tracking.m:118-139), and finds the front browser by matching windows plus the window controller chain `windowController` → `viewModel` → `delegate` → `committedFocusedBrowserContextID` → `profileID` → `directoryBasename` (Tracking.m:78-82). For main-window tabs it also reads Dia's AppleScript model: `NSApp.delegate` KVC `appleScriptWindows` → each has `appleScriptTabs` (objects with `URL`, `title`, `isPinned`), `appleScriptProfiles` (objects with `name`), `windowId` (P/LittleDia/Profile.m:3-22, 62; TabLinks.m:21-25; P/TidyTabs/Tabs.m:28-37).
- Creating windows/tabs is **not** done through native calls. Little Dia ships a tiny MV3 extension (written to `~/Library/Application Support/DiaPatches/little-dia-<hash>/`, loaded with `--load-extension=`) with an omnibox keyword `diatweaks-little-dia`; native code sends it JSON by calling `-[ArcBrowser triggerExtensionOmniboxInput:inputText:disposition:]` with the extension id (SHA-256 of the folder path, a–p encoded) (P/LittleDia/Extension.m:6-45, 75-86, 188-197). The worker then calls `chrome.windows.create({type:'popup',…})`, `chrome.tabs.move`, `chrome.search.query`. Opening in another profile uses AppleScript against Dia itself: `tell application id … to tell window id … to focus (make new tab at end of tabs of profile N with properties {URL:…})` (Profile.m:61-73). Fallback "open as tab" is re-posting the GetURL Apple event or `NSWorkspace openURLs:withApplicationAtURL:` (Route.m:113-126, 159-162).
- Comment: "Chromium crashes on input for an extension that isn't loaded and on, as after it's turned off in Extensions" (Extension.m:171) — hence the readiness checks before every send.

Inference for our address-in-sidebar feature: reading the current URL/title of the selected tab and navigating it are both feasible through `ArcWebContents` + `ArcWebContentsNavigationController`, but we would need our own "which page is frontmost in this window" tracking (hooks on `ArcBrowser`/`ChromiumBrowser` as above, or `setVisibility:` + `nativeView.window` as Mouse Back/Forward does), and polling or a hook to learn about URL changes.

---

### 1. Compact Tab Rows

- Patch: key `compactTabRows`, choice key `compactTabRowsSize` (`compact` default | `small`), section "Sidebar & Tab Bar" (P/CompactTabRows/CompactTabRows.m:479-494). ~495 lines.
- `.classes`: TabListCollectionViewLayout, CollectionView, TabListView, TabGroupCellView, TabGroupCellView.ContainerBackgroundView, TabShapeView, FeatheredTruncatingLabel, FeatheredTransitioningLabel (line 490).
- Hooks (lines 411-420): `prepareLayout` on the layout; `layout` on TabGroupCellView, TabShapeView, FeatheredTruncatingLabel; `draggingEntered:`, `draggingUpdated:`, `prepareForDragOperation:`, `performDragOperation:` on TabListView.
- Ivars read/written raw: layout `contentHeight`; TabListView `onPreferredHeightUpdated` (Swift closure called with `swiftcall` + `swift_context`, retaining the context via `swift_retain`/`swift_release` found with `dlsym`, lines 42-61); TabShapeView `shape` (enum byte, 0 = the shape it handles), `$__lazy_storage_$_shapeLayer`, `$__lazy_storage_$_gradientBorderMaskLayer`, `$__lazy_storage_$_shadowLayer`, `horizontalShadowOutsets`, `bottomShadowMaskLayer`, `rimHighlightView` (whose own ivars `path` and `$__lazy_storage_$_shapeLayer` are also written) (lines 366-406).
- Technique: after Dia's `prepareLayout`, fetch Dia's own attributes via the un-hooked IMP (`DPDiaIMP`), find the modal row height, and shrink/shift every cached attribute so rows are 37 pt (or 30 pt "small"); reduce `contentHeight`; call Dia's height callback so folder cards resize. Drag points are mapped back to Dia's coordinates through a proxy `NSDraggingInfo`. Small mode also shrinks row title fonts by 1 pt and re-fits the selected-tab shape path.
- Safety: `.verify` checks row height, shape clipping and font size (lines 446-470); `DPMayAdjust` guards frame/font writes; `DPOverride`/`DPDiaValue` remember Dia's original value so off restores exactly; no-ops when ivars are missing.
- Failure modes: an ivar rename → silently no effect (verify then reports); a change of ivar *type/layout* (e.g. `contentHeight` no longer a Double, closure layout change) → memory corruption or crash. Calling a Swift closure by hand is the riskiest part.
- Fragility: high. Depends on private Swift ivar names including compiler-generated lazy-storage names, on Dia reading its cached attributes directly, and on pinned-row geometry.
- Version notes: "as before Dia 1.57" (line 484); "TabShapeView clamps its path to 30 pt tall even inside a 27 pt Small row" (line 362).

### 2. Compact Sidebar Header

- Patch: key `compactSidebarHeader` (P/CompactSidebarHeader/CompactSidebarHeader.m:200-212). ~212 lines.
- `.classes`: SidebarContainerViewController, SidebarHeaderView, WindowStandardButtons.
- Hooks (lines 165-175): `setFrame:` on ContentContainerView; `viewWillLayout` on the sidebar controller; `layout` and `setFrame:` on SidebarHeaderView; plus `setFrame:` hooked **dynamically** on the runtime class of every other direct subview of the sidebar (lines 134-145) and on the class of the row holding the traffic lights (lines 46-58).
- Technique: shrink the header's frame height by 10 pt inside `setFrame:`, and move the sibling that starts at the header's bottom up by 10 pt and make it 10 pt taller; move the window-buttons row so the close button sits 14 pt from the window corner (same place Dia puts it with top tabs). Dia's intended frames are stored in associated objects so they can be restored.
- Safety: `.verify` compares trimmed height and close-button position (lines 184-198); `DPMayAdjust`; up to 8 delayed re-layouts (250 ms apart) if the close button is not yet where expected (lines 90-97); skipped in full screen; skipped for the corner header when the sidebar is closed.
- Failure: if Dia stops using `setFrame:` for these children (e.g. moves to constraints), nothing happens and verify fails. Dynamic class hooking means an unrelated view of the same class gets the hook too (filtered by an associated flag).
- Version notes: "trimming 1.60's corner header just drops its buttons" (line 101); "Also 1.60's corner header" (line 180); tests/sidebar-tab-bugs.m:1489-1496 (issue #644, Dia 1.60).
- Fragility: medium-high (geometric coupling to Dia's layout order).

### 3. Collapse Pinned Tabs

- Patch: key `collapsePinned`, group `pinnedTabs`; per-space state in DiaTweaks' defaults array `collapsedPinned` (P/CollapsePinned/CollapsePinned.m:7, 490-503). ~503 lines.
- `.classes`: CollectionView, TabListCollectionViewLayout.
- Hooks (lines 473-488): layout `prepareLayout`, `layoutAttributesForItemAtIndexPath:`, `layoutAttributesForElementsInRect:`, `collectionViewContentSize`; CollectionView `hitTest:`; TabListView `draggingEntered:`, `draggingUpdated:`, `draggingExited:`, `prepareForDragOperation:`, `performDragOperation:`, `handleBackgroundDoubleClick:`; observer for `NSWindowDidDeminiaturizeNotification`.
- Reads: `viewModel.delegate.spaceID` on TabListView (line 19); layout ivar `contentHeight` (line 222); selector `scrollViewDidScroll` on TabListView (line 212).
- Technique: adds its own flipped `NSView` ("Pinned" header, 28 pt) as a subview of the collection view at the top of section 0; shifts all cached attributes down by 28 pt (or, when folded, up by the pinned block's height and hides pinned rows with alpha 0); fold/unfold animates with `performBatchUpdates:`. Drops onto the header/folded band are refused; hovering a drag over the folded header for 0.6 s springs it open.
- Safety: `.verify` (lines 457-471); each attribute carries the shift already applied so repeated passes are idempotent; "Dia can rebuild its cache without our hooks" is detected by checking the first item (line 207-208).
- Fragility: high (same cached-attribute dependency as Compact Tab Rows, plus index assumptions: section 0 = pinned rows then a separator line < 20 pt).

### 4. Narrower Sidebar (optional/"local" tweak in `tweaks/`)

- Patch: key `narrowerSidebar` (tweaks/NarrowerSidebar/NarrowerSidebar.m:83-95). 95 lines. `.classes`: SidebarContainerViewController (only as a "has sidebar" gate).
- Technique: **in-memory code patch**. Scans the `__TEXT,__text` section of the main executable (first `MH_EXECUTE` image) for a 4-instruction ARM64 sequence that materialises the double 190.0 and clamps with it; requires exactly one match; rewrites the first two instructions so the constant is 164.0 (lines 9-11, 13-34). Write path: `mach_vm_protect` to RW with `VM_PROT_COPY`, `memcpy`, `sys_icache_invalidate`, protect back to RX, roll back on failure (lines 41-55).
- Safety: if the signature is not found exactly once, the patch marks itself `unavailable` and logs (lines 68-75); verify compares the bytes (77-81). No version table — pure byte signature. ARM64 only (no x86 path).
- Failure: signature not found → tweak off (benign). A false unique match elsewhere → would corrupt unrelated code (mitigated only by the uniqueness test and the 4-word length).
- Fragility: very high across Dia builds (any recompilation can change register allocation).

### 5. Open Sidebar Instantly (optional tweak in `tweaks/`)

- Patch: key `openSidebarInstantly` (tweaks/OpenSidebarInstantly/OpenSidebarInstantly.m:135-146). 146 lines. No `.classes`.
- Technique: code patch again. A 27-word masked signature (branch offsets masked out) locates two compare instructions; they are rewritten so Dia's edge-hover state check passes at "> .none (0)" instead of `.hasLingered (2)` / `.hasStopped (3)` (comment lines 10-11). Searches first near word offset `0x18f0000` ± `0x40000`, then the whole text section; needs exactly one match (lines 65-71).
- Reveals: the hover-to-reveal logic is in the main binary and uses `ARCUI.MouseListener` with a shared 0.08 s delay "which also drives pinned-tab cards and folder popovers" (line 11).
- Safety: unavailable + auto-off + notification if not found (lines 112-126). Detail text admits "May need an update after some Dia releases" (line 139).
- Fragility: very high.

### 6. Window Controls in Sidebar

- Patch: key `windowControlsInSidebar`, section "Window", `disabledBy` `hideTrafficLights` (P/WindowControlsInSidebar/WindowControlsInSidebar.m:138-151). ~150 + 154 lines (CornerGap.m).
- `.classes`: WindowStandardButtons, SidebarHeaderView, SidebarCornerView.
- Hooks: SidebarHeaderView `layout`; WindowStandardButtons `setHidden:`; ContentContainerView `setFrame:`; FloatingSidebarContainerView `layout` (lines 100-106); and in CornerGap.m: NavigationBarViewController `viewWillLayout`, FloatingSidebarContainerView `layout` (CornerGap.m:133-136).
- Technique: when the sidebar is closed, Dia shows the traffic lights in the corner header (over the toolbar). The tweak forces those hidden (and sets the row's `detachesHiddenViews` so the stack closes the gap), and forces the lights in the floating sidebar's header visible; a `setHidden:` hook on the lights records what Dia wanted and substitutes the held value. CornerGap then shifts the toolbar's leading buttons and widens the address field (`_TtC13NavigationBar16AssistantBarView`) left by the width the row lost, because "Dia reserves the leading space from a width it measured once with the lights" (CornerGap.m:77).
- Reveals about the toolbar: the address field `AssistantBarView` and the leading buttons (back/forward etc.) are siblings in one content view inside `NavigationBarView`; leading group = siblings whose `maxX <= addressField.minX` (CornerGap.m:78-103).
- Safety: `.verify` for both the lights state and the toolbar gap; Dia's values kept in associated objects.
- Fragility: medium-high; purely geometric assumptions about the 1.60 corner header.

### 7. Translucent Sidebar

- Patch: key `translucentSidebar` (P/TranslucentSidebar/TranslucentSidebar.m, 17 lines). `.classes`: PlatformWindowThemeFrame, WindowBackgroundOverlayTintView, FloatingSidebarContainerView. It has no code of its own: `.apply`/`.verify` are Window Material's (`DPApplyWindowMaterial`, P/WindowMaterial/WindowMaterial.m; see B2). Window Material hooks `layout` on PlatformWindowThemeFrame and FloatingSidebarContainerView and `updateLayer` on WindowBackgroundBaseView (WindowMaterial.m:271-273) and treats the floating sidebar as a second material host (line 224).
- Reveals: the window's tint is a `WindowBackgroundOverlayTintView` containing a `_TtC5ARCUI19BackgroundColorView` and (per PrivateWindowTheme) a `_TtC5ARCUI12GradientView` with a `CAGradientLayer` (tweaks/PrivateWindowTheme/PrivateWindowTheme.m:24).

### 8. Sidebar Grain

- Patch: key `sidebarGrain`, choice `sidebarGrainMaterial` (default `sand`); other keys `sidebarGrainAmount`, `sidebarGrainSoftness`, `sidebarGrainScale`, `sidebarGrainProfiles` (P/SidebarGrain/SidebarGrain.m:63-79; GrainSettings.m:3-7). ~1,200 lines, mostly rendering.
- `.classes`: SidebarContainerViewController, SidebarHeaderView, TabStripContainerViewController, TabStrip RootView, SpaceSwitcherView, SpaceSwitcherItemView, DotView.
- Hooks: `viewDidLayout` on the sidebar controller and tab-strip controller; `updateLayer` on SpaceSwitcherItemView; `layout` and `updateLayer` on the page-indicator DotView (SidebarGrain.m:43-47). Swift reads: `isSelected` (items/dots), `itemViews`, `focusedSpaceID`.
- Host: the grain view is inserted **at the back** of the view that directly contains a SidebarHeaderView (not the corner one) or a footer — i.e. the sidebar controller's view — with `addSubview:positioned:NSWindowBelow` and framed to its bounds on every `viewDidLayout` (GrainHosts.m:7-9, 41-60). With top tabs the host is the tab strip RootView. This is direct proof that adding our own subview to the sidebar container and re-framing it from `viewDidLayout` survives.
- Click handling: right-click monitor described in 0.3.
- Fragility: low-medium for hosting (only class names + one layout selector); profile-specific settings depend on Swift property names.

### 9. Hide Sidebar Button (context for the header)

- Key `hideSidebarButton`, `disabledBy` `hideToolbar` (P/HideSidebarButton/HideSidebarButton.m:65-78). Finds the button by accessibility label `"Toggle sidebar"`, then sets its `NSStackView` visibility priority to not-visible so the stack drops it (lines 36-45). Comment: "Dia can rebuild the header's stack" (line 16); "At launch Dia can lay the header out before the toggle has its label" (line 26) → up to 8 retries.

### 10. Little Dia (and options)

Patches:

| Key | Title | Notes |
|---|---|---|
| `littleDia` | Little Dia | `.relaunch`, settings `littleDiaWidth` (1180), `littleDiaHeight` (860); saved frame `littleDiaFrame` (P/LittleDia/LittleDia.m:51-68; Options.m:3) |
| `littleDiaTabLinks` | Open Links from Tabs | choice `littleDiaTabLinksFrom` (default `pinned`) (TabLinks.m:149-165) |
| `littleDiaEscapeCloses` | Close with Escape | key-down monitor, keyCode 53 (Options.m:93-126) |
| `littleDiaFollowRules` | Follow Link Rules | disables interception (Options.m:128-137) |
| `littleDiaRemember` | Remember Size and Position | (Options.m:139-148) |
| `littleDiaLauncher` | Ask Where to Go First | default on; own floating panel (Launcher.m:234-245) |

- `.classes` for the main patch: `_TtC13OpenURLClient19OpenURLEventManager`, `_TtC5Popup19PlatformPopupWindow`, `_TtC5Popup22PopupNavigationBarView`, `_TtC13NavigationBar21AssistantBarTitleView` (LittleDia.h:3-6; LittleDia.m:59). Tab Links adds ArcBrowserContext, ArcWebContents, ArcWebContentsConfiguration, ContentPaneView.
- Size: ~3,000 lines over 17 files.
- How it works (own words):
  1. **Intercept incoming links**: hooks `-[OpenURLEventManager handleEvent:withReplyEvent:]` (GetURL Apple events) and `-[AppDelegate application:openURLs:]` (class `_TtC15BoostBrowserMac11AppDelegate`) (Route.m:170-173). Events sent by Dia itself (sender pid) or with Option held pass through.
  2. **Ask Chromium for a popup window** through the helper extension (see 0.4), with position/size and an expiry time; if nothing shows within 3 s (`DPLittleDiaWait`), fall back to Dia's original handler.
  3. **Claim the window**: when a `PopupNavigationBarView` moves to a window (`viewDidMoveToWindow` hook) or a window becomes key (`NSWindowDidBecomeKeyNotification`), and a request is pending, the `PlatformPopupWindow` is tagged as Little Dia and paired with the `ArcWebContents` reported by `browser:didCreateNewWebContents:isActive:` on a browser of `type == 2`, matching by URL then host (Window.m:99-172).
  4. **Restyle the popup**: `styleMask |= FullSizeContentView`, transparent hidden title bar, hide standard buttons and the titlebar container (Window.m:68-88). Window corner radius read with private `-[NSWindow _cornerRadius]` (Bar.m:351).
  5. **Build the bar inside Dia's popup toolbar**: hooks `setFrameOrigin:` / `setFrameSize:` on `AssistantBarTitleView` (Dia's read-only address title, also used in the main toolbar — hence the "passes through" guard, Bar.m:410-414). Dia's title is kept but made transparent (`alphaValue = 0`) "so its frame keeps telling this layout where the address belongs" (Bar.m:368); DiaTweaks adds its own buttons (close/back/forward/reload, "Open in Dia", profile chevron), its own address view and a divider as siblings in the same row, and hides Dia's Downloads holder (found by label `"Downloads"`).
  6. **Address view** (Address.m): plain `NSView` showing host + title (or path on hover); click or ⌘L swaps in an `NSTextField`; Return → `DPLittleDiaNavigate`; Escape/blur → restore and hand first responder back to the page (looks for class `WebContentsHostView`, then the first descendant that accepts first responder; Address.m:152-154). Page focus elsewhere targets `RenderWidgetHostViewCocoa` (Window.m:94).
  7. **Keep plain new-tab links inside the window**: `webContents:decidePolicyForNavigationAction:` is called with a proxy whose `navigationDisposition` answers "current tab" (Window.m:190-215).
  8. **Menus/shortcuts**: hooks `validateMenuItem:` and a list of action selectors on `_TtC5Popup29PlatformPopupWindowController`, and `validateMenuItem:` / `performWithSender:` on `_TtC5ARCUI16CallbackMenuItem` (Dia's closure-backed menu items, matched by title: `"Refresh"`, `"Force Refresh the Page"`, `"Close Window"`) (Shortcuts.m:4-5, 21-24, 108-111). Dia responder-chain action selectors named: `closeFocusedContent:`, `copyCurrentURL:`, `copyCurrentURLAsMarkdown:`, `navigateTabBack:`, `navigateTabForward:`, `zoomIn:`, `zoomInAlternate:`, `zoomOut:`, `resetZoom:`, `printFocusedContent:` (Shortcuts.m:55-74).
  9. **File menu item + global hot key**: "New Little Dia Window" inserted after `"New Incognito Window"`; Carbon `RegisterEventHotKey` ⌥⌘N (NewWindow.m:52, 64).
  10. **Context menu**: hooks `+[NSMenu popUpContextMenu:withEvent:forView:]` (+ `withFont:` variant) and `-[NSMenu popUpMenuPositioningItem:atLocation:inView:]`, plus `webContents:willShowContextMenu:withElement:` to learn the link URL; adds "Open Link in Little Dia" next to items whose title starts with "Open Link" (LinkMenu.m:8-30, 75-79). View classes named: `RenderWidgetHostViewCocoa`, `WebContentsViewCocoa`.
  11. **Over-the-page mode** (Tab Links): fades the main window's `NavigationBarView`s (children of `ContentPaneView`) and closes the little window on any click in the main window (Over.m).
- Safety: `.ready` refuses to turn on if the extension files cannot be written (LittleDia.m:38, 67); `.verify` checks the bar button, title visibility, the menu item and that the delegate hooks are installed (`DPIsHooked`); every step has a time-out fallback to Dia's own behaviour; readiness check before every omnibox send.
- Failure modes: popup class/bar rename → patch unavailable. Extension not loaded → links open as tabs. Pairing heuristics (URL/host match, 3 s window) can mis-claim an unrelated popup opened at the same moment. Depends on the unsandboxed `--load-extension` flag working in Dia.
- Comments on breakage: "Newer Dia shows and hides its Downloads button inside a stack" (Bar.m:327); "Chromium re-sizes and re-focuses ~300 ms later" (Window.m:142); "Cold-launch … URL opens can reach AppDelegate before OpenURLEventManager registers" (Route.m:128); `@available(macOS 27, *)` KVC `preferredImageVisibility` (Bar.m:227). No Dia version numbers in these files.
- Fragility: medium for the page API (stable Objective-C bridge names), high for the window-claiming choreography.

### 11. Turn Off AI

- Patch: key `turnOffAI`, section "AI", `.relaunch` (P/TurnOffAI/TurnOffAI.m:272-285). 285 + 337 lines (Rows.m). **No `.classes` gate** — its hooks log and skip individually when a class is missing.
- Three layers:
  1. **Network cut-off (needs relaunch)**: adds the Chromium launch flag `--host-resolver-rules=` mapping six hosts to `~NOTFOUND`: `ai-service`, `aiproxy`, `webresultproxy`, `websearch`, `artifactcdn`, `tools-cache` under `.diabrowser.engineering` (TurnOffAI.m:195-203). The flag is injected by hooking `-[ArcBrowserApplicationConfiguration init:argv:profilePath:applicationID:isProduction:sessionRestorationPolicy:shouldLoadAllProfilesAtStartup:quitRunLoopOnTermination:userDefaultsSuiteName:]` (src/dylib/StdPatch/Extensions.m:89). **No Dia feature flag or Dia defaults key is touched.**
  2. **Hide views** through the shared `.hides` machinery (`DPIsAIView`, lines 48-55): the Ask/Chat toolbar button (see §12), `_TtC10DiaLibrary17LibraryButtonView`, `_TtC10TabSidebar15LibraryCellView`, `_TtC17SkillsSuggestions21SkillsSuggestionsView`, `_TtC22AssistantPersonalityUI17PersonalizeButton`, `_TtC15BoostCommandBar13ChatUsageView`, `_TtC23AssistantCapabilitiesUI36AssistantCapabilitiesToolbarItemView`, `_TtC13NavigationBar24AdvancedChatUpsellButton`, `_TtC13AppsUpsellBar17AppsUpsellBarView`, `PaneControls.TabAppSuggestionPill`, `PaneControls.TabBrowserUseButton`, `PaneControls.TabBrowserUseSessionControls`, `NavigationBar.BrowserUseNavigationStatusView`, `NavigationBar.PaneBrowserUseNavigationStatusView`, and any view held in the ivars `browserUseButton`, `browserUseControl`, `browserUseSessionControls`, `scheduleButton`, `appSuggestionPill` of an `AssistantBarView` or `PaneControls.TabPaneControlsView` ancestor (lines 33-46). Extra hide hosts hooked with `layout`: `_TtC23AssistantCapabilitiesUI32AssistantCapabilitiesToolbarView`, `_TtC5TabUI21TabPopoverActionsView`, `AssistantBarView`, `PaneControls.TabPaneControlsView` (lines 233-236).
  3. **Menus, shortcuts, text, panels**:
     - Hooks `-[NSMenu addItem:]`, `insertItem:atIndex:`, `-[NSMenuItem setHidden:]`, `setKeyEquivalent:`, `setKeyEquivalentModifierMask:` (AppKit classes, app-wide) to hide items by title: "Chat…", "New Chat", "Focus Chat", "Send Chat Prompt Now", "Open Daily Brief", "Personalize Dia", "Chat events", "Daily report", "Browser Use", "Autopilot", "Scheduled Tasks", and prefixes "chat with ", "ask dia", "autopilot" (except "Chat with Support") (lines 16-31, 228-232).
     - Key-down monitor swallows those items' shortcuts because "Dia dispatches shortcuts ahead of menus" (line 181); also swallows ⌃⌘Return when the first responder's class name starts with `_TtCC15BoostCommandBar` (lines 189-190).
     - `-[_TtC5ARCUI23TextViewWithPlaceholder placeholderAttributedString]` hooked to replace placeholders starting "Ask " with "Search or enter address" (lines 100-107, 238).
     - `-[_TtC6Window30AssistantSidebarViewController viewWillLayout]` hooked; presses the control labelled `"Hide chat"` via `accessibilityPerformPress` (lines 86-96, 239).
     - `-[_TtC11Preferences25SettingsSectionHeaderView layout]` hooked to hide the Settings section titled "Morning Brief" (lines 76-82, 237).
     - Rows.m filters AI rows out of command-bar suggestions, Settings' sidebar and the shortcuts pane by hooking **AppKit** `NSTableView` / `NSTableRowView` / `NSTableCellView` methods app-wide (`reloadData`, `endUpdates`, `layout`, `didAddSubview:`, `prepareForReuse`, `selectRowIndexes:byExtendingSelection:`) and `-[_TtC15BoostCommandBar17TextContainerView textView:doCommandBySelector:]` (Rows.m:328-336); tables are recognised by their delegate's class: `_TtC15BoostCommandBar15SuggestionsView`, `_TtC11Preferences15SidebarListView`, `_TtC11Preferences45KeyboardShortcutsPreferencePaneViewController`, `_TtC11Preferences20PreferencesTableView`.
- Safety: `.verify` checks hides, menu items and the Morning Brief section; relaunch is only offered, never forced.
- Failure: all matching is by English UI strings and class names → a renamed label simply shows again (soft failure). The resolver rule is the only hard guarantee, and only after relaunch. Hooking AppKit base classes app-wide is broad (affects every menu/table in Dia).
- Version notes: tests/hide-chat-button.m:258-383 — "Dia 1.61 pane AI controls, AssistantBarView->browserUseButton, Autopilot/Browser Use titles".
- Fragility: medium (soft failures), English-only.

### 12. Hide-AI-button tweaks (all `.hides`-only, 15–25 lines each, all `coveredBy = turnOffAI`, group `aiPrompts`)

| Key | Matches | Gate / notes | File |
|---|---|---|---|
| `hideChatButton` | `DPIsChatButton`: label `"Chat with this tab"`; or a `_TtC13NavigationBar26NavigationBarCapsuleButton` whose action is `didClickAskButton:`, tooltip "Chat with this tab", or that contains an image labelled `"chat fill"` (src/dylib/StdPatch/Views.m:140-147) | `.classes` NavigationBarView; `disabledBy` hideToolbar | P/HideChatButton/HideChatButton.m |
| `hideChatsButton` | `_TtC10DiaLibrary17LibraryButtonView`, `_TtC10TabSidebar15LibraryCellView` | both classes | P/HideChatsButton/HideChatsButton.m |
| `hidePersonalizeButton` | `_TtC22AssistantPersonalityUI17PersonalizeButton` | NavigationBarView + that class | P/HidePersonalizeButton/… |
| `hideSkillsSuggestions` | `_TtC17SkillsSuggestions21SkillsSuggestionsView` | that class | P/HideSkillsSuggestions/… |
| `hideTrialButton` | `_TtC13NavigationBar24AdvancedChatUpsellButton` ("Better Days Trial") | registers the button class as its own hide host (`DPHostHides`) | P/HideTrialButton/… |
| `hideUpgradeBanner` | `_TtC15BoostCommandBar13ChatUsageView` ("Looking for chat?") | own hide host | P/HideUpgradeBanner/… |
| `hideRecentTabsButton` (not AI) | label `"Recent tabs"` | SidebarHeaderView, TabStripContainerViewController | P/HideRecentTabsButton/… |
| `hideNewTabLogo` (not AI) | `NewTabPage.LogoView`, `_TtC15Personalization13DiaIconButton`, `_TtC7PowerUp16LogoParticleView` inside `NewTabPage.NewTabPageContentView` | NewTabPageContentView | P/HideNewTabLogo/… |

Shared mechanism (src/dylib/StdPatch/Hide.m, HideHosts.m): "hide hosts" (`NavigationBarView`, `SidebarHeaderView`, `SidebarContainerFooterView`, `NewTabPage.NewTabPageContentView`, plus the sidebar controller and tab-strip controller) have `layout` hooked; on each pass every descendant is tested against all `.hides` predicates (results cached per view); a matching view gets `setHidden:`, `isHidden` and `viewDidMoveToWindow` hooked **on its class** so Dia's later `setHidden:NO` is turned into `YES`. `isHidden` lies to callers inside `/Dia.app/` before the window is visible (Hide.m:121-128, uses `__builtin_return_address` + `dladdr`).

Version notes: "Dia 1.58.1+ replaces the Ask button's tooltip with an intro popover, dropping its accessibility label" (Views.m:140); tests/hide-chat-button.m:141-153 list the 1.58.0 / 1.58.1 / 1.59.0 button variants.

Fragility: low per tweak; they fail soft (button reappears) and `.verify` reports "button still shows".

### 13. Smaller items in scope

- **Dock Click Shows Existing Window** (tweaks/DockClickWindow, key `dockClickWindow`): hooks `-[_TtC15BoostBrowserMac11AppDelegate applicationShouldHandleReopen:hasVisibleWindows:]`; reads macOS pref `workspaces-auto-swoosh` in `com.apple.dock`. Main windows are `_TtC6Window14PlatformWindow`.
- **Mouse Back and Forward** (tweaks/MouseBackForward, key `mouseBackForward`): hooks `-[ArcWebContents setVisibility:]` to collect live pages (visibility 0 = hidden), local monitor for buttons 3/4 and swipes, then `goBack`/`goForward` on the page's navigation controller. `.verify` checks `instancesRespondToSelector:` for every selector it needs — a clean model for selector-level gating.
- **Private Window Theme** (tweaks/PrivateWindowTheme, key `privateWindowTheme`): hooks `-[_TtC5ARCUI12GradientView updateLayer]`; private windows detected via `[[browser context] id] isIncognito`; listens for DiaTweaks' own `DPProfileColorDidChange`.
- **Keep Folders Open** (key `keepFoldersOpen`): `layout`, `mouseDown:`/`mouseDragged:`/`mouseUp:`, `prepareForReuse` on TabGroupCellView; `layout` on TabGroupView; mouse selectors on the folder HeaderView; ivar `shouldDisplayExpandedContainer` (BOOL) on TabGroupView (KeepFoldersOpen.m:34, 192-200).
- **Tidy Tabs** (key `tidyTabs`): `layout` on TabListView; `hitTest:` on CollectionView; `layout`/`updateLayer` on TabListSeparatorView; uses `browser:getAllTabGroupsWithCompletion:` and tab-group info `tabSessionIds`.
- **Exclude Sites from AI History Search** (key `excludeSitesFromAIHistory`, P/AIHistorySearch): another masked ARM64 signature patch (two sites, sync and async); gate class `_TtC13NavigationBar23NavigationBarController`.
- **Pinned ⌘-click** (key `openPinnedCmdClicksUnpinned`): hooks `webContents:didCreateNewWebContent:targetURL:disposition:` on WebContentChromium after launch; no sidebar click interception.

---

### 14. Names catalogue (everything seen in this slice)

#### Classes — sidebar
- `_TtC10TabSidebar30SidebarContainerViewController` — Dia.h:18; hooked CompactSidebarHeader.m:172, HideHosts.m:78, SidebarGrain.m:43
- `_TtC10TabSidebar17SidebarHeaderView` — Dia.h:14; CompactSidebarHeader.m:173-174, WindowControlsInSidebar.m:101, HideSidebarButton.m:61
- `_TtC10TabSidebar17SidebarCornerView` — Dia.h:15; CornerGap.h:3
- `_TtC10TabSidebar26SidebarContainerFooterView` — Dia.h:17; HideHosts.m:3,40
- `_TtC10TabSidebar15SidebarRootView` — Dia.h:22 (unused in scope)
- `_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView` — Dia.h:23 (unused in scope)
- `_TtC10TabSidebar17SpaceSwitcherView` — Dia.h:74; HideHosts.m:8
- `_TtC10TabSidebar21SpaceSwitcherItemView` — Dia.h:75; SidebarGrain.m:45
- `_TtC10TabSidebar15LibraryCellView` — Dia.h:28; HideChatsButton.m:3
- `_TtC10DiaLibrary17LibraryButtonView` — Dia.h:27
- `_TtC5ARCUI21WindowStandardButtons` — Dia.h:16; WindowControlsInSidebar.m:102
- `_TtC6Window28FloatingSidebarContainerView` — Dia.h:47; WindowControlsInSidebar.m:104, CornerGap.m:135
- `_TtC7TabList11TabListView` — Dia.h:126; CompactTabRows.m:416-419, CollapsePinned.m:479-484
- `_TtCC7TabList11TabListView14CollectionView` — Dia.h:128; CollapsePinned.m:478
- `_TtC7TabList27TabListCollectionViewLayout` — Dia.h:131; CompactTabRows.m:412, CollapsePinned.m:474-477
- `_TtC7TabList20TabListSeparatorView` — Dia.h:127; TidyTabs/Separator.m:210
- `_TtC7TabList14NewTabCellView` — Dia.h:119
- `_TtC5TabUI7TabView` — Dia.h:96; `_TtC5TabUI15TabDockItemView` — Dia.h:30
- `_TtC5TabUI16TabGroupCellView` — Dia.h:100; `_TtC5TabUI12TabGroupView` — Dia.h:101
- `_TtCC5TabUI12TabGroupViewP33_2D21A6DD71FA70F47D2A050BCF42293B10HeaderView` — Dia.h:102
- `_TtCC5TabUI16TabGroupCellViewP33_6B047B569AD47EBB5C3E7DC66393AFEF23ContainerBackgroundView` — Dia.h:103
- `_TtC5TabUIP33_903BE4B7F5DFD8B21A7A465D1A9EF8E412TabShapeView` — Dia.h:104; CompactTabRows.m:414
- `_TtC5TabUI14TabContentView` — Dia.h:98 (tests/view-reuse-layout.m:390)
- `_TtC5ARCUI24FeatheredTruncatingLabel` — Dia.h:129; `_TtC5ARCUI27FeatheredTransitioningLabel` — Dia.h:130
- `_TtC8TabStrip31TabStripContainerViewController` — Dia.h:19; its private `RootView` — Dia.h:20; `TabStrip.TabStripContainerView` — Dia.h:21
- `_TtC8TabStripP33_B0CB782161153EFE9133A89C9E1DF5E27DotView` — Dia.h:76; SidebarGrain.m:46-47
- `_TtC10TabSurface16TabSurfaceButton` — Dia.h:110 (AutoPip.m:54)
- window class name containing `ArcDraggingWindow`; `ArcDraggingInfo` — CompactTabRows.m:178, 201
- `ARCUI.MouseListener` (comment only) — tweaks/OpenSidebarInstantly/OpenSidebarInstantly.m:11

#### Classes — toolbar / address
- `_TtC13NavigationBar17NavigationBarView` — Dia.h:1
- `_TtC13NavigationBar27NavigationBarViewController` — Dia.h:2; CornerGap.m:134 (`viewWillLayout`)
- `_TtC13NavigationBar16AssistantBarView` (address field) — Dia.h:7; CornerGap.m:57; TurnOffAI.m:235
- `_TtC13NavigationBar21AssistantBarTitleView` — LittleDia.h:6; Bar.m:448-449
- `_TtC13NavigationBar26NavigationBarCapsuleButton` — Dia.h:3; Views.m:143
- `_TtC13NavigationBar24AdvancedChatUpsellButton` — Dia.h:113
- `_TtC13NavigationBar23NavigationBarController` — AIHistorySearch.m:201
- `NavigationBar.BrowserUseNavigationStatusView`, `NavigationBar.PaneBrowserUseNavigationStatusView` — TurnOffAI.m:13-14
- `PaneControls.TabPaneControlsView`, `PaneControls.TabAppSuggestionPill`, `PaneControls.TabBrowserUseButton`, `PaneControls.TabBrowserUseSessionControls` — TurnOffAI.m:9-12
- `_TtC23AssistantCapabilitiesUI32AssistantCapabilitiesToolbarView` — TurnOffAI.m:5; `_TtC23AssistantCapabilitiesUI36AssistantCapabilitiesToolbarItemView` — Dia.h:111
- `_TtC22AssistantPersonalityUI17PersonalizeButton` — Dia.h:112
- `_TtC5Popup22PopupNavigationBarView` — LittleDia.h:5; Window.m:260

#### Classes — command bar
- `_TtC15BoostCommandBar8RootView` — Dia.h:86; `…18InputContainerView` — Dia.h:87; `…17TextContainerView` — Dia.h:88 (Rows.m:336); `…15SuggestionsView` — Dia.h:89; `…23SuggestionTableViewCell` — Dia.h:90 / Rows.m:6; `…17IconContainerView` — Rows.m:7; `…13ToolbarButton` — Dia.h:95; `…13ChatUsageView` — Dia.h:105
- first-responder class prefix `_TtCC15BoostCommandBar` — TurnOffAI.m:190
- `_TtC5ARCUI23TextViewWithPlaceholder` — TurnOffAI.m:7

#### Classes — page container / web
- `ArcWebContents` — Dia.h:58; `ArcWebContentsNavigationController` — Dia.h:64; `ArcWebContentsConfiguration` — Dia.h:123; `ArcWebContentsMediaSession` — Dia.h:65
- `ArcBrowser` — Dia.h:55; `ArcBrowserContext` — Dia.h:120; `ArcBrowserApplicationConfiguration` — Dia.h:121
- `_TtC3ADK15ChromiumBrowser` — Dia.h:57; `_TtC3ADK18WebContentChromium` — Dia.h:125
- `RenderWidgetHostViewCocoa` — Dia.h:122, Window.m:261; `WebContentsViewCocoa` — LinkMenu.m:28; `WebContentsHostView` — Address.m:152
- `_TtC11ContentPane15ContentPaneView` — Dia.h:35; Route.m:81, Over.m:9
- `_TtC6Window20ContentContainerView` — Dia.h:36; CompactSidebarHeader.m:166

#### Classes — window / app / settings / misc
- `_TtC6Window14PlatformWindow` — Dia.h:25; `_TtC6Window24PlatformWindowThemeFrame` — Dia.h:51
- `_TtC5Popup19PlatformPopupWindow` — LittleDia.h:4; `_TtC5Popup29PlatformPopupWindowController` — Shortcuts.m:4
- `_TtC15WindowTreatment31WindowBackgroundOverlayTintView` — Dia.h:52; `_TtC15WindowTreatment24WindowBackgroundBaseView` — Dia.h:48; `_TtC5ARCUI19BackgroundColorView` — Dia.h:53; `_TtC5ARCUI12GradientView` — Dia.h:54
- `_TtC15BoostBrowserMac11AppDelegate` — Dia.h:56; Route.m:172; DockClickWindow.m:28
- `_TtC13OpenURLClient19OpenURLEventManager` — LittleDia.h:3; Route.m:171
- `_TtC5ARCUI16CallbackMenuItem` — Shortcuts.m:5
- `_TtC6Window30AssistantSidebarViewController` — TurnOffAI.m:8 / Dia.h:62
- `_TtC5TabUI21TabPopoverActionsView` — TurnOffAI.m:6
- `_TtC11Preferences25SettingsSectionHeaderView` — Dia.h:72; `_TtC11Preferences15SidebarListView` — Dia.h:73; `_TtC11Preferences45KeyboardShortcutsPreferencePaneViewController` — Rows.m:4; `_TtC11Preferences20PreferencesTableView` — Rows.m:5
- `_TtC17SkillsSuggestions21SkillsSuggestionsView` — Dia.h:118; `_TtC13AppsUpsellBar17AppsUpsellBarView` — Dia.h:136
- `NewTabPage.NewTabPageContentView` — Dia.h:49; `NewTabPage.LogoView` — Dia.h:117; `_TtC15Personalization13DiaIconButton` — Dia.h:115; `_TtC7PowerUp16LogoParticleView` — Dia.h:116

#### Selectors on Dia classes
- TabListView: `handleBackgroundDoubleClick:` (CollapsePinned.m:484), `scrollViewDidScroll` (CollapsePinned.m:212), `draggingEntered:` / `draggingUpdated:` / `draggingExited:` / `prepareForDragOperation:` / `performDragOperation:` (CollapsePinned.m:479-483), `layout` (TidyTabs/Layout.m:70)
- TabListCollectionViewLayout: `prepareLayout`, `layoutAttributesForItemAtIndexPath:`, `layoutAttributesForElementsInRect:`, `collectionViewContentSize` (CollapsePinned.m:474-477)
- CollectionView: `hitTest:` (CollapsePinned.m:478)
- SidebarContainerViewController: `viewWillLayout`, `viewDidLayout`; SidebarHeaderView: `layout`, `setFrame:`; FloatingSidebarContainerView: `layout`; ContentContainerView: `setFrame:`; WindowStandardButtons: `setHidden:`
- NavigationBarViewController: `viewWillLayout` (CornerGap.m:134); AssistantBarView: `layout` (TurnOffAI.m:235); AssistantBarTitleView: `setFrameOrigin:`, `setFrameSize:` (Bar.m:448-449)
- NavigationBarCapsuleButton action `didClickAskButton:` (Views.m:144)
- ArcWebContents: `url`, `title`, `canGoBack`, `canGoForward`, `navigationController`, `nativeView`, `visibility`, `setVisibility:`, `hasFocus`, `zoomFactor`, `setZoomFactor:`, `print`, `rootBackgroundColor`, `themeColor`, `sessionId`, `clone`
- ArcWebContentsNavigationController: `goBack`, `goForward`, `reload`, `reloadWithoutCache`, `load:initiatorOrigin:` (Navigate.m:28)
- ArcBrowser: `context`, `type`, `setDelegate:`, `setWindow:`, `createWebContents:`, `takeOwnershipOfWebContents:`, `triggerExtensionOmniboxInput:inputText:disposition:` (Extension.m:137)
- ArcBrowserContext: `userVisibleName`, `id` (→ `isIncognito`, `directoryBasename`), `extensions` (→ `isExtensionSystemReady`, `getExtensionInfo:` → `enabled`), KVC `preferences` (→ `getDefaultSearchEngine` → KVC `url`)
- ChromiumBrowser: `browser:didCreateNewWebContents:isActive:`, `browser:didRestoreWebContents:withSessionId:`, `browser:getAllTabGroupsWithCompletion:`
- WebContentChromium: `webContents:decidePolicyForNavigationAction:`, `webContents:didChangeStatusText:`, `webContents:willShowContextMenu:withElement:`, `webContents:didCreateNewWebContent:targetURL:disposition:`
- ArcBrowserApplicationConfiguration: `init:argv:profilePath:applicationID:isProduction:sessionRestorationPolicy:shouldLoadAllProfilesAtStartup:quitRunLoopOnTermination:userDefaultsSuiteName:` (Extensions.m:89)
- AppDelegate: `application:openURLs:`, `applicationShouldHandleReopen:hasVisibleWindows:`; KVC `appleScriptWindows` (→ `appleScriptTabs` [`URL`, `title`, `isPinned`], `appleScriptProfiles` [`name`], `windowId`)
- OpenURLEventManager: `handleEvent:withReplyEvent:`
- PlatformPopupWindowController: `validateMenuItem:` + actions `closeFocusedContent:`, `copyCurrentURL:`, `copyCurrentURLAsMarkdown:`, `navigateTabBack:`, `navigateTabForward:`, `zoomIn:`, `zoomInAlternate:`, `zoomOut:`, `resetZoom:`, `printFocusedContent:` (Shortcuts.m:55-74)
- CallbackMenuItem: `validateMenuItem:`, `performWithSender:`
- TextViewWithPlaceholder: `placeholderAttributedString`; AssistantSidebarViewController: `viewWillLayout`; SettingsSectionHeaderView: `layout`
- TabGroupCellView / HeaderView: `mouseDown:`, `mouseDragged:`, `mouseUp:`, `prepareForReuse`, `layout`
- SpaceSwitcherItemView / DotView: `updateLayer`, `layout`; GradientView: `updateLayer`
- Universal Swift bridge: `safeSwiftValueForKey:` (Views.m:209-216) — DiaTweaks' `DPSwiftValue` calls it if the object responds. It is an Apple-private `NSObject` method from macOS, not part of Dia (see A.2.5 above)
- Private AppKit: `-[NSWindow _cornerRadius]` (Bar.m:351)

#### Swift ivars / keys read
- Layout: `contentHeight` (CompactTabRows.m:73)
- TabListView: `onPreferredHeightUpdated` (CompactTabRows.m:48); `viewModel` → `delegate` → `spaceID` (CollapsePinned.m:19); `viewModel` → `presenter` (Selection.m:124)
- TabShapeView: `shape`, `$__lazy_storage_$_shapeLayer`, `$__lazy_storage_$_gradientBorderMaskLayer`, `$__lazy_storage_$_shadowLayer`, `horizontalShadowOutsets`, `bottomShadowMaskLayer`, `rimHighlightView` (→ `path`) (CompactTabRows.m:366-404)
- TabGroupView: `shouldDisplayExpandedContainer` (KeepFoldersOpen.m:34)
- Tab views: `viewModel` → `stateSubject` → `currentValue` → `selectionStyle` (Views.m:225-233)
- AssistantBarView / TabPaneControlsView: `browserUseButton`, `browserUseControl`, `browserUseSessionControls`, `scheduleButton`, `appSuggestionPill` (TurnOffAI.m:34-36)
- SpaceSwitcher: `itemViews`, `isSelected`, `focusedSpaceID` (GrainSettings.m:55-58)
- Window controller: `viewModel` → `delegate` → `committedFocusedBrowserContextID` → `profileID` → `directoryBasename` (Tracking.m:79-81); window `viewModel` → `stateSubject` → `currentValue` → `tabSelectionState` (Selection.m:102-103)
- Walk keys used to find tab controllers: `contentViewController`, `tabSidebarViewController`, `tabStripContainerViewController`, `delegate`, `viewModel`, `presenter`, `sidebarStorage`, `storage`, `sidebarControllerStorage`, `controllerStorage`, `tabListController`, `tabStripController` (Selection.m:11-13); tab keys `tabID`, `tabSessionID`, `sessionId`, `webContentURL`, `url`, `attributesController.active.url`, `contentControllers`, `contentViews`, `paneControllers`, `coalescedContentController`, `coalescedContentView`, `tabControllers`, `selectionState`, `sidebarSelectionState` (Selection.m:56-106, 156). Version comment: "Dia 1.61 and earlier … 1.62" (Selection.m:64, 95)
- Navigation action KVC: `navigationDisposition`, `navigationType` (0 link, 4 target=_blank), `url` (TabLinks.m:85-99); context-menu element KVC `linkURL` (LinkMenu.m:19)

#### Accessibility labels / UI strings matched
- `"Toggle sidebar"` (HideSidebarButton.m:9), `"Recent tabs"` (HideRecentTabsButton.m:3), `"Chat with this tab"`, `"chat fill"` (Views.m:142-146), `"Hide chat"` (TurnOffAI.m:88), `"Downloads"` (Bar.m:332), `"Return"` (Rows.m:115)
- Menu titles: `"File"`, `"New Incognito Window"` (NewWindow.m:16, 64); `"Tabs"` → `"Move to Profile"` (Profile.m:50-51); `"Unpin"` (Views.m:312); `"Refresh"`, `"Force Refresh the Page"`, `"Close Window"` (Shortcuts.m:22-24); `"New Tab"` (AutoPip.m:56); AI titles list (TurnOffAI.m:22-30); Settings section `"Morning Brief"` (TurnOffAI.m:79); items starting `"Open Link"` (LinkMenu.m:11)

#### Notifications
- AppKit only: `NSWindowDidBecomeKeyNotification`, `NSWindowWillCloseNotification`, `NSWindowWillMiniaturizeNotification`, `NSWindowDidDeminiaturizeNotification`, `NSWindowDidBecomeMainNotification`, `NSWindowDidResignKeyNotification`, `NSApplicationDidResignActiveNotification`, `NSApplicationWillUnhideNotification`, `NSApplicationDidUnhideNotification`, `NSApplicationWillBecomeActiveNotification`, `NSMenuWillSendActionNotification` (AutoPip.m:55)
- DiaTweaks' own: `DPPatchesDidChange`, `DPProfileColorDidChange`
- **No Dia-defined notification name appears anywhere in this slice.**

#### Defaults keys, flags, hosts
- DiaTweaks domain `com.diapatches`: `compactTabRows`, `compactTabRowsSize`, `compactSidebarHeader`, `collapsePinned`, `collapsedPinned`, `narrowerSidebar`, `openSidebarInstantly`, `windowControlsInSidebar`, `translucentSidebar`, `sidebarGrain`, `sidebarGrainMaterial`, `sidebarGrainAmount`, `sidebarGrainSoftness`, `sidebarGrainScale`, `sidebarGrainProfiles`, `hideSidebarButton`, `hideRecentTabsButton`, `hideNewTabLogo`, `littleDia`, `littleDiaWidth`, `littleDiaHeight`, `littleDiaFrame`, `littleDiaTabLinks`, `littleDiaTabLinksFrom`, `littleDiaEscapeCloses`, `littleDiaFollowRules`, `littleDiaRemember`, `littleDiaLauncher`, `turnOffAI`, `hideChatButton`, `hideChatsButton`, `hidePersonalizeButton`, `hideSkillsSuggestions`, `hideTrialButton`, `hideUpgradeBanner`, `keepFoldersOpen`, `tidyTabs`, `dockClickWindow`, `mouseBackForward`, `privateWindowTheme`, `excludeSitesFromAIHistory`, `openPinnedCmdClicksUnpinned`
- **No Dia-owned defaults key and no Dia/Chromium feature flag is read or written in this slice.** macOS key `workspaces-auto-swoosh` (`com.apple.dock`) is read (DockClickWindow.m:6).
- Chromium launch flags used: `--load-extension=` (Extension.m via Extensions.m), `--host-resolver-rules=MAP <host>.diabrowser.engineering ~NOTFOUND` for `ai-service`, `aiproxy`, `webresultproxy`, `websearch`, `artifactcdn`, `tools-cache` (TurnOffAI.m:198-200)
- Extension omnibox keyword `diatweaks-little-dia`; extension folder `~/Library/Application Support/DiaPatches/little-dia-<fnv hash>` (Extension.m:6, 54)

#### Machine-code signatures (no symbols; ARM64 only)
- Sidebar min-width clamp 190.0: `0xd2d80008 0xf2e80ce8 0x9e670101 0x1e616800` → 164.0: `0xd2d00008 0xf2e80c88 …` (NarrowerSidebar.m:10-11)
- Sidebar hover wait: 27-word masked signature, patch words `0x7100051f/0x7a419922` → `0x7100011f/0x7a409922`, expected near text word offset `0x18f0000` (OpenSidebarInstantly.m:12-47, 67)
- AI history filter: two masked signatures (AIHistorySearch.m:12-49)

#### Could not confirm
- Exact parent/child position of `SidebarRootView` and `SidebarContainerRootView` relative to the controller's view.
- Which view owns the gesture recognizer that calls `handleBackgroundDoubleClick:`, and what Dia does in it by default (inferred: opens a new tab).
- Whether clicks on empty header/footer space reach any Dia handler.
- Whether any of the above still holds on Dia 1.63.0; the newest version named in these files is 1.62.

---

# Part C — Gaps: what we need that DiaTweaks does not have

## C.i Page address at the top of the sidebar, toolbar above the page gone

### What exists in DiaTweaks that we can learn from (FACT)

| Need | Closest precedent | Where |
|---|---|---|
| Put our own view inside the sidebar and keep it placed | Sidebar Grain adds a subview to `SidebarContainerViewController.view` and re-frames it on every `viewDidLayout` | `P/SidebarGrain/GrainHosts.m:7-9, 41-60`, `SidebarGrain.m:43` |
| Make room for it under the header | Compact Sidebar Header rewrites the rect passed to `setFrame:` for the header and for the sibling whose top equals the header's bottom (it shrinks; we would grow) | `P/CompactSidebarHeader/CompactSidebarHeader.m:100-145` |
| A view inside the tab list that takes clicks | Collapse Pinned Tabs adds a header inside the collection view and hooks `hitTest:` | `P/CollapsePinned/CollapsePinned.m:148-190, 302-307` |
| Toolbar out of sight without breaking Dia | Hide Toolbar: alpha 0, `hitTest:` nil, lifted above the pane, page column shifted up | `P/HideToolbar/Layout.m`, `HideToolbar.m` |
| Read a page's URL and title | `ArcWebContents` `url`, `title` | `P/LittleDia/Window.m:54-59`, `Address.m:59-67` |
| Navigate a page | `[page navigationController]` then `load:initiatorOrigin:`, `goBack`, `goForward`, `reload` | `P/LittleDia/Navigate.m:5-13, 28-29` |
| Turn typed text into a URL | DiaTweaks' own parser | `StdPatch/TypedURL.m` |
| A custom address view (host + title, click to edit) | Little Dia's bar, built for popup windows | `P/LittleDia/Address.m`, `Bar.m` |
| Active tab of a window | AppleScript model: `NSApp.delegate.appleScriptWindows` → match `windowId` to `NSWindow.identifier` → `activeTab` → `URL`, `title` | `P/CommandBar/Tabs.m:25-135` |

### Dia objects we would need to reach

1. **Sidebar container.** `_TtC10TabSidebar30SidebarContainerViewController` and its `view` (flipped, frame-based). Hooks: `viewWillLayout` / `viewDidLayout`.
2. **Sidebar header.** `_TtC10TabSidebar17SidebarHeaderView` (about 50 pt; an `NSStackView` row with window buttons and the sidebar toggle). Our address view goes directly under it, or inside its row.
3. **The other header instances.** The header inside `_TtC6Window28FloatingSidebarContainerView` (hover-out sidebar), and since 1.60 the header in `_TtC10TabSidebar17SidebarCornerView` shown when the sidebar is closed.
4. **Toolbar and page.** `_TtC11ContentPane15ContentPaneView`, `_TtC13NavigationBar17NavigationBarView`, `_TtC11BookmarkBar15BookmarkBarView`, and for window buttons `SidebarCornerView`.
5. **Page model.** `ArcWebContents` for the focused pane of the window, and its `ArcWebContentsNavigationController`.
6. **Something that opens editing.** Either Dia's command bar (C.ii) or our own text field.

### What DiaTweaks' hooks reveal

- **The sidebar tolerates foreign subviews and frame rewriting.** Two shipped tweaks do it. Dia lays the container's children out with `setFrame:` and does not use Auto Layout there (INFERENCE from how Compact Sidebar Header works).
- **The toolbar must stay in Dia's layout.** The author's comment is explicit: "Hidden bars stay in Dia's layout: hiding them makes Dia reflow in ways it won't undo" (`P/HideToolbar/HideToolbar.m:4`). Removing or hiding `NavigationBarView` is not an option DiaTweaks found workable.
- **Popovers anchored to toolbar buttons break when the bar is invisible.** Site-permission prompts and the Add menu had to force the bar visible first (`P/HideToolbar/Permission.m`; the newest commit in the repo is this fix). Other toolbar-anchored UI (site menu, extensions, downloads, zoom toast) was not handled and may behave the same.
- **⌘L targets the toolbar field.** With the bar faded, Hide Toolbar watches the first responder and fades the bar back in when focus lands inside it (`P/HideToolbar/Hover.m:108-160`). For an Arc layout we would instead want ⌘L to open the floating bar.
- **Nobody has re-parented `AssistantBarView`.** No code moves the toolbar or the address field to another superview. Dia's controller positions toolbar items "in window coordinates" and only re-lays out on resize (`P/EdgeToEdge/EdgeToEdge.m:399`). INFERENCE: moving Dia's real field into the sidebar would fight `NavigationBarViewController.viewWillLayout` and would break with split panes, where each pane has its own toolbar. Building our own view is the safer route.
- **No "current page of this window" accessor is known.** DiaTweaks keeps its own tables filled from hooks on `ArcBrowser` and its delegate (`Commands/GroupTabs/Tracking.m:118-139`), or uses the AppleScript model.
- **Change notification is unsettled.** Little Dia polls once a second; Native Peek uses KVO on `url` and `title`; Show Loading Progress hooks `setIsLoading:` and `setLoadProgress:`.
- **How `AssistantBarView` holds its text is unknown.** No code reads it.

### Names in Dia 1.63.0 that look relevant but are not used by DiaTweaks

Found by string search of the installed binary; roles are guesses from the names only.

- `_TtC13NavigationBar21AssistantBarViewModel`, `_TtC13NavigationBar22AssistantBarController`, `_TtC13NavigationBar30AssistantBarTitleContainerView`, `_TtC13NavigationBar22NavigationBarViewModel`, `_TtC13NavigationBar23NavigationBarAttributes`.
- `displayPageTitleInURLBarEnabled`, `displayPageTitleInURLBarPreferenceEnabled`, `toggleDisplayPageTitleInURLBarPreferenceEnabled` — Dia appears to have a preference for showing the page title in the URL bar.
- `_TtC10TabSidebar21SidebarViewController`, `_TtC10TabSidebar17SidebarController`, `_TtC10TabSidebar16SidebarViewModel`, `_TtC10TabSidebar26SidebarContainerController`, `_TtC10TabSidebar25SidebarContainerViewModel`, `_TtC10TabSidebar23SidebarResizeRegionView`, `_TtC10TabSidebar29SidebarProfileIndicatorButton`.

### How hard it looks: medium-high

| Piece | Difficulty | Reason |
|---|---|---|
| Host a view at the top of the sidebar | Medium | Proven pattern, but three header instances (docked, floating, corner) and the tabs-at-top layout must each be handled, and the sibling-frame rewrite is geometric. |
| Show the right URL and title | Medium | No ready accessor. Needs our own page tracking or the AppleScript model, per window, with split panes and Peek to consider. Updates need KVO, hooks or polling. |
| Hide the toolbar | Medium, with a long tail | The core trick is known and about 550 lines in DiaTweaks, but it already needed version-specific code for 1.61 (window buttons in the corner view). |
| Replace what the toolbar did | High | Back/forward/reload, site permissions and security menu, extension buttons, downloads, share/copy link, loading indicator, and every popover Dia anchors to a toolbar button. Each needs a new home or a "reveal the bar" fallback. This is where most of the work is. |
| Editing the address | Low if delegated | Clicking our view can open Dia's own command bar (C.ii). Building our own field needs autocomplete (`-[ArcBrowser autocomplete:…]` exists) and is much more work. |

Fail-safe shape (INFERENCE): if any required class or selector is missing, leave Dia's toolbar visible and do not add the sidebar view. The toolbar must never be hidden unless the sidebar address view was successfully installed in that window.

## C.ii Double-click empty sidebar space opens the floating command bar

### Dia objects we would need to reach

1. **`-[_TtC7TabList11TabListView handleBackgroundDoubleClick:]`** — Dia's own handler; the argument is a gesture recogniser. FACT: the selector string is present in Dia 1.63.0.
2. **The command-bar trigger.** The main-menu item titled "Open Command Bar" (string present in 1.63.0), sent with `-[NSApp sendAction:to:from:]`.
3. **For space outside the tab list** (header, footer, gaps): `_TtC10TabSidebar15SidebarRootView` and the private `SidebarContainerRootView`. FACT: both answer `menuForEvent:` for right-clicks on the sidebar background, header and footer (`tweaks/DeleteProfileMenu/DeleteProfileMenu.m:53-73`), so they are the views under those clicks.
4. **If the result must open in a new tab:** `ArcWebContentsNavigationController -load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:` and the browser delegate's `browser:didCreateNewWebContents:isActive:`.

### What DiaTweaks' hooks reveal

- **The handler is already hooked in three places** (`P/CommandBar/CommandBar.m:1117-1120, 1523`; `P/CommandBar/AutoPip.m:39-42, 53`; `P/CollapsePinned/CollapsePinned.m:408-414, 484`). Swizzling it is routine, and Collapse Pinned shows it can be swallowed without calling Dia's original.
- **INFERENCE: Dia's stock action there is "new tab".** The Command Bar tweak treats it exactly like the New Tab button. Not confirmed on 1.63.0.
- **With "Open New Tabs in Command Bar" on, DiaTweaks already ends up showing its floating bar after this double-click**, but by the slow route: Dia makes a real tab, and the bar is lifted off its new tab page.
- **"Is this empty space" has a working test.** Sidebar Grain's right-click monitor hit-tests the sidebar and treats the click as background when `-[NSCollectionView indexPathForItemAtPoint:]` returns nil and the hit view is not a control (`P/SidebarGrain/GrainMenu.m:103-125`).
- **Two different "floating bars" exist in Dia.**
  - The ⌘L bar: `DynamicPopover…RootView`, a view in the main window that Dia mounts for "Open Command Bar". It navigates the current tab.
  - The new-tab bar: inside `NewTabPage.NewTabPageContentView` of a real new tab.
  - DiaTweaks turns the first into "new tab" behaviour by redirecting the navigation into a fresh page (`P/CommandBar/Navigation.m`, about 70 lines plus a page-creation helper in `P/NativePeek/NativePeek.m:224`).
- **What "Open Command Bar" does when Dia's toolbar is visible is not settled by the source.** The code only lifts the ⌘L popover when the toolbar is not showing or when it triggered the open itself (`CommandBar.m:1287`).

### Names in Dia 1.63.0 that look relevant but are not used by DiaTweaks

String search only; roles are guesses.

- `openCommandBar`, `openCommandBarEndToEnd`, `didClickNewTabButton:`, `toggleSidebar:`.
- `handleTopBarDoubleClick`, `handleWebContentDoubleClick`, `handleDoubleClick:`.
- `CommandBarPresenter`, `_TtC15BoostCommandBar20CommandBarController`, `CommandBarEntryPoint`, `DiaCommandBarEntryPoint`, `CommandBarLocation`, `CommandBarRootViewController`, `DaylightCommandBarLiftAnimation`.

### How hard it looks

| Piece | Difficulty | Reason |
|---|---|---|
| Catch the double-click on empty tab-list space | Low | One swizzle on an existing Objective-C-visible method. If the method disappears, the hook is skipped and Dia's default (new tab) remains: a soft failure. |
| Catch it in header, footer and gaps too | Low-medium | No known Dia handler there. Needs our own gesture recogniser or event monitor with a hit-test on `SidebarRootView` / `SidebarContainerRootView`, and care not to steal clicks from Dia's own controls or window dragging. |
| Open Dia's ⌘L bar | Low, one unknown | Send the "Open Command Bar" menu action. English title matching is brittle; the selector behind it is not known from the source. Must be tested with the toolbar hidden. |
| Make the bar float where we want, styled like Arc | Medium | DiaTweaks re-parents Dia's panel into its own overlay and re-places it on every `setFrame:`. It works but is the bulk of a 1,700-line file. Dia's native popover placement may be good enough. |
| Make the chosen result open in a new tab (Arc's meaning of this gesture) | Medium-high | Needs the navigation redirect and page creation, with bail-outs for splits, Peek and side panels. The alternative, lifting the bar off a real new tab, is the timer-driven state machine that DiaTweaks' own tests cite nine issues against. |

Overall: the trigger is easy and fails soft. The cost is entirely in which bar is shown and where its result goes. The cheapest acceptable version is "double-click → Dia's ⌘L bar, result opens in the current tab"; the Arc-faithful version needs the in-place redirect.

## C.iii Lessons for our own design (INFERENCE)

1. **Gate on selectors and ivars, not only classes.** DiaTweaks gates tweaks on class existence and skips single hooks on missing selectors. A tweak can therefore be half-installed.
2. **Run verification in normal use.** DiaTweaks has good per-tweak `verify` functions but runs them only in tests.
3. **Record the Dia build.** Nothing in DiaTweaks notices a Dia update. A stored Dia version/build pair would let us re-verify after an update and start conservatively.
4. **Avoid raw Swift ivar writes and hand-called closures** unless a metadata check covers them. They are the changes that fail by memory corruption rather than by doing nothing.
5. **Prefer the Objective-C bridge classes** (`Arc…` in `ArcCore.framework`) for page data and navigation. They have ordinary selectors and looked the most stable.
6. **Do not depend on English menu titles or labels where a selector exists.**
7. **Keep Dia's own views in Dia's layout.** Fade, block hit-testing and move, rather than hide or remove.
8. **Bound every layout fight** and keep "Dia's value / our value" on the view.

---

# Part D — Catalogue of Dia internal names referenced by DiaTweaks

The three Part B sections each end with a names list that has `file:line` for every entry. This part consolidates them by UI area and adds the check against Dia 1.63.0.

## D.0 Check against the installed Dia 1.63.0

Method: plain string search of `/Applications/Dia.app/Contents/MacOS/Dia` and `Frameworks/ArcCore.framework/Versions/A/ArcCore`. Presence means the name still exists; it says nothing about behaviour.

- **All 139 class-name macros in `StdPatch/Dia.h` plus 48 other names were checked: 182 of 187 are present.**
- **Not found:**
  - `_TtC15TabPresentation21WorkspacePeekHostView` and `_TtC15TabPresentation27WorkspacePeekViewController` — expected; renamed in 1.60 (the 1.60 names are present).
  - `_TtC5TabUI23TabDockItemPeekTileView` (`Dia.h:31`).
  - `_TtGC5ARCUI25WindowFrameBackgroundViewC15WindowTreatment24WindowBackgroundBaseView_` — a generic class name that the runtime builds, so a literal string is not expected. Not a sign it is gone.
  - The literal `Toggle sidebar`. The binary does contain the localisation comment "Accessibility label for the sidebar toggle beside the traffic lights", so the label probably lives in a strings resource. Not confirmed.
  - `safeSwiftValueForKey` — see A.2.5; it comes from macOS.
- **Other names confirmed present** (selectors, keys and strings): `handleBackgroundDoubleClick:`, `closeButtonClicked`, `load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:`, `browser:didCreateNewWebContents:isActive:`, `webContents:decidePolicyForNavigationAction:`, `webContents:didChangeStatusText:`, the `ArcBrowserApplicationConfiguration` initialiser, `triggerExtensionOmniboxInput:inputText:disposition:`, `autocomplete:cursorPosition:preventInlineAutocomplete:startFresh:keyword:error:completion:`, `appleScriptWindows`, `appleScriptTabs`, `appleScriptProfiles`, `DiaAppleScriptTab`, `stateSubject`, `selectionStyle`, `contentHeight`, `layoutConfiguration`, `pendingCliaCommandBarResult`, `supertabSessionID`, `committedFocusedBrowserContextID`, `isHoverActive`, `isIncidentalHover`, `onUpdate`, `onPreferredHeightUpdated`, `hoverTracker`, `shouldDisplayWindowControls`, `isLeadingControlsHidden`, `hasPresentedOnboardingIntro`, `hasUserAuthenticated`, `hasFinishedRestoringWindows`, `closeFocusedContent:`, `copyCurrentURL:`, `navigateTabBack:`, `setLoadProgress:`, `setIsLoading:`, `attachToPaneHostView:`, `closeWithForegroundCommitTiming:`, `didClickAskButton:`, `New Tab`, `Open Command Bar`, `Close Tab`, `Chat with this tab`, `Recent tabs`, `Unpin`, `New Incognito Window`, `NetworkServiceInProcess2`, `SPUUpdater`, `ArcDraggingWindow`, `MouseListener`, and the classes `_TtC13OpenURLClient19OpenURLEventManager`, `_TtC5ARCUI16CallbackMenuItem`, `_TtC5ARCUI23TextViewWithPlaceholder`, `PaneControls.TabPaneControlsView`, `_TtC5TabUI21TabPopoverActionsView`, `_TtC23AssistantCapabilitiesUI32AssistantCapabilitiesToolbarView`, `_TtC13NavigationBar19DelayedHoverTracker`.

## D.1 Sidebar

**Classes**

| Name | Role as the code uses it |
|---|---|
| `_TtC10TabSidebar30SidebarContainerViewController` | Owns the sidebar; `view` is flipped; children placed with `setFrame:` |
| `_TtC10TabSidebar17SidebarHeaderView` | Header (~50 pt) with an `NSStackView` row: window buttons, sidebar toggle, profile label |
| `_TtC10TabSidebar17SidebarCornerView` | Since 1.60/1.61: holds a second header over the toolbar's left end when the sidebar is closed |
| `_TtC10TabSidebar26SidebarContainerFooterView` | Footer; contains the space switcher and buttons |
| `_TtC10TabSidebar15SidebarRootView` | Answers `menuForEvent:` for sidebar background clicks |
| `_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView` | Answers `menuForEvent:` for header and footer background |
| `_TtC6Window28FloatingSidebarContainerView` | Hover-out sidebar when the sidebar is hidden |
| `_TtC5ARCUI21WindowStandardButtons` | Traffic lights view |
| `_TtC10TabSidebar17SpaceSwitcherView`, `_TtC10TabSidebar21SpaceSwitcherItemView` | Space/profile switcher in the footer |
| `_TtC10TabSidebar15LibraryCellView`, `_TtC10DiaLibrary17LibraryButtonView` | "Chats" row and button |
| `_TtC7TabList11TabListView` | Tab list; owns `handleBackgroundDoubleClick:` and drag handling |
| `_TtCC7TabList11TabListView14CollectionView` | The `NSCollectionView` inside it |
| `_TtC7TabList27TabListCollectionViewLayout` | Its layout; caches attributes in `prepareLayout` |
| `_TtC7TabList20TabListSeparatorView` | Line between pinned and unpinned |
| `_TtC7TabList14NewTabCellView` | "New Tab" row |
| `_TtC5TabUI7TabView`, `_TtC5TabUI14TabContentView`, `TabUI.TabBackgroundView`, `_TtC5TabUIP33_903BE4B7F5DFD8B21A7A465D1A9EF8E412TabShapeView` | Tab row and its parts |
| `_TtC5TabUI15TabDockItemView`, `_TtC5TabUI23TabDockItemPeekTileView` (absent in 1.63.0), `_TtC5TabUIP33_CFF5B89D7BC9743BBA6108D119E2E37020SelectionOutlineView` | Pinned icon tile and its outline |
| `_TtC5TabUI16TabGroupCellView`, `_TtC5TabUI12TabGroupView`, `_TtCC5TabUI12TabGroupViewP33_2D21A6DD71FA70F47D2A050BCF42293B10HeaderView`, `_TtCC5TabUI16TabGroupCellViewP33_6B047B569AD47EBB5C3E7DC66393AFEF23ContainerBackgroundView` | Folders / tab groups |
| `_TtC5TabUI33TabWebContentAttributesController`, `_TtC5TabUI33TabLiveItemPresentationController`, `_TtC5TabUI24TabPopoverViewController`, `_TtC5TabUI21TabPopoverActionsView` | Tab content and popover controllers |
| `_TtC12TabPreviewUIP33_0170D9E3E5C7E28EB9CF80A3A0FFD69325TabHoverMenuPopoverWindow` | Pinned-tab hover card window |
| `_TtC5ARCUI24FeatheredTruncatingLabel`, `_TtC5ARCUI27FeatheredTransitioningLabel` | Tab title labels |
| `_TtC8TabStrip31TabStripContainerViewController`, its private `…8RootView`, `TabStrip.TabStripContainerView`, `_TtC8TabStripP33_B0CB782161153EFE9133A89C9E1DF5E27DotView`, `_TtC10TabSurface16TabSurfaceButton` | Tabs-at-top layout |
| `ArcDraggingWindow` (substring), `ArcDraggingInfo` | Tab drag preview window and dragging info |
| `ARCUI.MouseListener` | Edge-hover detection (comment only) |

**Selectors**

- `TabListView`: `handleBackgroundDoubleClick:`, `scrollViewDidScroll`, `draggingEntered:`, `draggingUpdated:`, `draggingExited:`, `prepareForDragOperation:`, `performDragOperation:`, `layout`, `viewDidMoveToWindow`.
- Layout: `prepareLayout`, `layoutAttributesForItemAtIndexPath:`, `layoutAttributesForElementsInRect:`, `collectionViewContentSize`, `initialLayoutAttributesForAppearingItemAtIndexPath:`, `finalLayoutAttributesForDisappearingItemAtIndexPath:`.
- `CollectionView`: `hitTest:`. Data source ivar `_impl` answers `itemIdentifierForIndexPath:`.
- `SidebarContainerViewController`: `viewWillLayout`, `viewDidLayout`.
- `SidebarHeaderView`: `layout`, `setFrame:`, `viewDidMoveToWindow`. `SidebarCornerView`: `hitTest:`. `FloatingSidebarContainerView`: `layout`.
- `SidebarRootView`, `SidebarContainerRootView`, `TabStripContainerView`: `menuForEvent:`.
- `WindowStandardButtons`: `setHidden:`.
- `NewTabCellView`, `TabSurfaceButton`: `mouseDown:`; `TabSurfaceButton`, `DownloadsButtonView`: `accessibilityPerformPress`.
- `TabContentView`: `closeButtonClicked`, `layout`. `TabView`, `TabDockItemView`: `menuForEvent:`, `layout`, `setFrame:`.
- `TabBackgroundView`: `updateLayer`, `layout`, `prepareForReuse`.
- `TabGroupCellView` and folder header: `mouseDown:`, `mouseDragged:`, `mouseUp:`, `prepareForReuse`, `layout`, `updateLayer`.
- `SpaceSwitcherItemView`, `DotView`: `layout`, `updateLayer`, `setFrame:`.

**Swift ivars and keys**

- Layout: `contentHeight` (Double).
- `TabListView`: `onPreferredHeightUpdated` (closure); `viewModel` → `delegate` → `spaceID`; `viewModel` → `presenter`.
- Tab views: `viewModel` → `stateSubject` → `currentValue` → `selectionStyle`; `TabContentView` `viewModel` → `delegate` → `tabID`.
- `TabBackgroundView`: `selectionStyle`, `$__lazy_storage_$_tabShapeView`. `TabShapeView`: `shape`, `$__lazy_storage_$_shapeLayer`, `$__lazy_storage_$_gradientBorderMaskLayer`, `$__lazy_storage_$_shadowLayer`, `horizontalShadowOutsets`, `bottomShadowMaskLayer`, `rimHighlightView` (→ `path`).
- Swift type names checked in metadata: `SelectionStyle`, `SelectedTabBackgroundStyle`, `SelectedTabShape`.
- `TabGroupView`: `shouldDisplayExpandedContainer`.
- `SidebarHeaderView`: `shouldDisplayWindowControls`, `isLeadingControlsHidden` (seen in a test fixture).
- Space switcher: `itemViews`, `isSelected`, `focusedSpaceID`.
- Tab controller walk keys: `contentViewController`, `tabSidebarViewController`, `tabStripContainerViewController`, `sidebarStorage`, `storage`, `sidebarControllerStorage`, `controllerStorage`, `tabListController`, `tabStripController`, `tabControllers`, `contentControllers`, `contentViews`, `paneControllers`, `coalescedContentController`, `coalescedContentView`, `selectionState`, `sidebarSelectionState`, `tabSelectionState`, `allSelectedTabIDs`, `primarySelectedTabID`, `tabID`, `tabSessionID`, `sessionId`, `webContentURL`, `attributesController` → `active` → `url`, `contentID`, `currentlyRenderedLiveItem`, `liveItemController` → `liveItem`.
- Row identifier description fragments: `.tab(`, `SectionID.pinned`.

**Labels and menu titles**

- Accessibility labels: `Toggle sidebar`, `Recent tabs`.
- Tab context menu: `Unpin`. Sidebar menu: `Profile Settings` inside the `Edit Profile…` submenu. Main menu: `Tabs` → `Move to Profile`.

**Layout constants**

- Header ~50 pt; buttons row at (18, 7, 104, 34) "as measured in Dia 1.60"; close button 14 pt from the window corner; pinned-tabs inset 6 pt.
- Row height 37 pt "before Dia 1.57"; sidebar minimum width 190 pt (patched to 164).

**Machine-code sites**

- Sidebar width clamp: `0xd2d80008 0xf2e80ce8 0x9e670101 0x1e616800` (`tweaks/NarrowerSidebar/NarrowerSidebar.m:10`).
- Sidebar hover wait: 27-word masked signature near text word offset `0x18f0000` (`tweaks/OpenSidebarInstantly/OpenSidebarInstantly.m:12-47, 67`).

## D.2 Toolbar and address field

**Classes**

| Name | Role |
|---|---|
| `_TtC13NavigationBar17NavigationBarView` | The toolbar; direct subview of `ContentPaneView` |
| `_TtC13NavigationBar27NavigationBarViewController` | Lays the toolbar's items out in `viewWillLayout` |
| `_TtC13NavigationBar23NavigationBarController` | Used only as a class gate |
| `_TtC13NavigationBar16AssistantBarView` | The address field |
| `_TtC13NavigationBar21AssistantBarTitleView` | Read-only address/title view; also in popup windows |
| `_TtC13NavigationBar19DelayedHoverTracker` | Class of `AssistantBarView.hoverTracker` (name confirmed in 1.63.0) |
| `_TtC13NavigationBar13ToggleControl` | Chat/Google destination toggle |
| `_TtC13NavigationBar45DestinationToggleTooltipContentViewController` | Its tooltip |
| `_TtC13NavigationBar26NavigationBarCapsuleButton` | Capsule buttons, including Ask/Chat |
| `_TtC13NavigationBar24AdvancedChatUpsellButton` | Trial button |
| `_TtC13NavigationBar14ReloadIconView`, `_TtC13NavigationBar20LoadingIndicatorView` | Reload icon; Metal loading glow |
| `_TtC13NavigationBar31WebsitePermissionRequestPopover` | Site-permission popover (`NSPopover` subclass) |
| `_TtC13NavigationBar39AdBlockReloadNudgeContentViewController` | "Site not working" prompt |
| `NavigationBar.BrowserUseNavigationStatusView`, `NavigationBar.PaneBrowserUseNavigationStatusView` | AI status views |
| `_TtC18TabAdditionGallery39TabAdditionGalleryPopoverViewController` | Add menu popover |
| `_TtC11BookmarkBar15BookmarkBarView` | Bookmarks bar; sibling of the toolbar |
| `_TtC5Popup22PopupNavigationBarView` | Toolbar of popup windows |
| `_TtC5ARCUI16ViewHoverTracker`, `_TtC5ARCUI15HoverableButton` | Hover tracking; hoverable button |
| `_TtC10TabSurface19DownloadsButtonView`, `_TtC15DownloadsButton27DownloadsMenuViewController` | Downloads |
| `_TtC16PinnedExtensions19PinnedExtensionView` | Pinned extension button |
| `_TtC22AssistantPersonalityUI17PersonalizeButton`, `_TtC23AssistantCapabilitiesUI36AssistantCapabilitiesToolbarItemView`, `_TtC23AssistantCapabilitiesUI32AssistantCapabilitiesToolbarView` | AI buttons |
| `PaneControls.TabPaneControlsView`, `PaneControls.TabAppSuggestionPill`, `PaneControls.TabBrowserUseButton`, `PaneControls.TabBrowserUseSessionControls` | Pane AI controls (1.61) |
| `_TtC10StatusText14StatusTextView` | Hover-link status bubble |
| `_TtC13AppsUpsellBar17AppsUpsellBarView`, `_TtC14DefaultBrowser24DefaultBrowserUpsellView` | Upsell bars |

**Selectors**

- `NavigationBarView`: `hitTest:`, `layout`. `BookmarkBarView`: `hitTest:`.
- `NavigationBarViewController`: `viewWillLayout`.
- `AssistantBarView`: `layout`. `AssistantBarTitleView`: `setFrameOrigin:`, `setFrameSize:`.
- `ViewHoverTracker`: `mouseEntered:`, `mouseMoved:`, `mouseExited:`.
- `ToggleControl`: `updateLayer`. `LoadingIndicatorView`: `drawInMTKView:`.
- `WebsitePermissionRequestPopover`: `showRelativeToRect:ofView:preferredEdge:`, `popoverDidClose:`.
- Capsule button action: `didClickAskButton:`.

**Swift ivars**

- `AssistantBarView`: `hoverTracker`; also `browserUseButton`, `browserUseControl`, `browserUseSessionControls`, `scheduleButton`, `appSuggestionPill`.
- `DelayedHoverTracker`: `isHoverActive`, `isIncidentalHover`, `onUpdate` (closure).
- `ViewHoverTracker`: `isHovered`, `view` (weak).
- `ReloadIconView`: `isLoading`.

**Labels and strings**

- `Chat with this tab` (label or tooltip), `chat fill` (icon label), `Downloads`, `Hide chat`.
- Toggle words `Google`, `Chat`; tooltip sentence "Click to toggle between Chat and Google".

## D.3 Command bar

**Classes**

| Name | Role |
|---|---|
| `_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView` | The ⌘L popover root (also hosts floating chat) |
| `_TtC20AssistantPanelUIBase22AssistantPanelRootView` | The panel that DiaTweaks re-parents |
| `_TtC14AssistantPanel24AssistantPanelHeaderView` | Present when the popover is a chat |
| `_TtC15BoostCommandBar8RootView` | The bar |
| `_TtC15BoostCommandBar18InputContainerView`, `_TtC15BoostCommandBar17TextContainerView` | Input and text containers |
| `_TtC15BoostCommandBar15SuggestionsView`, its private `…9TableView`, `_TtC15BoostCommandBar23SuggestionTableViewCell`, `_TtC15BoostCommandBar19SuggestionTitleView`, `_TtC15BoostCommandBar17IconContainerView` | Suggestions list |
| `_TtC15BoostCommandBar11ToolbarView`, `_TtC15BoostCommandBar13ToolbarButton`, `_TtC15BoostCommandBar24ResponseCommandGroupView` | Bar toolbar row and Go button |
| `_TtC15BoostCommandBar13ChatUsageView` | "Looking for chat?" banner |
| `_TtC11Attachments24AttachmentCollectionView`, `_TtC11Attachments18AttachmentCellView` | Attachments |
| `_TtC5ARCUI23TextViewWithPlaceholder` | Text view with placeholder |
| `_TtC5ARCUI10ShadowView` | Shadow views |
| `NewTabPage.NewTabPageContentView`, `NewTabPage.LogoView`, `_TtC15Personalization13DiaIconButton`, `_TtC7PowerUp16LogoParticleView`, `_TtC17SkillsSuggestions21SkillsSuggestionsView` | New tab page and its parts |
| First-responder class prefix `_TtCC15BoostCommandBar` | Used to recognise focus in the bar |

**Selectors**

- Popover root: `viewDidMoveToWindow`, `hitTest:`, `layoutSubtreeIfNeeded`, `setFrame:`, `setFrameSize:`, `setFrameOrigin:`, `layout`.
- `AssistantPanelRootView`: `setFrame:`, `setFrameSize:`.
- `SuggestionsView`: `invalidateIntrinsicContentSize`, `tableView:heightOfRow:`, `tableView:shouldSelectRow:`.
- `TextContainerView`: `textView:doCommandBySelector:`. Text view: `cancelOperation:` (sent), `insertText:replacementRange:` (sent), `placeholderAttributedString`.
- `ToolbarButton`: `setAccessibilityLabel:`, `layout`. `ToolbarView`: `hitTest:`.
- `ArcBrowser`: `autocomplete:cursorPosition:preventInlineAutocomplete:startFresh:keyword:error:completion:`; result initialiser `init:perProviderMatches:`.

**Swift ivars and keys**

- Bar `RootView`: `viewModel` → `delegate`; `layoutConfiguration` (first Double written). `TextContainerView`: `font` (written).
- Command-bar controller: `delegate`, `supertabSessionID`.
- New-tab-page controller: `pendingCliaCommandBarResult`, `isTornDown`, `viewModel` → `cliaOnboardingViewModel`.
- Autocomplete result: `perProviderMatches`, `combinedMatches`; match: `providerType`, `matchType`, `hasTabMatch`.

**Menu titles and labels**

- `Open Command Bar`, `New Tab`, `Close Tab`, `Close Other Tabs`, `New Group`.
- Label suffix "only available when you have chat usage"; label `Return`.

## D.4 Page container

**Classes**

| Name | Role |
|---|---|
| `_TtC6Window20ContentContainerView` | The page card; Swift ivar `cornerRadius` |
| `_TtC15TabPresentation24TabPaneDropContainerView` | Inside the card |
| `_TtC5ARCUI11FlippedView` | Generic flipped view; in 1.62 the one under the drop container carries the page padding |
| `_TtC15TabPresentation20WorkspacePlatterView` | Behind split panes |
| `_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView` | One per split pane |
| `_TtC5ARCUI24SplitViewContentPaneView` | Split pane |
| `_TtC11ContentPane15ContentPaneView` | One per tab pane; contains toolbar, bookmarks bar and page host |
| `_TtC15TabPresentation12PeekHostView`, `_TtC15TabPresentation18PeekViewController` (1.60+); `…21WorkspacePeekHostView`, `…27WorkspacePeekViewController` (1.59) | Peek |
| `_TtC20AssistantPanelUIBase22AssistantPanelRootView`, `_TtC6Window30AssistantSidebarViewController`, `_TtC6Window33AssistantSidebarLayoutCoordinator` | Chat side panel |
| `WebContentsHostView`, `WebContentsViewCocoa`, `RenderWidgetHostViewCocoa` | Chromium-side page views |
| `ExtensionSidePanel` (substring) | Extension side panel |
| `_TtC6Dialog15DialogPanelView`, `_TtC6Dialog12DialogButton`, `_TtC6Dialog25DialogPanelViewController`, `_TtC6Dialog27DialogPanelWindowController` | Dialog panels |

**Selectors**

- `ContentPaneView`: `layout`, `viewDidMoveToWindow`.
- `ContentContainerView`: `setFrame:`, `layout`, `updateLayer`, `viewDidMoveToWindow`. `FlippedView`: `setFrame:`. `PaneFrameView`: `layout`, `updateLayer`, `viewDidMoveToWindow`. `ShadowView`: `layout`.
- Peek host: `viewDidMoveToWindow`, `layout`, `updateLayer`, `setHidden:`, `removeFromSuperview`, `performKeyEquivalent:`; Peek controller: `removeFromParentViewController`.
- `AssistantSidebarViewController`: `viewWillLayout`.
- `WebContentsViewCocoa`: `beginDraggingSessionWithItems:event:source:`, `draggingSession:endedAtPoint:operation:`.
- `DialogPanelView`: `viewDidMoveToWindow`, `handleButton:`.

**Constants**

- Page padding 6 pt (1.61), 5 pt (1.62); container radius 10, pane clip radius 12 (1.62).

## D.5 Window

**Classes**

| Name | Role |
|---|---|
| `_TtC6Window14PlatformWindow` | Main window class |
| `_TtC6Window24PlatformWindowController` | Its controller; has `closeFocusedContent:` |
| `_TtC6Window24PlatformWindowThemeFrame` | `contentView.superview` |
| `_TtGC5ARCUI25WindowFrameBackgroundViewC15WindowTreatment24WindowBackgroundBaseView_` | Window background (generic class) |
| `_TtC15WindowTreatment24WindowBackgroundBaseView` | Background tile |
| `_TtC15WindowTreatment31WindowBackgroundOverlayTintView`, `_TtC5ARCUI19BackgroundColorView`, `_TtC5ARCUI12GradientView` | Tint, colour wash, gradient |
| `_TtC5Popup19PlatformPopupWindow`, `_TtC5Popup29PlatformPopupWindowController` | Popup windows |
| `_TtC10RecentTabs26RecentTabsWindowController`, `_TtC10RecentTabs24RecentTabsViewController` | Tab switcher |
| `_TtC16ThemeIntensityUI13AnchoredPanel` | Anchored panel |

**Selectors**

- `PlatformWindow`: `becomeKeyWindow`, `orderWindow:relativeTo:`.
- `PlatformWindowController`: `closeFocusedContent:`; KVC chain `viewModel` → `delegate` → `committedFocusedBrowserContextID` → `profileID` → `directoryBasename`; `viewModel` → `stateSubject` → `currentValue` → `tabSelectionState`.
- `PlatformWindowThemeFrame`: `layout`, `fullScreenTitlebarMaxHeight`.
- `WindowBackgroundBaseView`: `setFrame:`, `updateLayer`. Tint and gradient: `updateLayer`.
- Popup window controller actions: `closeFocusedContent:`, `copyCurrentURL:`, `copyCurrentURLAsMarkdown:`, `navigateTabBack:`, `navigateTabForward:`, `zoomIn:`, `zoomInAlternate:`, `zoomOut:`, `resetZoom:`, `printFocusedContent:`, `validateMenuItem:`.
- Private AppKit used on windows: `_cornerRadius`, `_setCornerRadius:`, `_updateWindowCornerMask`, `_cornerMaskChanged`, `_setShadowParameters`, `_hasActiveAppearance`, `_handlePossibleDoubleClickWithModifiers:`.

**Constants**

- 6 pt border around window content; default AppKit window radius assumed 16.

## D.6 App, browser bridge and web contents

**Classes**

- `_TtC15BoostBrowserMac11AppDelegate` — `application:openURLs:`, `applicationShouldHandleReopen:hasVisibleWindows:`; KVC `appleScriptWindows`; ivar `controller` (→ `hasFinishedRestoringWindows`).
- `_TtC13OpenURLClient19OpenURLEventManager` — `handleEvent:withReplyEvent:`.
- `_TtC5ARCUI16CallbackMenuItem` — `validateMenuItem:`, `performWithSender:`.
- `ArcBrowser` — `context`, `type` (2 = popup), `setDelegate:`, `setWindow:`, `createWebContents:`, `takeOwnershipOfWebContents:`, `triggerExtensionOmniboxInput:inputText:disposition:`, `autocomplete:…`.
- `_TtC3ADK15ChromiumBrowser` (browser delegate) — `browser:didCreateNewWebContents:isActive:`, `browser:didRestoreWebContents:withSessionId:`, `browser:getAllTabGroupsWithCompletion:`, `browser:createTabGroupWithSessionIds:properties:completion:`, `browser:moveTabGroupWithId:toNewIndex:completion:`.
- `ArcBrowserContext` — `createWebContents:`, `userVisibleName`, `id` (→ `isIncognito`, `directoryBasename`), `extensions` (→ `isExtensionSystemReady`, `getExtensionInfo:` → `enabled`), KVC `preferences` (→ `getDefaultSearchEngine` → `name`, `url`).
- `ArcBrowserApplicationConfiguration` — `init:argv:profilePath:applicationID:isProduction:sessionRestorationPolicy:shouldLoadAllProfilesAtStartup:quitRunLoopOnTermination:userDefaultsSuiteName:`.
- `ArcBrowserContextPageContentExtraction` — `getExtractedContentForWebContents:completion:`.
- `ArcWebContents` — `url`, `title`, `favicon`, `isLoading`, `setIsLoading:`, `setLoadProgress:`, `canGoBack`, `canGoForward`, `navigationController`, `nativeView`, `visibility` (2 = visible, 0 = hidden), `setVisibility:`, `hasFocus`, `zoomFactor`, `setZoomFactor:`, `print`, `rootBackgroundColor`, `themeColor`, `sessionId`, `clone`, `close`, `closeWithForegroundCommitTiming:`, `attachToPaneHostView:`, `setTopBandColorDelegate:`, `setUIDelegate:`, `selectedText`, `executeJavascript:completion:`, `executeJavascript:reason:completion:`, `captureViewport:`, `captureFullPage:`, `captureRegion:completion:`, `contentsMimeType`, `pdfController`, `rootFrameAccessibilityTreeId`, `accessibilityTreeForTreeId:`.
- `ArcWebContentsNavigationController` — `load:initiatorOrigin:`, `load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:`, `goBack`, `goForward`, `reload`, `reloadWithoutCache`.
- `_TtC3ADK18WebContentChromium` (page delegate; look up after launch) — `webContents:decidePolicyForNavigationAction:`, `webContents:didChangeStatusText:`, `webContents:willShowContextMenu:withElement:`, `webContents:didCreateNewWebContent:targetURL:disposition:`, `webContents:finalizeDiscardRequest:`, `webContents:didCloseWithSessionID:`.
- `ArcWebContentsMediaSession` — `requestPictureInPicture:`, `exitPictureInPicture:error:`.
- `ArcWebContentsConfiguration`, `ArcTabGroupProperties` (`groupId`; group info `tabSessionIds`).
- `SPUUpdater` (Sparkle) — `startUpdater:`, `checkForUpdates`, `checkForUpdatesInBackground`, `automaticallyChecksForUpdates`, `feedURL`.

**AppleScript model (KVC)**

- `NSApp.delegate.appleScriptWindows` → each: `windowId`, `activeTab`, `appleScriptTabs`, `appleScriptProfiles`.
- Tab: `tabId`, `URL`, `title`, `isPinned`; responds to `focus:`, `close:`. Profile: `name`.
- New tab: `newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:` with class `DiaAppleScriptTab`.

**Enumerations**

- Navigation disposition (Dia's numbering, `StdPatch/Dia.h:138-139`): 0 ignore, 1 current tab, 2 foreground tab, 3 background tab, 5 new window, 6 popup, 9 split view, 11 Peek.
- Navigation action keys: `navigationDisposition`, `navigationType` (0 link, 4 `target=_blank`), `url`. Context-menu element key: `linkURL`.

**Machine-code sites**

- AI history privacy: two masked signatures; comments name `HistorySearchPrivacyController`, `eligibilitySync(for:)`, `sitePreference(for:)`, `eligibility(for:)` (`P/AIHistorySearch/AIHistorySearch.m:10-60`).
- Skip Account: signatures for `initializeAuth()` and a window-creation signed-out check, "Dia 1.55.1–1.59.0 arm64" (`P/SkipAccount/Startup.m:3-30`).

## D.7 Settings window

- `_TtC11Preferences38SidebarPreferencesWindowViewController` — `handleBack`, `toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:`.
- `_TtC11Preferences15SidebarListView` — table delegate/data-source methods (`numberOfRowsInTableView:`, `tableView:viewForTableColumn:row:`, `tableViewSelectionDidChange:`, `tableView:rowViewForRow:`). DiaTweaks adds its own "Patches" row here (`Settings/Settings.m:367-381`).
- `_TtC11Preferences25PlatformPreferencesWindow` — `makeKeyAndOrderFront:`, `orderWindow:relativeTo:`.
- `_TtC11Preferences25SettingsSectionHeaderView` (`layout`), `_TtC11Preferences21SettingsFormGroupView`, `_TtC11PreferencesP33_4E27E2219272DF78406B73092738280415SidebarCellView`, `_TtC11PreferencesP33_6E7E2AAA974892210E333FA6FCBB0CC017ProfilesTableView`, `_TtC11Preferences44DiaProfileDetailPreferencePaneViewController` (`viewDidLoad`, `viewWillDisappear`), `_TtC11Preferences45KeyboardShortcutsPreferencePaneViewController`, `_TtC11Preferences20PreferencesTableView`.
- `_TtC12ColorPalette15ThemePickerView` (`themeClicked:`), `_TtC12ColorPalette17ThemeOptionButton`, `_TtC12ColorPalette22NeutralThemeSwatchView`.
- Section title matched: `Morning Brief`.

## D.8 Notifications, defaults keys, feature flags

**Notification names**

- **Dia-defined: none.** No Dia notification name is referenced anywhere in `src/dylib` or `tweaks/`.
- AppKit: `NSApplicationDidFinishLaunchingNotification`, `NSApplicationWillTerminateNotification`, `NSApplicationDidBecomeActiveNotification`, `NSApplicationDidResignActiveNotification`, `NSWindowDidUpdateNotification`, `NSWindowDidBecomeKeyNotification`, `NSWindowDidResignKeyNotification`, `NSWindowDidBecomeMainNotification`, `NSWindowWillCloseNotification`, the four full-screen notifications, `NSWindowWillMiniaturizeNotification`, `NSWindowDidDeminiaturizeNotification`, `NSMenuWillSendActionNotification` (userInfo key `MenuItem`), `NSPopoverDidCloseNotification`, `NSTextDidChangeNotification`, `NSTextStorageDidProcessEditingNotification`.
- Distributed: `AppleInterfaceThemeChangedNotification`.
- DiaTweaks' own: `DPPatchesDidChange`, `DPUpdatesDidChange`, `DPProfileColorDidChange`; Darwin `com.diapatches.changed`; distributed `com.diapatches.dev.{set,type,methods,dump,click,menu,reveal,sample,hit}`.

**Defaults keys that belong to Dia or macOS**

- Dia (standard defaults): `hasPresentedOnboardingIntro` (answer forced), `hasUserAuthenticated` (read) — `P/SkipAccount/SkipAccount.m:8, 35`.
- macOS: `AppleActionOnDoubleClick`; `workspaces-auto-swoosh` in `com.apple.dock`.
- FACT: DiaTweaks writes no Dia defaults key.

**Chromium flags and features**

- `--load-extension=`, `--enable-features=`, `--disable-features=`, `--host-resolver-rules=` (merged by `StdPatch/Extensions.m`).
- `--enable-features=NetworkServiceInProcess2` (Split TLS ClientHello).
- `--host-resolver-rules=MAP <host>.diabrowser.engineering ~NOTFOUND` for `ai-service`, `aiproxy`, `webresultproxy`, `websearch`, `artifactcdn`, `tools-cache` (Turn Off AI).
- FACT: no Dia feature-flag system is read or written. (The 1.63.0 binary contains a `CommandBarFeatureFlags` name; DiaTweaks does not use it.)

**DiaTweaks' own defaults keys** (domain `com.diapatches`): every tweak `key` in the lists in B1–B3, plus the value and state keys named there.

---

# Not confirmed

- Behaviour on Dia 1.63.0. Only name presence was checked; no hook was exercised.
- The selector and target behind the "Open Command Bar" and "New Tab" menu items, and what "Open Command Bar" does while Dia's toolbar is visible.
- What Dia's own `handleBackgroundDoubleClick:` does by default, and which view owns the gesture recogniser.
- Whether a double-click on empty header or footer space reaches any Dia handler.
- How `AssistantBarView` stores and shows the URL or title; whether it survives being moved to another superview.
- Whether KVO on `ArcWebContents` `url` / `title` fires reliably.
- Where `SidebarRootView` and `SidebarContainerRootView` sit relative to the controller's view.
- Where Dia keeps the sidebar width.
- Which macOS framework supplies `safeSwiftValueForKey:` and since which version.
- Whether the "Toggle sidebar" accessibility label is unchanged in 1.63.0.
- Whether any Dia surface outside those DiaTweaks touches is SwiftUI.
- The password-manager, passkey, agent-transport and chat-model tweaks were skimmed, not read in full; the A.5 list is not a complete audit.
- The `cli/`, `src/diapatch`, `Makefile` and `install.sh` side (signing, injection, updates) is out of scope here.
