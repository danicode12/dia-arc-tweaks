# 04 — Dia and Arc static reconnaissance

Date: 2026-12-27. Targets: `/Applications/Dia.app` v1.63.0 (build 94068) and `/Applications/Arc.app` v1.176.1 (build 92241).

Method: read-only static inspection only (`otool`, `nm`, `strings`, `swift-demangle`, `plutil`, `codesign -d`, `assetutil --info`, plus two small Python parsers I wrote that read the Mach-O files without changing them). Neither app was launched, modified, re-signed or debugged. Nothing under `~/Library` was read.

How to read this report: every name in `code formatting` is copied exactly from the binaries. Sections marked **Fact** come straight from files. Sections marked **Inference** are my reading of what the names imply and need checking in the running app.

Scratch data (regenerable, may be cleared on reboot) is in `/private/tmp/claude-501/s/180531246990/scratchpad/recon/`. The most useful files there:

| File | Contents |
|---|---|
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/dia.classes.txt` | 4,144 demangled Swift class names with ObjC metadata (Dia) |
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/dia.meth.tsv` | Dia: class → ObjC-visible instance selectors (4,563 classes) |
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/dia.fields.tsv` | Dia: every Swift type → kind, superclass, stored field names and types (29,053 types) |
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/arc.classes.txt`, `arc.meth.tsv`, `arc.fields.tsv` | Same three for Arc (arm64 slice) |
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/arc.assets.summary.txt`, `dia.assets.summary.txt` | Colour sets and image names from the asset catalogs |
| `/private/tmp/claude-501/s/180531246990/scratchpad/recon/fieldmd.py`, `objcmeth.py` | The two parsers (Swift field metadata; ObjC method lists) |

---

## Headline findings

1. **Dia's browser chrome is AppKit, not SwiftUI.** In the UI modules that matter (sidebar, tab list, toolbar, command bar, window, content pane) there are 278 `NSObject`-derived classes: 114 direct `NSView` subclasses, 31 `NSViewController`, 15 `NSButton`, 5 `NSWindow`. Zero `NSHostingView` subclasses in those modules. That is the good case for runtime tweaks.
2. **Dia already has a sidebar layout, Spaces, a favourites grid, Peek, theme colours with a tint wash, and a floating command bar.** Several wishes are restyling existing things, not building them.
3. **Dia already handles double-click on empty sidebar space** (`TabList.TabListView -handleBackgroundDoubleClick:`), and already has an `openCommandBar` action separate from `newTab`, with user-remappable shortcuts.
4. **There is no Little Arc in Dia.** Only leftover preference keys and analytics cases remain. The nearest native things are `Popup.PlatformPopupWindow` and Peek.
5. **Two obstacles to in-process tweaks, both confirmed from files:**
   - Dia is signed with the hardened runtime (`flags=0x10000(runtime)`) and its entitlements do not include `com.apple.security.cs.disable-library-validation` or `com.apple.security.cs.allow-dyld-environment-variables`.
   - Dia contains a self-check: `Application.ModifiedBinaryWarningController` with `TelemetryClient.BinaryIntegrity`, whose reasons include `injectedImages`, `invalidSignature` and `unexpectedTeamIdentifier`. It shows a "Dia has been modified" dialog and has telemetry values `injected_images`, `invalid_signature`, `unexpected_team_id`, `tampered_package`. Details in Part 1.6. This needs a decision from you before any injection work; it is not something I tried to get around.
6. **Arc's exact metrics (sidebar width, row height, radii, insets) are not in any resource file.** They are compiled constants. Colours, textures, icons and fonts are recoverable; sizes must be measured from screenshots.

---

## Part 1 — Dia structure

### 1.1 Bundle map (Fact)

```
Dia.app/Contents/                                   1.5 GB total
  MacOS/Dia                         187 MB  arm64 only   <- all native UI code
  Frameworks/
    ArcCore.framework               362 MB  (binary 246 MB)  <- Chromium engine
      Helpers/  Browser Helper.app, (Renderer), (GPU), (Alerts), and four "Aperitif" variants, app_mode_loader
      Libraries/ libaperitif.dylib, libvk_swiftshader.dylib, libvulkan.dylib, ...
      Resources/ chrome_100_percent.pak, chrome_200_percent.pak, DevTools, ~230 .lproj folders
    Lottie.framework (4.6 MB), Sparkle.framework (2.8 MB), SQLCipher.framework (2.9 MB), Sentry.framework (64 KB)
    libAIInfra.dylib (18 MB), libContentConversion.dylib (8.1 MB), libswiftCompatibilitySpan.dylib
  Helpers/browser-use-runtime       62 MB
  PlugIns/DiaDockTilePlugIn.plugin
  Resources/                        89 entries: Assets.car, AppIcon.icns, Dia.sdef, 84 SwiftPM resource bundles,
                                    agent-server-resources/, web-chat-resources/
  embedded.provisionprofile
```

- No `.lproj` folders at the top level of `Resources` (English only in the app shell; the Chromium framework is localised).
- No nibs or storyboards anywhere in Dia outside Sparkle. All UI is built in code. (Arc still has one `Base.lproj/MainMenu.nib`.)
- Lottie JSON in Dia: only `ARCUI_ARCUI.bundle/Contents/Resources/logo-wave.json`. The other JSON files are data (ad-block list, top domains, tokenizer configs).
- Internal product name is "BoostBrowser": module `BoostBrowserMac`, bundles `BoostBrowser_*.bundle`, source paths `/Users/admin/actions-runner/_work/arc/arc/Frameworks/BoostBrowser/Sources/...`. Dia is built from the Arc monorepo (`arc/arc`).

Resource bundles that matter for looks:

| Bundle | Contents |
|---|---|
| `BoostBrowser_TabUI.bundle` | Assets.car: 20 colours (tab backgrounds, titles, dock), 13 images |
| `BoostBrowser_TabSurface.bundle` | Assets.car: `TabDockBackground`, `TabDockStroke` |
| `BoostBrowser_Window.bundle` | Assets.car: `SidebarBorderColor`, one image |
| `BoostBrowser_WindowTreatment.bundle` | Assets.car: 12 colours for window tint and gradients |
| `BoostBrowser_NavigationBar.bundle` | Assets.car (7 colours, 21 images incl. `AdvancedChat*` upsell art), `default.metallib` |
| `BoostBrowser_BoostCommandBar.bundle` | Assets.car: 44 colours |
| `BoostBrowser_SharedAssets.bundle` | Assets.car: 77 colours, 128 images; fonts `Exposure-550.ttf`, `ExposureVAR.ttf` |
| `ARC_WindowThemeUI.bundle` | Same grain/sand/denim/tweed textures and `default.metallib` as Arc |
| `ARCUI_ARCUI.bundle`, `ARCClients_BaseAssets.bundle` | Shared with Arc; BaseAssets still contains Arc's sidebar colours (see Part 4) |
| `ARCClients_FontsManager.bundle` | ABC Favorit, ABC Oracle, EB Garamond, GT Ultra, Inconsolata, Inter, Marlin and others |

### 1.2 Which binary holds the UI (Fact)

`Contents/MacOS/Dia`. It statically links every Swift module (several hundred, including `TabSidebar`, `TabList`, `Window`, `NavigationBar`, `BoostCommandBar`, `ARCUI`).

`ArcCore.framework/ArcCore` is the Chromium build: 323 ObjC classes, no Swift metadata sections, C++ strings. It is the web engine, not the chrome. Despite the name it holds no Arc UI.

### 1.3 Objective-C visibility versus pure Swift (Fact)

| | Dia main | Arc main (arm64) | Dia ArcCore |
|---|---|---|---|
| `__objc_classlist` entries | 4,563 | 1,959 | 323 |
| of which Swift classes (`_Tt…` names) | 4,144 | 1,511 | 0 |
| Types whose field descriptor is "ObjC class" kind (true `NSObject` descendants) | 1,730 | 740 | n/a |
| `__objc_methname` strings | 22,903 | 14,757 | 7,022 |
| `__swift5_reflstr` strings (field names) | 89,994 | 35,017 | none |
| Lines in `__swift5_typeref` mentioning `SwiftUI` | 98 | 204 | n/a |
| Exported symbols (`nm -U`) | 799 | 863 | 262 |

What this means in practice:

- Symbols are stripped. There are no Swift function names to look up. What survives is: ObjC class names, the selectors each class implements, ivar names with offsets, and Swift reflection metadata (type names, stored-property names and types).
- A Swift class that descends from `NSView`, `NSViewController`, `NSWindow` etc. is a real ObjC class at runtime. Its overrides of AppKit methods (`layout`, `mouseDown:`, `viewDidLoad`, `updateLayer`, `hitTest:`) and its `@objc` actions appear in its method list and can be hooked through the ObjC runtime.
- Its own Swift methods and property setters are not in the method list. They are called directly or through the Swift vtable and cannot be swizzled by selector.
- Stored properties are visible as ivars with exact names (confirmed with `otool -ov`: e.g. `Window.ContentContainerView` lists ivars `clipsContentToBounds`, `$__lazy_storage_$_contentView`, `$__lazy_storage_$_shadowView`, `cornerRadius`, `maskedCorners`). They can be read or written by ivar offset. Writing an ivar directly skips any `didSet`, so a manual `needsLayout = true` would be needed.
- View models, controllers and state structs (`…ViewModel`, `…Controller` deriving from `Core.Controller`, `….State`) are pure Swift. They are observable only through their effects on views.

### 1.4 Info.plist keys of interest (Fact)

| Key | Dia | Arc |
|---|---|---|
| `CFBundleIdentifier` | `company.thebrowser.dia` | `company.thebrowser.Browser` |
| `CFBundleShortVersionString` / `CFBundleVersion` | `1.63.0` / `94068` | `1.176.1` / `92241` |
| `BCNYCommitInfo` | `Release-94068-8c1ea30262163bf76bee8f887820b0337bdd95ac` | — |
| `BCNYBuildDate` | `21 Dec 2026, 23:09` | — |
| `SUFeedURL` | `https://releases.diabrowser.com/BoostBrowser-updates.xml` | `https://releases.arc.net/updates.xml` |
| `SUPublicEDKey` | `PuVxvsbwitqWEvMPriVhNzmiMiVp2AqD8psqG/qcS98=` | identical key |
| `SUScheduledCheckInterval` | `28800` (8 h) | `28800` |
| `SUAutomaticallyUpdate`, `SUEnableAutomaticChecks` | `true`, `true` | — |
| `SUAllowsPackageUpdates` | `false` | — |
| `CFBundleURLSchemes` | `http`, `https` only | `mailto`, `https`, `http`, `arcBrowser` |
| `LSMinimumSystemVersion` | `14.0` | `13.0.0` |
| `NSAppleScriptEnabled` / `OSAScriptingDefinition` | `true` / `Dia.sdef` | `true` / `Arc.sdef` |
| `NSDockTilePlugIn` | `DiaDockTilePlugIn.plugin` | `DockTilePlugIn.plugin` |
| Document types | Dia Artifact (`engineering.diabrowser.diaart`), PDF, HTML, XHTML, plain text | — |
| Exported UTIs | `company.thebrowser.supertab` (`.supertab`), `engineering.diabrowser.diaart` (`.diaart`) | — |
| Build SDK | `macosx26.4`, Xcode `2641` | `macosx26.4` |

Dia has no custom URL scheme. Automatic updates are on with an 8-hour check, so any tweak tied to class or ivar names will meet a new build often.

### 1.5 AppleScript dictionary (Fact)

`Dia.sdef` exposes classes `application`, `window`, `tab`, `profile`; window property `tab layout`; tab properties `URL`, `title`, `loading`, `isPinned`, `isFocused`, `isFavorite`; commands `make`, `close`, `focus`, `move`, `execute`, `count`, `submit chat query`, `capture screenshot`, `window recording`, `run read only tool`, `automation state`, `start trace`, `stop trace`, `claude provider check`.

This is a supported, non-invasive way to read the current URL and to read or set the tab layout.

### 1.6 Code signing and self-integrity check (Fact)

From `codesign -dvv --entitlements -`:

- `Authority=Developer ID Application: The Browser Company of New York Inc. (S6N382Y83G)`, `flags=0x10000(runtime)`, `Runtime Version=26.4.0`, sealed resources `files=2057`.
- Entitlements present: `com.apple.application-identifier`, `com.apple.developer.aps-environment` (production), `com.apple.developer.associated-domains` (`applinks:share.diabrowser.engineering`), `com.apple.developer.web-browser.public-key-credential`, audio-input, camera, location, and `keychain-access-groups` (`S6N382Y83G.company.thebrowser.browser.webauthn`, `…browser.auth`).
- Entitlements absent: `com.apple.security.cs.disable-library-validation`, `com.apple.security.cs.allow-dyld-environment-variables`, `com.apple.security.get-task-allow`.

Self-check, from strings and reflection metadata in the main binary:

- Class `Application.ModifiedBinaryWarningController` (source `Application/ModifiedBinaryWarningController.swift`), fields `integrity: TelemetryClient.BinaryIntegrity`, `presentationTask`.
- `TelemetryClient.BinaryIntegrity` has `reasons: Set<Reason>` and `injectedImageNames: [String]`.
- `TelemetryClient.BinaryIntegrity.Reason` cases: `unexpectedTeamIdentifier`, `invalidSignature`, `injectedImages`, `unpackaged`, `unexpectedPublisher`, `unsignedPackage`, `tamperedPackage`.
- Telemetry strings: `tampered_package`, `unsigned_package`, `unexpected_publisher`, `invalid_signature`, `unexpected_team_id`, `injected_images`, `unpackaged`.
- Dialog strings: title "Dia has been modified"; body "Dia has detected it is running in an unsafe way and the system files have been modified. You accept all risks and liability by proceeding."; a "Don't show this again" checkbox described as stopping it "until Dia is modified differently"; key `suppressedFingerprint`.
- Feature flag string `modified-binary-warning-enabled`.
- The binary imports `_SecCodeCheckValidity` and `_SecCodeCopySigningInformation`.

**Inference:** loading a library into Dia, or re-signing it, is detected by the app, is likely reported to The Browser Company's telemetry with the names of the injected images, and may show a warning dialog. Re-signing would also change the team identifier that the keychain access groups and passkey entitlement depend on, so sign-in and passkeys could break. I did not test any of this. It affects every item in Part 5 that needs in-process code, and it is a reason to prefer the no-injection routes noted there (built-in settings, shortcut remapping, AppleScript, Accessibility).

---

## Part 2 — Dia UI name catalogue

Notation: `Module.Type`. "ObjC-visible selectors" are the methods in the class's ObjC method list (hookable). "Fields" are stored properties (readable as ivars on `NSObject` descendants). Types in parentheses such as `TabSidebar.(SidebarContainerRootView)` are `private`/`fileprivate` Swift types; their runtime ObjC name includes a hash (see `dia.meth.raw` in the scratch folder for the exact mangled names).

### (a) Sidebar, tab rows, pinned tabs, favourites grid, folders, profile switcher

All AppKit. Dia supports two tab layouts; the choice is `WindowLayoutPreferences.WindowTabLayoutStyle` with cases `tabStrip`, `sidebar`.

Sidebar shell — module `TabSidebar`:

| Type | Superclass | Notes |
|---|---|---|
| `TabSidebar.SidebarContainerViewController` | `NSViewController` | Selectors: `loadView`, `viewDidLoad`, `viewWillLayout`, `handleResizePanGestureRecognizer:`, `handleResizeDoubleClickGestureRecognizer:`, `popoverDidClose:`. Fields: `headerView`, `footerView`, `spaceSwitcherView`, `resizeRegionView`, `layoutGuide: SidebarLayoutGuide`, `sidebarStorage`, `spacePagingMouseButtonHandler` |
| `TabSidebar.(SidebarContainerRootView)` | `ARCUI.FlippedView` | Selectors: `menuForEvent:`, `scrollWheel:`, `swipeWithEvent:`, `otherMouseUp:`. Fields: `menuProvider`, `scrollWheelHandler`, `swipeHandler` |
| `TabSidebar.SidebarHeaderView` | `ARCUI.WindowDraggableView` | Selector: `layout`. Fields: `windowControls: ARCUI.WindowStandardButtons`, `sidebarToggleButton`, `profileIndicatorWrapperView`, `downloadsButton`, `overflowButton`, `stackView: NSStackView`, `contentInset: NSEdgeInsets`, `shouldDisplayWindowControls`, `isLeadingControlsHidden`, `isCompact`, `onSidebarToggleClicked`, `onOverflowButtonClicked` |
| `TabSidebar.SidebarLayoutGuide` | struct | `headerHeight`, `headerContentInsets`, `tabListTopInset` |
| `TabSidebar.SidebarCornerView` | `NSView` | `headerView`, `layoutGuide`, `onWillToggleSidebar` |
| `TabSidebar.SidebarContainerFooterView` | `ARCUI.PassthroughView` | `libraryCellView`, `libraryButton`, `overflowButton`, `downloadsButton`, `spaceSwitcherView`, `usesInlineLayout` |
| `TabSidebar.SidebarViewController` | `NSViewController` | One per Space. Fields: `viewModel`, `tabListView: TabList.TabListView` |
| `TabSidebar.SidebarRootView` | `ARCUI.WindowDraggableView` | Selector: `menuForEvent:` |
| `TabSidebar.PagingContainerViewController` | `NSViewController` | Swipe paging between Spaces |
| `TabSidebar.SidebarResizeRegionView` | `ARCUI.FlippedView` | `panGestureRecognizer`, `doubleClickGestureRecognizer`; selector `cursorUpdate:` |
| `TabSidebar.SidebarResizeAppearanceTransition`, `TabSidebar.SidebarProfileIndicatorButton`, `TabSidebar.LibraryCellView`, `TabSidebar.FooterOverflowButtonView` | | |
| `TabSidebar.SidebarController`, `SidebarContainerController`, `SidebarViewModel`, `SidebarContainerViewModel` | pure Swift | `SidebarContainerViewModel.State`: `shouldDisplayWindowControls`, `focusedSpaceID`, `controlsLayout` (`overflowInHeader`/`overflowInFooter`) |
| `Window.FloatingSidebarContainerView` | `NSView` | Hover-revealed sidebar. `cornerRadius`, `shadowView`, `backgroundView: ARCUI.PopoverBackgroundView`, `backgroundTintView` |

Tab list — module `TabList`:

| Type | Superclass | Notes |
|---|---|---|
| `TabList.TabListView` | `NSView` | Selectors: `layout`, `mouseDown:`, `mouseDragged:`, `handleBackgroundDoubleClick:`, `scrollViewDidScroll`, `updateNewTabFooterVisibility`, `gestureRecognizer:shouldAttemptToRecognizeWithEvent:`, drag-and-drop methods. Fields: `collectionView`, `collectionViewLayout`, `scrollView`, `dockView: TabSurface.TabDockView`, `newTabStickyView`, `topSeparatorView`, `topInset`, `backgroundDoubleClickGestureRecognizer: NSClickGestureRecognizer`, `newTabButtonPinnedEdge` |
| `TabList.TabListView.CollectionView` | `NSCollectionView` | |
| `TabList.TabListCollectionViewLayout` | `NSCollectionViewLayout` | Selectors: `prepareLayout`, `layoutAttributesForElementsInRect:`, `layoutAttributesForItemAtIndexPath:`, `collectionViewContentSize`, `invalidateLayout`. Fields: `contentHeight`, `bottomPadding`, `minimumContentHeight`, `pinnedContentHeight`, `attributesCache`, `dropTargets` |
| `TabList.NewTabCellView` | `TabList.TabActionCellView` (`NSButton`) | `titleFontSize`; parent has `backgroundView`, `iconView`, `titleLabel`, `contentInsets`, selector `handleClick` |
| `TabList.NewTabStickyView`, `TabList.NewTabCellItem` | | Pinned "New Tab" row |
| `TabList.TabListSectionHeaderView`, `TabList.TabListSeparatorView` | `NSView` | Section headers; "close all" separator |
| `TabList.TabListViewModel.State` | struct | `newTabLocation` (`start`/`end`), `stickyNewTabButtonEnabled`, `stickyNewTabButtonPinsToTop`, `showsSectionHeaders`, `isNewTabVisible`, `isWinSparseTabRowsEnabled` |

Tab row — module `TabUI`:

| Type | Superclass | Notes |
|---|---|---|
| `TabUI.TabView` | `NSControl` | Selectors: `layout`, `mouseDown:`, `mouseUp:`, `mouseDragged:`, `menuForEvent:`, `prepareForReuse`. Fields: `contentInsets`, `highlightInsets`, `selectedTabTopExtension`, `backgroundView: TabBackgroundView`, `contentViews` |
| `TabUI.TabBackgroundView` | `NSView` | `contentInsets`, `highlightInsets`, `highlightCornerRadius`, `unselectedFillColor`, `selectionStyle`, `tabShapeView` |
| `TabUI.(TabShapeView)` | `ARCUI.FlippedView` | `shapeLayer`, `shadowLayer`, `tintView`, `gradientBorderLayer`, `fillOpacity`, `shape: SelectedTabShape`, `backgroundStyle` |
| `TabUI.TabContentView` | `NSView` | `titleView: ARCUI.FeatheredTruncatingLabel`, `subtitleView`, `iconView`, `closeButton`, `badgeView` |
| `TabUI.TabGroupView`, `TabUI.TabGroupCellView` | `NSControl` | Folders are "tab groups". `contentInsets`, `expandedBackgroundShapeLayer`, `collapsedBackgroundShapeLayer` |
| `TabUI.TabEditableTextField` | | Inline rename |

Pinned tabs and favourites grid — the "dock":

| Type | Superclass | Notes |
|---|---|---|
| `TabSurface.TabDockView` | `NSView` | Selector: `layout`. Fields: `itemViews`, `itemCornerRadius`, `itemStrokeWidth`, `itemHoverInset`, `contentInsets`, `interItemSpacing`, `minimumItemWidth`, `maximumItemWidth`, `maximumItemsPerRow`, `maximumNumberOfRows`, `itemHeight`, `itemsShouldDisplayRestingBackground` |
| `TabUI.TabDockItemView` | `NSControl` | `itemCornerRadius`, `hoverInset`, `backgroundLayer`, `iconView`, `selectionOutlineView`, `glossGradientLayer`. Selectors: `mouseDown:`, `mouseUp:`, `menuForEvent:`, `updateLayer` |
| `TabUI.PinnedTabBadgeView`, `TabUI.PinnedTabBadgeController` | | |
| `TabSurface.TabDockController`, `TabSurface.TabDockViewModel`, `TabUI.TabFavoritesDockEDUHint*` | pure Swift / views | |
| `WindowBrowserContext.CmdClickFavoriteTabLinksGroupingController` | pure Swift | |

Related strings: menu actions `toggleTabPinned`, `toggleTabRootPinned`, `resetPinnedTabToBaseURL`; utilities `_addTabsToFavorites`, `_addTabsToPinned`, `_removeItemsFromPinnedOrFavorites`; flags `favorites-enabled`, `pinned-tab-hover-close-button-enabled`.

Spaces and profile switcher:

- `TabSidebar.SpaceSwitcherView` (`NSView`), `TabSidebar.SpaceSwitcherItemView` (`NSControl`), `TabSidebar.SpaceSwitcherLayout`
- `Spaces.SpaceSwitcherController`, `Spaces.SpaceSwitcherViewModel`, `Spaces.GlobalSpacesController`, `Spaces.SpaceThemeColorPickerView`, `Spaces.ProfileLinkingView`
- `ProfileIndicator.ProfileIndicatorController`, `ProfileIndicator.ProfileIndicatorTitleView`, `TabSidebar.SidebarProfileIndicatorButton`, `TabSurface.TabDockProfileIndicatorButton`
- `MenuBar.ProfileSwitcherMenuBuilder`; actions `openProfileSwitcher`, `switchToProfile1`…`switchToProfile9`, `selectPreviousSpace`, `selectNextSpace`

Also present: `LiveFolders.*` (GitHub/Bitbucket/Notion live folders), `TabStrip.*` (the horizontal layout), `TabListMenu.*` (overflow menu), `DiaLibrary.*`.

### (b) Toolbar, address field, navigation buttons

All AppKit. In Dia the bar above each page is the "navigation bar"; it is created per content pane.

| Type | Superclass | Notes |
|---|---|---|
| `NavigationBar.NavigationBarViewController` | `NSViewController` | Selectors: `loadView`, `viewDidLoad`, `viewWillLayout`, `didClickAskButton:`, `didClickShareButton:`, `didClickExportLogsButton:`, `didClickCancelComposer`, `presentPaneOverflowMenu`, `presentExpandMenu`. Fields: `sidebarToggleButton`, `backButton`, `forwardButton`, `reloadOrStopLoadingButton`, `assistantBarView`, `askButton`, `advancedChatUpsellButton`, `personalizeButton`, `skillsButton`, `shareCapsuleButton`, `pinnedExtensionsView`, `translateButtonView`, `rootView`, `splitViewButton`, `newTabButton`, `closeButton` |
| `NavigationBar.NavigationBarView` | `ARCUI.WindowDraggableView` | Selectors: `layout`, `viewWillMoveToWindow:`, `viewDidMoveToWindow`. Fields: `backgroundFillView`, `separatorView`, `contentView`, `fadesContentUntilHovered` |
| `NavigationBar.AssistantBarView` | `NSButton` | The URL/title capsule. Selectors: `layout`, `mouseDown:`, `hitTest:`, `didClickPopUpButton:`, `presentOverflowMenu`, `menuForEvent:`. Fields: `titleView: AssistantBarTitleContainerView`, `bookmarkButton`, `splitTabsButton`, `copyLinkButton`, `siteMenuButton`, `loadingIndicator` |
| `NavigationBar.AssistantBarTitleView`, `AssistantBarTitleContainerView` | | Title/URL text |
| `NavigationBar.TextView` | `NSTextView` | Editable URL text. Selectors: `mouseDown:`, `becomeFirstResponder`, `resignFirstResponder`. Fields: `isEditing`, `editingAllowed`, `onClickBackground`, `onPasteAndGo` |
| `NavigationBar.NavigationBarCapsuleButton`, `NavigationBarPaneButton`, `NavigationBarCloseButton`, `NavigationBarExpandButton`, `NavigationBarMinimizeButton`, `ChevronIconView`, `ReloadIconView`, `LoadingIndicatorView` | views | |
| `NavigationBar.NavigationBarViewModel.State` | struct | `url`, `backForwardState`, `displayAskButton`, `sidebarToggle` (`hidden`/`shown`/`reservesCornerSpace`), `displayPageTitleInURLBarPreferenceEnabled`, `urlBarAndNavigationControlsVisibility`, `shouldDisplaySkillsButton`, `shouldDisplayPersonalizeButton`, `forceHidePinnedExtensions`, `paneControls` |
| `NavigationBar.URLBarAndNavigationControlsVisibility` | enum | `visible`, `navigationControlsWithHistory`, `reloadOnly`, `hidden` |
| `NavigationBar.NavigationBarAttributes.DisplayMode` | enum | `newTabPage`, `supertab`, `webContent`, `task`, `bookmarksPage` |
| `ContentPane.ContentPaneViewModel.State` | struct | `isNavigationBarHidden`, `isFocused`, `themeColor` |
| `ContentPane.ContentPaneLiveViewController` | `NSViewController` | Owns `navigationBarViewController`, `navigationBarVerticalOffset`, `bookmarkBarView`, `infoBarViewController`, `variantContainerView` |

A second bar, `TabToolbar.TabToolbarViewController` (`NSViewController`; `TabToolbarTitleView`, `navigationBarHeight`, `alignsWithSidebarHeader`), belongs to the multi-pane "workspace" tab presentation. `BookmarkBar.BookmarkBarView` is the bookmarks bar. Menu actions: `goBack`, `goForward`, `refreshPage`, `toggleShowFullURL`, `copyCurrentURL`, `toggleBookmarksBar`. Flags: `show-toolbar-in-split-view-enabled`, `toolbar-display-height`.

**Inference:** Dia's own state model already has a "navigation bar hidden" notion (`isNavigationBarHidden`, `URLBarAndNavigationControlsVisibility.hidden`), probably used for the new tab page and special content. It is set from pure-Swift controllers, so it cannot be flipped by selector, but it shows the layout code can cope with the bar being absent.

### (c) Command bar, omnibox overlay, new tab

All AppKit. Module `BoostCommandBar`:

| Type | Superclass | Notes |
|---|---|---|
| `BoostCommandBar.CommandBarRootViewController` | `NSViewController` | `loadView`, `viewDidLoad`, `viewWillAppear`, `viewDidAppear` |
| `BoostCommandBar.RootView` | `ARCUI.FlippedView` | Selectors: `layout`, `mouseDown:`, `mouseUp:`. Fields: `inputView`, `suggestionsView`, `toolbarView`, `headerView`, `layoutConfiguration: CommandBarLayoutConfiguration`, `placesToolbarInsideInput` |
| `BoostCommandBar.InputContainerView`, `TextContainerView`, `TextContainerView.(TextView)`, `IconContainerView` | views | Text entry |
| `BoostCommandBar.SuggestionsView`, `SuggestionsView.(TableView)`, `SuggestionTableViewCell`, `SuggestionTitleView` | views | Results list |
| `BoostCommandBar.ToolbarView`, `ToolbarButton`, `ToolbarBackgroundView` | views | Bottom strip (model picker, attach, dictation, send) |
| `BoostCommandBar.CommandBarLayoutConfiguration` | struct | `.Input` (`topPaddingForStandardLayout`, `textLeadingPaddingWithNoIcon`, `iconContainerSize`, …), `.Toolbar` (`height`, `contentEdgeInsets`, `iconButtonDimension`), `.Attachments` |
| `BoostCommandBar.CommandBarController`, `CommandBarViewModel` | pure Swift | `mode: CommandBarMode`, `configuration: CommandBarConfiguration`, `toolbarStyle` |

How it is presented over a page:

- `ContentPane.ContentPaneLiveViewController.(CommandBarPresentationComponents)` holds `commandBarViewController`, `assistantPanelController: AssistantPanelUIBase.AssistantPanelBaseViewController`, `popoverController: DynamicPopover.DynamicPopoverViewController`, `navigationBarTitleGeometry: NavigationBar.AssistantBarTitleGeometry`, `textOffset`.
- `DynamicPopover.DynamicPopoverViewController` (`NSViewController`): `isDraggable`, `isResizable`, `layoutCoordinator` with `minimumSize`, `maximumSize`, `currentAnchorInfo`.
- `AssistantPanelUIBase.AssistantPanelRootView`: `cornerRadius`, `theme` (`borderColor`, `gradientColors`, `shadowColor`), `shadowConfiguration`, `visualStyle` (`assistant`, `go`, `search`, `switch`, `skill`, …).

**Inference:** the command bar opened over a page is a floating panel anchored to the URL capsule's title geometry, not centred in the window.

New tab:

- `NewTabPage.NewTabPageViewController`, `NewTabPage.NewTabPageContentView`, `NewTabPage.LogoView`, plus upsell views (see (f)).
- `TabAdditionGallery.*` (40 classes) is the "+" gallery in workspace tabs.
- `GraphicalCommandBar.CommandBoard*` is a separate "command board" feature (flag `graphical-command-bar-enabled`).

Actions and shortcuts (important for wish 2):

- `MenuBar.MenuAction.WindowAction` cases include `newTab`, `newTabInGroup`, `openCommandBar`, `toggleAskOnPage`, `newAskOnPage`, `focusAskOnPage`, `showTabsInSidebar`, `toggleFocusMode`, `toggleShowFullURL`, `searchTabs`, `expandPeek`, `addSplitViewPane`.
- Shortcuts are user-remappable: `MenuBar.KeyboardShortcutStore` (database-backed), `MenuBar.KeyboardShortcutStoreUtilities` (`_setShortcut`, `_resetActionToDefault`), `MenuBar.MenuAction.RemappableStatus` (`isRemappable`/`notRemappable`), `KeyBindings.KeyBinding.State` (`valid`, `conflict`, `unset`).
- `Window.PlatformWindow` has `commandTHoldTimer` and `isCommandTHoldGestureActive` (a hold-Cmd+T gesture), and overrides `performKeyEquivalent:`, `sendEvent:`, `flagsChanged:`.
- `AnalyticsClient.AnalyticsEventProperties.DiaCommandBarEntryPoint`: `urlBarClick`, `keyboardShortcut`, `menuItem`, `openButton`, `skillsPage`, `cliaOnboarding`.

### (d) Page container, web content view, corner radius, insets

All AppKit.

| Type | Superclass | Notes |
|---|---|---|
| `Window.PlatformWindowViewController` | `NSViewController` | Root of the window. Fields: `contentContainerView: Window.ContentContainerView`, `splitViewController: ARCUI.SplitViewController`, `tabSidebarViewController`, `tabSidebarFloatingContainerView`, `sidebarCornerView`, `tabStripContainerViewController`, `tabPresentationViewController`, `backgroundBaseView`, `backgroundOverlayTintView`, `assistantSidebarViewController`, `peekContainerView`, `tabSurfaceLayoutPresentation` (`anchored`/`hidden`/`floating`). Selectors: `loadView`, `viewDidLoad`, `viewWillLayout`, `viewWillAppear`, `otherMouseUp:` |
| `Window.ContentContainerView` | `NSView` | **The page card.** Fields: `cornerRadius`, `maskedCorners: CACornerMask`, `clipsContentToBounds`, `contentView`, `shadowView: ARCUI.ShadowView`. Selectors: `layout`, `updateLayer`, `wantsUpdateLayer`, `isFlipped` |
| `Window.SplitContentPaneContainerViewController` | `NSViewController` | Per split pane. `additionalTopContentInset`, `shadowView`, `scrimBorderView`, `focusBorderView`, `isAtLeadingWindowEdge`, `isAtTrailingWindowEdge`, `preservesPaneTransitionCornerRadius` |
| `TabPresentation.TabPaneViewController` | `NSViewController` | `cornerRadius: CGFloat?`, `additionalTopContentInset`, `backgroundView` |
| `TabPresentation.PaneShadowView` | `ARCUI.FlippedView` | `cornerRadius`, `shadowConfiguration` |
| `TabPresentation.TabPaneLayoutViewController`, `.PaneFrameView`, `TabPaneDividerView` | | Multi-pane layout |
| `ContentPane.ContentPaneView` | `KeyBindings.KeyboardShortcutInterceptionView` | Selectors: `mouseDown:`, `performKeyEquivalent:` |
| `ContentPane.ContentPaneLiveViewController` | `NSViewController` | `variantViewController` enum: `webContent(ADK2.WebContentContainerViewController)`, `newTabPage`, `webSupertab`, `bookmarksPage`, `error`, `notepad`, `workspaceOnboarding` |
| `ADK2.WebContentContainerViewController` | | Hosts the Chromium view |
| `Window.TabStripClippingView`, `Window.(FocusBorderView)`, `Window.(ScrimBorderView)` | | |

### (e) Window, titlebar, traffic lights, themes, colours, gradients

All AppKit, with a Metal background renderer.

Window:

| Type | Superclass | Notes |
|---|---|---|
| `Window.PlatformWindow` | `NSWindow` | Selectors: `styleMask`, `setStyleMask:`, `performKeyEquivalent:`, `sendEvent:`, `flagsChanged:`, `_usesCustomDrawing`, `becomeKeyWindow`, `makeKeyAndOrderFront:`, `initWithContentRect:styleMask:backing:defer:`. Fields: `nativeWindowButtons: [NSButton]`, `fullscreenTitlebarCoordinator` |
| `Window.PlatformWindowController` | `NSWindowController` | Many `@objc` menu actions: `closeFocusedContent:`, `copyCurrentURL:`, `copyCurrentURLAsMarkdown:`, `navigateTabBack:`, `navigateTabForward:`, `zoomIn:`, `zoomOut:`, `resetZoom:`, `toggleDevTools:`, `performFindAction_find:`, `printFocusedContent:`, and window delegate methods |
| `Window.PlatformWindowThemeFrame` | `NSThemeFrame` | Selectors: `fullScreenTitlebarMaxHeight`, `usesCustomDrawing`, `_shouldFlipTrafficLightsForRTL` |
| `ARCUI.WindowStandardButtons` | `NSView` | Custom traffic-light container. Selectors: `viewDidMoveToWindow`, `zoom:`, `_mouseInGroup:`, `intrinsicContentSize` |
| `ARCUI.WindowDraggableView` | `NSView` | `mouseDownCanMoveWindow`, `mouseDown:`, `mouseUp:` |
| `Window.FullscreenTitlebarCoordinator`, `Window.(MenuBarRevealTrackingAccessoryViewController)` | | |
| `BoostBrowserMac.AppDelegate` | | `application:openURLs:`, `application:openFiles:`, `applicationDidFinishLaunching:`, `newWindowFromDockMenu:`, `newIncognitoWindow:`, `restoreClosedWindow:`, `applicationDockMenu:`, `submitChatQuery:` |
| `BoostBrowserMac.BrowserApp` | `NSApplication` subclass | `sendEvent:`, `sendAction:to:from:`, `validateMenuItem:` |

Themes and background:

| Type | Notes |
|---|---|
| `WindowTreatment.WindowBackgroundView`, `WindowBackgroundBaseView`, `WindowBackgroundOverlayTintView` | `NSView`s. `…OverlayTintView` has selectors `layout`, `updateLayer`, `handleColorPreferencesChangedNotification` |
| `WindowBackground.WindowBackgroundContainerView`, `WindowBackgroundViewLegacy`, `WindowBackgroundViewExperimental`, `WindowBackgroundTranslucencyViewAppKit`, `WindowBackgroundViewModel` | Shared with Arc |
| `WindowThemeUI.WindowThemeBackgroundViewMetal`, `WindowThemeBackgroundMetalRenderer` | Shared with Arc; grain textures; flag `metal-window-background-rendering-enabled` |
| `Window.WindowViewModel.State.BackgroundTintInfo` | `color`, `isNeutralTheme`, `gradientAlpha`, `gradientTopColor`, `themeIntensity`, `themeIntensityBlend` |
| `ColorPalette.SemanticColorPalette`, `ColorPalette.TriTonePalette`, `ColorPalette.ThemePickerView`, `ColorPalette.ThemeOptionButton`, `ColorPalette.SwatchColorPicker`, `ColorPalette.NeutralThemeSwatchView` | Theme model and picker |
| `ThemeIntensityUI.ThemeIntensityViewController`, `IntensityKnob`, `AnchoredPanel` | Intensity control |
| `Spaces.SpaceThemeColorPickerView`, `Spaces.(SpaceContextMenuThemePickerView)` | Per-Space theme |
| `TabPresentation.TabThemeWashView` | `palette`, `materialView`, `tintView` |
| `DynamicWindowAppearance.WindowTopBarAppearance` | `customOpaque`, `themedOpaque`, `translucent`, `defaultOpaque` |
| `DynamicWindowAppearance.NavigationBarColorPalette` | `backgroundColor`, `borderColor`, `foregroundPrimaryColor`, `separatorColor`, `capsuleBackground`, … |
| `BaseModels.WindowTheme.SemanticColorPalette` | Arc's theme palette class, still compiled in |
| `Window.WindowDaylightEffectController`, `Daylight.*` | A lighting effect on panels |

Dia colour sets confirmed from asset catalogs (light / dark, RGBA):

| Bundle | Name | Light | Dark |
|---|---|---|---|
| TabUI | `TabBackgroundSelectedPrimary` | 1,1,1,1 | 0,0,0,1 |
| TabUI | `TabBackgroundSelectedSecondary` | 1,1,1,0.7 | 1,1,1,0.25 |
| TabUI | `TabBackgroundHovered` | 1,1,1,0.55 | 1,1,1,0.16 |
| TabUI | `TabBackgroundPressed` | 1,1,1,0.7 | 1,1,1,0.31 |
| TabUI | `TabBackgroundUnselected` | 0,0,0,0.06 | 1,1,1,0.06 |
| TabUI | `TabTitleSelected` / `TabTitleUnselected` | 0,0,0,1 / 0,0,0,0.68 | 1,1,1,1 / 1,1,1,0.78 |
| TabUI | `TabDockItemRestingBackground` | 0,0,0,0.05 | 1,1,1,0.1 |
| TabUI | `TabGroupSidebarStroke` | 0,0,0,0.1 | 1,1,1,0.1 |
| TabSurface | `TabDockBackground` / `TabDockStroke` | 0,0,0,0.05 / 0,0,0,0.18 | 1,1,1,0.1 / 1,1,1,0.14 |
| Window | `SidebarBorderColor` | 1,1,1,0.3 | 1,1,1,0.3 |
| WindowTreatment | `WindowBackground/BaseTint` | 1,1,1,0.7 | 0,0,0,0.4 |
| WindowTreatment | `WindowContent/BaseTint` | 1,1,1,0.8 | 0.071,0.071,0.071,0.6 |
| WindowTreatment | `WindowTint/BaseGradient/Start` → `Stop` | 1,1,0.843,0.3 → 1,0.851,0.984,0.3 | 0.318,0.424,0.827,0.18 → 1,0.851,0.984,0.18 |
| WindowTreatment | `WindowBackground/OverlayGradient/Start` → `Stop` | 0.886,0.878,1,0.3 → 0.98,0.925,1,0.3 | (same) |

### (f) AI chat buttons and panels

All AppKit.

Buttons in the navigation bar:

- `askButton: NavigationBar.NavigationBarCapsuleButton` on `NavigationBarViewController`; action `didClickAskButton:`; intro popover `NavigationBar.(AskButtonIntroPopoverViewController)`, `AskButtonIntroPopoverPresenter`.
- `advancedChatUpsellButton: NavigationBar.AdvancedChatUpsellButton` with `AdvancedChatUpsellButtonControl`, `AdvancedChatUpsellCardView`, `AdvancedChatUpsellController`, and artwork views `(AdvancedChatSkyView)`, `(AdvancedChatUsageBackgroundView)`.
- `personalizeButton: AssistantPersonalityUI.PersonalizeButton`, `skillsButton: AssistantPersonalityUI.SkillsButton`.
- State flags: `displayAskButton`, `showsAskButtonIntro`, `shouldDisplaySkillsButton`, `shouldDisplayPersonalizeButton`, `NavigationBarPaneControls.showsAskButton`, `.allowsAdvancedChatUpsell`, `.showsBrowserUseLauncher`.

Panels:

- `Window.AssistantSidebarViewController` (`NSViewController`; `isShowingSidebar`, `sidebarWidth`, `assistantPanelViewController`; selectors `handleResizePan:`, `handleResizeDoubleClick:`).
- `AssistantPanel.AssistantPanelContentViewController`, `AssistantPanelHeaderView`, `AssistantPanelResponseViewController`.
- `WindowBrowserContext.AssistantOverlayViewController`, `AssistantOverlayController`.
- `ChatHistoryPanel.ChatHistoryPanelViewController`, `ChatHistoryPanelRootView`, `ChatCellView`.
- `SupertabFrontend.*` (322 classes) is the chat tab UI itself; `SupertabEngine.*` (438) is the engine.

Upsells and promos:

- `AppsUpsellBar.AppsUpsellBarView`, `AppsUpsellBarController`, `SingleAppUpsellController`, `NewSingleAppUpsellController`
- `NewTabPage.ConnectAppsUpsellView`, `ConnectAppsUpsellCardStackView`, `NewTabPageUpsellController`, `WelcomePostcardTeaserView`, `(TeaserButton)`, `(TrialGuideStampCardButton)`
- `AssistantPanel.ContextBundleUpsellView`, `ContextBundleUpsellController`
- `AppUpsell.AppUpsellController`, `InChatUpsellController`, `RebrandedUpsellContentView`
- `ContentPane.PasswordsAndCookiesUpsellView`, `CleanTabs.CleanTabsUpsellView`, `Window.CalendarPinPromoView`
- `BoostCommandBar.ChatUsageView`, `ChatUsageCardHost`, `PowerUp.CommandBarPowerUpView`
- `UpdateBanner.UpdateBannerController`, `MorningBriefTeaser.MorningBriefTeaserController`, `TrialGuide.TrialGuideStampCardView`, `SkillsSuggestions.TrySkillBannerView`
- Preference field `WindowLayoutPreferences.hasDismissedSidebarUpsellDialog`

Feature-flag strings (server-driven; see note in Part 5): `clia-in-app-upsell-enabled`, `clia-in-chat-upsell-enabled`, `clia-command-bar-upsell-enabled`, `command-bar-apps-upsell-enabled`, `new-tab-page-connect-apps-upsell-enabled`, `new-tab-page-single-app-upsell`, `ask-on-page-chat-bar-single-app-upsell-enabled`, `clean-tabs-upsell-enabled`, `context-bundles-aop-upsell-enabled`, `passwords-and-cookies-import-upsell-enabled`, `ask-in-page-enabled`, `chat-history-panel-enabled`.

### (g) Peek and Little windows

Peek exists and is AppKit:

- `TabPresentation.PeekViewController` (`NSViewController`), `TabPresentation.PeekHostView` (`NSView`; `expandedFrame`, `sourceRectInWindow`, `sourceCornerRadius`, `cardView`, `isExpanded`; selectors `mouseDown:`, `cancelOperation:`, `scrollWheel:`, `layout`), `TabPresentation.PeekHost`, `PeekTransitionCoordinator`, `PeekExpansionFlight`, `TabPeekController`, `TabPeekViewModel`.
- `TabUI.TabPeekStatusView`, `TabPeekTileView`.
- `Window.PlatformWindowViewController` fields `peekContainerView`, `legacyPeekHost`, `isPresentingLegacyPeek`.
- Actions `expandPeek`, `expandPeekAlternate`, `expandPeekIntoNewTab`; flags `peek-expand-buttons-redesign-enabled`, `peek-expansion-flight`.

Little Arc does not exist in Dia:

- No `LittleBrowser` module, no `LittleBrowserWindow`, no `LittleWindowViewController`.
- Leftovers only: preference-key strings `openExternalLinksInLittleBrowserEnabled`, `globalLittleBrowserHotkeyEnabled`, `optionCommandClickLittleArcEntryPointEnabled`, `autoArchiveLittleArcTimeThreshold`; flag strings `little-arc-shows-under-command-bar-enabled`, `little-arc-windowing-behavior-fix-enabled`, `add-show-and-close-little-arc-window-to-dock-menu`; analytics cases `newLittleWindowOpen`, `littleArcPlaceholderClick`; and `BoostLinkRouting.StoredDestination.littleArc`, which is part of an importer for Arc's link-routing rules (`BoostLinkRouting.ArcLinkRule`). Whether any Dia code reads those keys cannot be told statically; the absence of any window class suggests not.

Nearest native equivalents:

- `Popup.PlatformPopupWindow` (`NSWindow`), `Popup.PlatformPopupWindowController`, `Popup.PlatformPopupViewController`, `Popup.PopupContentView`, `Popup.PopupNavigationBarView` (title, URL, downloads, pinned extensions), `Popup.PopupViewModel.State` (`url`, `title`, `favicon`, `secureContext`). This is the `window.open()` popup: a small chromeless window with a slim title bar.
- `Application.(PreviewPopupWindowController)`, `Application.PreviewPopupController`.
- External link handling: `BoostBrowserMac.AppDelegate -application:openURLs:`, `OpenURLClient.OpenURLEventManager`, `Window.WindowExternalLinkRoutingController`, `BoostLinkRouting.LinkRoutingController`, `BoostLinkRouting.ExternalLinkRule` (`pattern`, `scope`, `spaceID`). Dia can already route external links by rule to a chosen Space (flag `link-routing-enabled`).
- PiP windows: `PIP.PIPWindowController`, `PictureInPicture.PIPWindowController` (not a browsing window).

### (h) Gesture and click handling in the sidebar

| Where | What |
|---|---|
| `TabList.TabListView` | Field `backgroundDoubleClickGestureRecognizer: NSClickGestureRecognizer`; action selector `handleBackgroundDoubleClick:`; also `mouseDown:`, `mouseDragged:`, `gestureRecognizer:shouldAttemptToRecognizeWithEvent:`; field `groupAreaHoverMouseUpMonitor` |
| Delegate chain | String `sidebarContainerController(_:didDoubleClickBackgroundInInstance:modifierFlags:)` (a Swift delegate method on `TabSidebar.SidebarContainerController.Delegate`, implemented by `Window.WindowController`) |
| Result | `AnalyticsClient.AnalyticsEventProperties.TabOpenSource.sidebarEmptySpaceDoubleClick`, string `sidebar_empty_space_double_click` |
| `TabSidebar.(SidebarContainerRootView)` | `menuForEvent:` (empty-area context menu; flag `empty-space-context-menu-edit-profile-enabled`), `scrollWheel:`, `swipeWithEvent:`, `otherMouseUp:` |
| `TabSidebar.SidebarRootView` | `menuForEvent:` |
| `TabSidebar.SidebarHeaderView` / `ARCUI.WindowDraggableView` | `mouseDown:`, `mouseUp:`, `mouseDownCanMoveWindow` (drag window from header) |
| `TabSidebar.SidebarResizeRegionView` | `doubleClickGestureRecognizer` → `SidebarContainerViewController -handleResizeDoubleClickGestureRecognizer:` |
| `TabUI.TabView`, `TabUI.TabDockItemView` | `mouseDown:`, `mouseUp:`, `menuForEvent:` |
| `TabList.TabActionCellView` | `handleClick`, `mouseUp:`; field `onMouseDown` |
| `Window.WindowController` | Fields `priorSelectedTabIDOnMouseDown`, `pendingMultiSelectionClick` |
| Other strings | `handleTopBarDoubleClick`, `handleWebContentDoubleClick`, `AppleActionOnDoubleClick`, `appleDoubleClickOnTitleBehaviour` (titlebar double-click follows the system setting) |

**Inference:** double-clicking empty sidebar space in Dia today opens a new tab. Since Dia's new tab page is itself a command-bar-first page, the behaviour is already close to Arc's; the difference is that it creates a tab instead of floating a bar over the current page.

### AppKit versus SwiftUI by area

| Area | Verdict |
|---|---|
| (a) Sidebar, rows, dock, folders, Spaces | AppKit (`NSView`, `NSControl`, `NSCollectionView`, custom `NSCollectionViewLayout`) |
| (b) Toolbar and URL field | AppKit (`NSViewController`, `NSButton`, `NSTextView`) |
| (c) Command bar | AppKit; presented in a custom popover view controller |
| (d) Page container | AppKit |
| (e) Window, traffic lights, themes | AppKit + CoreAnimation + Metal |
| (f) AI buttons, panels, upsells | AppKit. Chat content in `SupertabFrontend` is mostly AppKit too; some of it is web content (`web-chat-resources/`) |
| (g) Peek, popup | AppKit |
| (h) Gestures | AppKit responders and `NSGestureRecognizer` |
| Settings, onboarding | Mixed; this is where most SwiftUI lives (`Preferences` has 130 classes; `BaseModels.ThemeAwareHostingView` wraps SwiftUI) |

---

## Part 3 — Arc reference and side-by-side

Arc's architecture differs: it uses The Composable Architecture (`ComposableArchitecture.Store`, `ViewStore`, one big `SharedWindowFeature.WindowAction` enum) with AppKit views in the main module `Arc` and more SwiftUI in feature modules. Dia was rewritten around `Core.Controller` + `…ViewModel` + AppKit views. They share foundation libraries, not the browser chrome.

### Arc catalogue (brief)

Sidebar:
- `Arc.SidebarViewController`, `Arc.SidebarView` (`ARCUI.HoverableView`), `Arc.SidebarSpaceViewController`, `Arc.SidebarPagingContainerViewController`, `Arc.SidebarPagingContainerCollectionViewLayout`, `Arc.SidebarHeaderView`, `Arc.SidebarSectionHeaderView`, `Arc.SidebarTableRowView`, `Arc.SidebarResizeRegionView`, `Arc.FloatingSidebarBackgroundView`, `Arc.SidebarDragRegionWindow`, `Arc.SidebarClearButton`, `Arc.SidebarTidyButton`
- Rows: `Arc.TabCellView`, `Arc.TabCellState`, `Arc.TabCellRegionalBackgroundView`, `Arc.NewTabCellView`, `Arc.SidebarCellImageContainerView`, `Arc.SplitViewCellView`, `Arc.UnpinnedSectionDividerCellView`, `Arc.UnpinnedSectionHeaderCellView`, `SidebarUI.CellSelectionStateView`, `ARCUI.SidebarCellButton`, `FolderIcon.FolderIconView`
- Favourites grid ("top apps"): `SidebarDock.SidebarDockView`, `SidebarDock.SidebarDockCollectionViewLayout` (`layoutWidth`, `layoutStyle`), `SidebarDock.SidebarDockItemView`, `SidebarDock.SidebarDockCollectionViewItem`, `BaseModels.TopApp`
- Constants holders (values compiled, not readable): `SidebarUIConstants.SidebarUIConstants`, `BaseModels.SidebarHeaderWidthLayout` (`regular`, `compact`, `narrow`)
- Storage: `SidebarDataStore.SidebarDataStoreImpl`, bundle `ARC_StorableSidebar.bundle`

URL in sidebar:
- `Arc.SidebarHeaderView` (`NSView`) with fields `buttons: Arc.BrowserNavigationButtons`, `commandBarPlaceholderView: Arc.CommandBarPlaceholderView`, `commandBarContainer`, `stackView: NSStackView`
- `Arc.CommandBarPlaceholderView`, `Arc.CommandBarPlaceholderTextView`, `Arc.CommandBarPlaceholderTextMaskView`, `Arc.CommandBarPlaceholderButtonsView`, `Arc.CommandBarPlaceholderStatusButton`, `Arc.CommandBarIconView`
- `Arc.SidebarHeaderView.ViewState`: `sidebarPresentation`, `sidebarHovered`, `commandBarPlaceholderDisplayStyle`, `isCommandBarFocusedInSidebar`, `bottomInset`
- Optional toolbar: `Arc.TopBarPanelContainerView`, `Arc.TopBarPanelView` (SwiftUI struct), `Arc.TopBarPanelViewModel`, `Arc.TopBarPanelConstants`; preference key `topBarURLEnabled`
- `URLInputter.URLInput` is a different thing (link input for Easels/notes)

Command bar (module `CommandBar`):
- `CommandBar.CommandBarContainer`, `CommandBar.CommandBarView`, `CommandBar.CommandBarInputContainer`, `CommandBar.CommandBarTextField`, `CommandBar.SuggestionsView`, `CommandBar.CommandBarSuggestionRowView`, `CommandBar.DefaultSuggestionView`, `CommandBar.StandardCommandBarInstance`
- `CommandBar.CommandBarLayoutDisposition`: `overCommandBarPlaceholder`, `overFocusedContent`, `centered`, `overContentPanel`
- `Arc.WindowViewController.CommandBarPresentationAndPlacement.Placement`: `topLeftCommandBar(CGRect)`, `centeredInView(NSView)`, `onContentPanel(NSView)`
- `CommandBar.CommandBarViewState`: `isCentered`, `cornerRadius`, `allowTextBasedSizing`, `borderDisplayType`
- Entry points (`CommandBarEntryPoint`): `keyboardShortcutT`, `keyboardShortcutL`, `sidebarDoubleClick`, `sidebarNewTabButton`, `sidebarPlusButton`, `placeholderClick`, `topBarURL`, `newLittleWindowOpen`, `littleArcPlaceholderClick`
- Sidebar double-click: reflection string `onDidDoubleClickSidebarBackground`

Little Arc:
- `Arc.LittleBrowserWindow` (an `NSPanel`), `Arc.LittleWindowViewController`, module `LittleBrowser` (`LittleBrowserMoveMenuWindowController`, `LittleBrowserNUXView`, `LittleBrowserDownloadsTrayViewController`)
- `Arc.LittleBrowserWindow.LayoutState`: `style` (`anchored`/`floating`), `hasMovedWindow`, `restorableFloatingFrame`
- Preferences: `openExternalLinksInLittleBrowserEnabled`, `globalLittleBrowserHotkeyEnabled`, `optionCommandClickLittleArcEntryPointEnabled`, `autoArchiveLittleArcTimeThreshold`

Page container:
- `Arc.WebContentViewController`, `Arc.WebContentViewController.WebContentHostingView`, `Arc.(WebContentViewControllerSplitView)`, `ARCUI.SplitViewContentPaneView`, `Arc.SplitViewContentPlaceholderView`, `ContentPanel.*`
- Constants holders: `BaseAssets.WebViewConstants`, `WindowContents.SplitScreenConstants`; field-name strings `contentCornerRadius`, `contentInset`, `windowButtonMargin`, `effectiveSidebarWidth`, `sidebarWidth`

Themes:
- `BaseModels.WindowTheme` { `background`, `windowAppearance`, `primaryColorPalette`, `semanticColorPalette` }
- `BaseModels.WindowTheme.Background.Style.ColorType`: `basicColor`, `blendedSingleColor`, `blendedGradient`
- `…BlendedGradientConfiguration`: `baseColors`, `overlayColors`, `translucencyStyle`, `modifiers`, `wheel` (`complimentary`/`analogous`)
- `…BlendedBackgroundModifiers`: `noiseFactor`, `intensityFactor`, `overlay` (`grain`, `sand`, `denim`, `tweed`)
- `BaseModels.WindowTheme.PrimaryColorPalette`: `tintedLight`, `midTone`, `shaded`, `shadedDark`
- `BaseModels.WindowTheme.SemanticColorPalette`: `foregroundPrimary`, `foregroundSecondary`, `foregroundTertiary`, `maxContrastColor`, `minContrastColor`, `backgroundExtra`, `background`, `focus`, `hover`, `cutoutColor`, `title`, `subtitle`
- UI: `SpaceStyleEditor.*` (SwiftUI), `WindowThemeUI.WindowThemeBackgroundViewMetal`, `Arc.AnimatedGradientView`

### Side-by-side

| Concept | Arc name | Dia equivalent | Same code? |
|---|---|---|---|
| Sidebar controller | `Arc.SidebarViewController`, `Arc.SidebarView` | `TabSidebar.SidebarContainerViewController`, `TabSidebar.SidebarViewController`, `TabSidebar.SidebarRootView` | No, rewritten |
| Sidebar header | `Arc.SidebarHeaderView` | `TabSidebar.SidebarHeaderView` | Same name, different class (Dia's has no URL field) |
| URL shown in sidebar | `Arc.CommandBarPlaceholderView` | **absent** (URL lives in `NavigationBar.AssistantBarView` above the page) | — |
| Navigation buttons in sidebar | `Arc.BrowserNavigationButtons` | absent in sidebar; `backButton`/`forwardButton`/`reloadOrStopLoadingButton` on `NavigationBar.NavigationBarViewController` | No |
| Optional top toolbar | `Arc.TopBarPanelContainerView` | `NavigationBar.NavigationBarView` (always on for web content) | No |
| Tab row | `Arc.TabCellView` | `TabUI.TabView` + `TabUI.TabContentView` + `TabUI.TabBackgroundView` | No |
| New Tab row | `Arc.NewTabCellView` | `TabList.NewTabCellView`, `TabList.NewTabStickyView` | Same name, different class |
| Tab list layout | `Arc.SidebarPagingContainerCollectionViewLayout` | `TabList.TabListCollectionViewLayout` | No |
| Favourites grid | `SidebarDock.SidebarDockView`, `SidebarDockItemView` | `TabSurface.TabDockView`, `TabUI.TabDockItemView` | No, same idea |
| Pinned section | pinned items above `Arc.UnpinnedSectionDividerCellView` | pinned tabs + `TabList.TabListSeparatorView` | No |
| Folders | Arc folders (`FolderIcon.FolderIconView`) | Tab groups: `TabUI.TabGroupView`, `TabUI.TabGroupCellView` | No |
| Spaces switcher | Arc Spaces (`Arc.SidebarSpaceViewController`) | `Spaces.*`, `TabSidebar.SpaceSwitcherView` | No |
| Profile switcher | `ProfilesUI.*` | `ProfileIndicator.*`, `MenuBar.ProfileSwitcherMenuBuilder` | No |
| Sidebar resize | `Arc.SidebarResizeRegionView` | `TabSidebar.SidebarResizeRegionView` | Same name, rewritten |
| Floating (hover) sidebar | `Arc.FloatingSidebarBackgroundView` | `Window.FloatingSidebarContainerView`, `WindowTabLayoutPresentation.floating` | No |
| Empty-sidebar double-click | `onDidDoubleClickSidebarBackground` → command bar (`sidebarDoubleClick`) | `TabList.TabListView -handleBackgroundDoubleClick:` → new tab (`sidebarEmptySpaceDoubleClick`) | No |
| Command bar | `CommandBar.CommandBarContainer`, `CommandBarView` | `BoostCommandBar.CommandBarRootViewController`, `BoostCommandBar.RootView` | No |
| Command bar placement | `CommandBarLayoutDisposition.centered` / `overCommandBarPlaceholder` | `DynamicPopover.DynamicPopoverViewController` anchored to `NavigationBar.AssistantBarTitleGeometry` | No |
| Cmd+T | `keyboardShortcutT` → command bar | `MenuAction.WindowAction.newTab` (separate `openCommandBar` exists) | No |
| Little Arc | `Arc.LittleBrowserWindow`, `LittleBrowser.*` | **absent**; nearest `Popup.PlatformPopupWindow` | — |
| Peek | `PeekState`, `ModalContent.*` | `TabPresentation.PeekViewController`, `PeekHostView` | No |
| Page container | `Arc.WebContentViewController` | `Window.ContentContainerView`, `ContentPane.ContentPaneLiveViewController`, `ADK2.WebContentContainerViewController` | No |
| Split view | `ARCUI.SplitViewController` | `ARCUI.SplitViewController` | **Yes** |
| Theme model | `BaseModels.WindowTheme` | `ColorPalette.SemanticColorPalette`, `ColorPalette.TriTonePalette`, `ThemeIntensity`; `BaseModels.WindowTheme.SemanticColorPalette` still present | Partly |
| Theme editor | `SpaceStyleEditor.*` | `ColorPalette.ThemePickerView`, `ThemeIntensityUI.*`, `Spaces.SpaceThemeColorPickerView` | No (simpler in Dia) |
| Metal grain background | `WindowThemeUI.WindowThemeBackgroundViewMetal` | `WindowThemeUI.WindowThemeBackgroundViewMetal` | **Yes** (8 classes identical) |
| Window background | `WindowBackground.*` | `WindowBackground.*` + new `WindowTreatment.*` | **Yes** (6 classes) |
| Traffic lights | `ARCUI.WindowStandardButtons` | `ARCUI.WindowStandardButtons` | **Yes** |
| Shared view toolkit | `ARCUI.*` | `ARCUI.*` | **Yes**: 159 identical class names (`FlippedView`, `HoverableButton`, `ShadowView`, `PopoverBackgroundView`, `GradientView`, `FeatheredTruncatingLabel`, `WindowDraggableView`, `SidebarCellButton…`, `MovableWindow`) |
| Key bindings | `KeyBindings.*` | `KeyBindings.*` | **Yes** |
| PiP | `PictureInPicture.*` | `PictureInPicture.*` | **Yes** |
| Asset bundles | `ARCClients_BaseAssets`, `ARCUI_ARCUI`, `ARC_WindowThemeUI` | Same three bundles present | **Yes**; sidebar/tab-cell colour sets byte-for-value identical |
| Easels, Boosts, Notes, Archive, Air Traffic Control UI | `EaselUI.*`, `BoostsEditor.*`, … | absent (only an Arc link-rule importer) | — |

Totals: 749 class names are common to both binaries. Almost all are libraries (ARCUI 159, SwiftSoup 117, LaunchDarkly 52, Datadog, ADK 30). The browser chrome itself shares essentially nothing by class, so "shared code" helps with building blocks (ARCUI views, Arc colour assets, theme renderer), not with behaviour.

---

## Part 4 — Arc's look: measurable facts

### 4.1 Confirmed from files

Sidebar and tab colours. Source: `ARCClients_BaseAssets.bundle/Contents/Resources/Assets.car` and Arc's main `Assets.car`. The BaseAssets values are identical in Dia's copy of the same bundle, so they can be loaded by name inside Dia.

| Colour set | Light (RGBA) | Dark (RGBA) |
|---|---|---|
| `TabCellBackgroundCurrent` (selected row) | 1, 1, 1, 0.85 | 0.98, 0.984, 1, 0.2 |
| `TabCellBackgroundContentVisible` (visible in split) | 1, 1, 1, 0.7 | 0.98, 0.984, 1, 0.15 |
| `TabCellBackgroundMutiselected` (sic) | 0, 0, 0, 0.1 | 0.98, 0.984, 1, 0.1 |
| `SidebarItemBackground` | 0.055, 0.059, 0.063, 0.05 | 0.98, 0.984, 1, 0.1 |
| `SidebarItemHoveredBackground` | 0.055, 0.059, 0.063, 0.1 | 0.98, 0.984, 1, 0.15 |
| `SidebarForeground` | 0, 0, 0, 0.3 | 1, 1, 1, 0.45 |
| `SidebarForegroundDarker` | 0, 0, 0, 0.45 | 1, 1, 1, 0.45 |
| `SidebarSeparator` | 0, 0, 0, 0.15 | 1, 1, 1, 0.15 |
| `SidebarBorderColor` (main catalog) | 1, 1, 1, 0.3 | 1, 1, 1, 0.3 |
| `TabListOverlapBorder` (main) | 0, 0, 0, 0.05 | 1, 1, 1, 0.05 |
| `StandaloneButtonBackground` | 0, 0, 0, 0.08 | 1, 1, 1, 0.15 |
| `FloatingScrimBorder` | 0, 0, 0, 0.1 | 1, 1, 1, 0.2 |
| `Shadow` | 0, 0, 0, 0.2 | 0, 0, 0, 0 |
| `LoadingPageBorder` | 0.047, 0.314, 1, 1 | 0.165, 0.714, 0.965, 1 |
| `FocusRing` | 0.271, 0.541, 1, 1 | — |
| `BrandBlue` | 0.192, 0.224, 0.984, 1 | — |

URL placeholder in the sidebar (main catalog):

| Colour set | Light | Dark |
|---|---|---|
| `CommandBarPlaceholderText` | 0, 0, 0, 0.6 | 1, 1, 1, 0.6 |
| `CommandBarPlaceholderPlaceholderText` | 0, 0, 0, 0.3 | 1, 1, 1, 0.3 |
| `CommandBarPlaceholderIconLockSecure` | 0, 0, 0, 1 | 1, 1, 1, 1 |
| `CommandBarPlaceholderIconLockInsecure` | 0.961, 0.216, 0.078, 1 | 0.949, 0.369, 0.42, 1 |
| `CommandBarIconActiveBackground` | 1, 1, 1, 1 | 0.1, 0.1, 0.1, 1 |
| `CommandBarPlaceholderIncognitoBackground` (BaseAssets) | 1, 1, 1, 0.15 | — |

**Inference:** the URL pill's resting fill is `SidebarItemBackground` and its hover fill `SidebarItemHoveredBackground` (the Little Arc equivalents, `LittleBrowserCommandBarPlaceholderBackground` and `…Hovered`, have exactly those values). To be confirmed by screenshot.

Command bar (`ARC_CommandBar.bundle`):

| Colour set | Light | Dark |
|---|---|---|
| `CommandBarTextPrimaryColor` | 0, 0, 0, 0.8 | 1, 1, 1, 0.8 |
| `CommandBarTextSecondaryColor` | 0, 0, 0, 0.33 | 1, 1, 1, 0.33 |
| `CommandBarRowHoverBackgroundColor` | 0, 0, 0, 0.05 | 1, 1, 1, 0.05 |
| `CommandBarHairlineDividerColor` | 0, 0, 0, 0.1 | 1, 1, 1, 0.1 |
| `CommandBarAccessoryBackgroundColor` | 0, 0, 0, 0.05 | 1, 1, 1, 0.05 |
| `CommandBarAccessoryForegroundColor` | 0, 0, 0, 0.5 | 1, 1, 1, 0.66 |
| `CommandBarSuggestionHintPillText` | 0.271, 0.541, 1, 1 | 0.98, 0.984, 1, 0.33 |
| `TypeTravelCapsuleBackground` | 0.92, 0.92, 0.92, 1 | 0.067, 0.106, 0.192, 1 |
| `SecondaryWindowInputBackground` | 0.98, 0.984, 1, 1 | 0.055, 0.059, 0.063, 1 |
| `SecondaryWindowInputBorder` | 0.055, 0.059, 0.063, 0.1 | 0.98, 0.984, 1, 0.2 |
| `PopoverBackground` (ARCUI) | 0.98, 0.984, 1, 1 | 0.082, 0.11, 0.188, 1 |
| `PopoverShadow` (BaseAssets) | 0.082, 0.11, 0.196, 0.3 | 0.082, 0.11, 0.196, 0.8 |

Two near-neutral tones recur across Arc: "ink" 0.055, 0.059, 0.063 (#0E0F10) and "paper" 0.98, 0.984, 1 (#FAFBFF).

Theme definitions:

- The theme is data, not assets (see `BaseModels.WindowTheme` in Part 3): one to several base colours, a colour wheel mode (`complimentary`/`analogous`), `noiseFactor`, `intensityFactor`, a texture overlay, light/dark/auto translucency.
- Texture images in `ARC_WindowThemeUI.bundle` (also in Dia): `grain` (155×155 @1x), `sand` (96×96), `denim` (300×300), `tweed` (128×128), plus `*_metal` 100×100 variants; shader in `default.metallib`.
- Colour-picker presets in `ARC_SpaceStyleEditor.bundle`: `ColorPickerPastel1…9`, `ColorPickerDrab1…9`, `ColorPickerGreyscale1…9`; and `ColorPickerBrand1…9` in BaseAssets. Examples: `ColorPickerPastel3` 0.924, 0.825, 0.918; `ColorPickerPastel8` 0.88, 0.95, 0.984; `ColorPickerBrand4` 0.949, 0.369, 0.42; `ColorPickerBrand8` 0.496, 0.721, 0.838; `ColorPickerDrab9` 0.176, 0.267, 0.408. Full list in `/private/tmp/claude-501/s/180531246990/scratchpad/recon/arc.assets.summary.txt`.
- Lottie files `sun.json`, `moon.json`, `automatic.json` for the light/dark toggle.
- No JSON or plist theme presets exist in the bundle. A user's actual theme is stored in user data, which I did not read.

Icon assets for sidebar controls:

| Asset | Location | Size |
|---|---|---|
| `icon-browser-navigation-sidebar`, `-reload`, `-force-reload`, `-clear-cookies` | main `Assets.car` | vector/template |
| `cmd-t` (shortcut hint art), `CellDropShadow`, `gradient`, `SidebarMobileIcon`, `SidebarMobileIconFill` | main `Assets.car` | — |
| `add-tab`, `add-space`, `split-add-right`, `split-add-bottom` | `ARC_SidebarPlusButton.bundle` | 28×28 @1x |
| `tab`, `folder`, `space`, `note`, `easel`, `boost` | `ARC_SidebarPlusButton.bundle` | 32×32 @1x |
| `ArchiveIcon`, `LibraryIcon`, `SettingsIcon`, `SmallCloseButton`, `FolderEllipsesLight`/`Dark`, `icon-split-puzzle`, `icon-window-control-puzzle`, `broom-stick`, `CircleCutout`, `EmptyFavicon` | `ARCClients_BaseAssets.bundle` (also in Dia) | — |
| Icon fonts | `ARCClients_Icons.bundle`: `icomoon.ttf`, `ionicons.ttf` | — |

Back/forward chevrons and most row glyphs are SF Symbols referenced by name in code (strings such as `chevron.backward`, `chevron.forward`, `arrow.clockwise` appear), not image assets.

Fonts:

- `ARCClients_FontsManager.bundle` ships ABC Favorit (+ Lining, Mono), ABC Oracle, EB Garamond, GT Ultra, Inconsolata, Inter, Marlin (+ Soft, Soft SQ), National 2, Nunito, Pitch (+ Sans), Söhne (+ Breit), Space Mono. Dia ships a subset plus `Exposure`.
- **Inference:** these are for Easels, notes, onboarding and marketing surfaces. The sidebar and command bar use the system font through AppKit calls; no font name is bound to sidebar rows in any resource. Sizes and weights are compiled in.

Other confirmed structure:

- Sidebar header has three width modes: `BaseModels.SidebarHeaderWidthLayout` = `regular`, `compact`, `narrow`.
- Command bar placements: `topLeftCommandBar`, `centeredInView`, `onContentPanel`; view state carries a `cornerRadius` value (number not readable).
- Little Arc window is an `NSPanel` with `anchored`/`floating` styles.
- `MainMenu.nib` is the only nib; it defines the menu bar, not window geometry.

### 4.2 Not determinable statically (measure from screenshots)

These live as compiled Swift constants (in `SidebarUIConstants.SidebarUIConstants`, `BaseAssets.WebViewConstants`, `Arc.TopBarPanelConstants`, `WindowContents.SplitScreenConstants`, `ARCUI.MovableWindowConstants`, `ArcTooltip.TooltipConstants.Layout`) with stripped symbols, or as user data. Only the field names are visible (`sidebarWidth`, `effectiveSidebarWidth`, `contentCornerRadius`, `contentInset`, `windowButtonMargin`, `minWidth`, `maxWidth`).

| Item | Status |
|---|---|
| Sidebar default, minimum and maximum width | Not in files |
| Tab row height, row spacing, row corner radius, favicon size, leading/trailing padding | Not in files |
| Favourites grid: tile size, columns, gap, tile radius | Not in files |
| URL pill height, radius, padding | Not in files |
| Page card corner radius and inset from window edges | Not in files |
| Page card shadow radius/offset (colour is known: `Shadow`) | Not in files |
| Sidebar font sizes and weights | Not in files |
| Command bar width, row height, corner radius, vertical position | Not in files |
| Little Arc default window size and radius | Not in files |
| Traffic-light position in the sidebar | Not in files |
| Any specific theme gradient (it is per-Space user data) | Not in app bundle |
| How base colour + intensity + noise map to on-screen pixels | In `default.metallib` and code; needs disassembly or pixel sampling |

Disassembling the constant accessors could recover some numbers, but screenshots at known scale will be faster and are what the eye judges anyway.

---

## Part 5 — Feasibility read

Preconditions that apply to every rating below:

- Ratings assume a working way to run code inside Dia. Part 1.6 shows that is not free: hardened runtime without library-validation exemption, plus Dia's own injected-image and signature check with telemetry and a warning dialog. That is the first thing to resolve, and it may change the plan more than any single item here.
- Dia auto-updates (8-hour check). Private Swift types have hashed runtime names that can change between builds; public type names and ivar names are more stable but not guaranteed.
- Feature flags (LaunchDarkly, `BoostFeatureFlags`) are fetched from the server per account. I found no local override file in the bundle. There is an `Application.FeatureFlagsWindowController` (a debug window); whether Release builds expose it is unknown.
- Things worth trying first because they need no injection: Dia's own settings (tab layout, shortcuts, theme, "show full URL"), the `tab layout` AppleScript property, and macOS Accessibility.

| # | Wanted change | Rating | Evidence and approach |
|---|---|---|---|
| 1 | Page URL at top of sidebar; no toolbar above the page | **Medium** (two halves: toolbar removal medium, URL pill medium; fragile together) | Sidebar layout is native (`WindowTabLayoutStyle.sidebar`, action `showTabsInSidebar`, AppleScript `tab layout`). The toolbar is `NavigationBar.NavigationBarView` owned by `NavigationBar.NavigationBarViewController` inside `ContentPane.ContentPaneLiveViewController`; all are ObjC classes with hookable `layout`/`viewWillLayout`/`viewDidLayout`. Dia's model already allows a hidden bar (`ContentPaneViewModel.State.isNavigationBarHidden`, `URLBarAndNavigationControlsVisibility.hidden`), but those are pure-Swift state. A URL pill can be added as a new `NSView` in `TabSidebar.SidebarHeaderView` (it has an `NSStackView` field `stackView`) or above `TabList.TabListView` (`topInset`). The URL can be read without touching Swift internals via AppleScript (`URL` of `active tab`) or from the title view. Costs: the bar also hosts back/forward/reload, extensions, the site menu, split controls and the Ask button, which would need a new home or shortcuts only; and the command bar anchors to `navigationBarTitleGeometry`, so hiding the bar may misplace it (ties into item 2). |
| 2 | Cmd+T opens a floating command bar over the current page | **Easy to trigger, medium to make Arc-like** | `MenuBar.MenuAction.WindowAction` has both `newTab` and `openCommandBar`; shortcuts are remappable and persisted (`MenuBar.KeyboardShortcutStore`, `RemappableStatus.isRemappable`). Likely achievable in Dia's shortcut settings with no code: move Cmd+T to "Open Command Bar". To verify in the app: that the settings UI allows it, and what `openCommandBar` does on submit. **Inference:** it behaves like Cmd+L (navigates the current tab) and appears as a popover anchored to the URL capsule (`DynamicPopover.DynamicPopoverViewController`), not centred. Centring is a frame change on an AppKit view controller (medium). Making "Enter opens a new tab" is command-bar logic in pure Swift (`BoostCommandBar.CommandBarController`), which would be hard; a workaround is new-tab-then-open. `Window.PlatformWindow` also has a hold-Cmd+T gesture (`commandTHoldTimer`) that may interact. |
| 3 | Double-click empty sidebar space opens the floating command bar | **Easy** | The hook point exists and is ObjC-visible: `TabList.TabListView -handleBackgroundDoubleClick:` fed by `backgroundDoubleClickGestureRecognizer`. Today it leads to a new tab (`TabOpenSource.sidebarEmptySpaceDoubleClick`). Replace that one method's body with "perform the Open Command Bar menu item". Depends on item 2 for what the bar looks like. Without injection: already opens a new tab, whose page is command-bar-first, which may be close enough. |
| 4 | Arc sidebar look: row height, spacing, pinned grid, colour wash | **Medium** (colour wash easy; metrics medium; pixel-faithful hard) | Everything is AppKit with named ivars. Colour wash: native Space themes exist (`Spaces.SpaceThemeColorPickerView`, `ColorPalette.ThemePickerView`, `ThemeIntensityUI`), drawn by `WindowTreatment.WindowBackgroundOverlayTintView` and the same Metal grain renderer as Arc; try settings first. Row colours: Arc's exact `TabCellBackground*`/`SidebarItem*` colour sets are already inside Dia's `ARCClients_BaseAssets.bundle`; Dia's own are in `BoostBrowser_TabUI.bundle`. Row shape: `TabUI.TabBackgroundView` (`highlightCornerRadius`, `highlightInsets`, `contentInsets`), `TabUI.TabView -layout`. Row height and spacing: decided in `TabList.TabListCollectionViewLayout` (`prepareLayout`, `layoutAttributesFor…` are hookable, but frames, content size and drop targets must stay consistent; this is the fiddly part). Pinned grid: `TabSurface.TabDockView` has `maximumItemsPerRow`, `itemHeight`, `interItemSpacing`, `itemCornerRadius`, `contentInsets` as ivars; writing them then forcing layout is plausible. Target numbers must come from Arc screenshots (Part 4.2). |
| 5 | Page as a rounded inset card | **Easy to medium** | `Window.ContentContainerView` (an `NSView` with `layout`/`updateLayer` overrides) carries `cornerRadius`, `maskedCorners`, `clipsContentToBounds`, `shadowView`. Per-pane equivalents: `TabPresentation.TabPaneViewController.cornerRadius`, `TabPresentation.PaneShadowView.cornerRadius`, `Window.SplitContentPaneContainerViewController`. **Inference:** Dia's sidebar layout already draws the page as a card with some radius; the work is changing radius and inset to Arc's numbers. Risks: the web view is a separate Chromium-rendered surface, so corner clipping must stay on the container layer; fullscreen and split view have their own paths (`isAtLeadingWindowEdge`, `preservesPaneTransitionCornerRadius`). |
| 6 | Small Little Arc-style window for links from other apps | **Hard** (medium for a rough approximation) | Nothing to switch on: no Little Browser code in Dia, only dead preference keys. The entry point is hookable (`BoostBrowserMac.AppDelegate -application:openURLs:`), and a small-window form factor exists (`Popup.PlatformPopupWindow` + `Popup.PopupNavigationBarView`), but creating one for an arbitrary URL goes through pure-Swift controllers and the Chromium bridge (`Popup.PopupWindowController`, `ADK2.ADKIntegrator`), which cannot be called by selector. Approximation: let Dia open the link in a new normal window, then resize it and hide the tab surface (`WindowTabLayoutPresentation.hidden` / focus mode, action `toggleFocusMode`); "open in main window" would be a move-tab action. A different route with no injection: a tiny separate helper app registered as the default browser that shows its own small web view and hands off to Dia. Native link routing by rule to a Space already exists (`BoostLinkRouting`). |
| 7 | Hide AI buttons and upsells | **Easy** (medium for a gap-free layout and full coverage) | All are concrete AppKit classes that can be hidden when they enter a window: `askButton` (`NavigationBar.NavigationBarCapsuleButton`, action `didClickAskButton:`), `NavigationBar.AdvancedChatUpsellButton`, `AssistantPersonalityUI.PersonalizeButton`, `AssistantPersonalityUI.SkillsButton`, `AppsUpsellBar.AppsUpsellBarView`, `NewTabPage.ConnectAppsUpsellView`, `NewTabPage.WelcomePostcardTeaserView`, `AssistantPanel.ContextBundleUpsellView`, `ContentPane.PasswordsAndCookiesUpsellView`, `CleanTabs.CleanTabsUpsellView`, `AppUpsell.RebrandedUpsellContentView`, `Window.CalendarPinPromoView`, `BoostCommandBar.ChatUsageView`, `SkillsSuggestions.TrySkillBannerView`. The matching state flags (`displayAskButton`, `shouldDisplaySkillsButton`, `allowsAdvancedChatUpsell`) are pure Swift. Hiding a view does not always reflow its neighbours (`NavigationBarViewController` lays out manually in `viewWillLayout`), so some gaps may remain. The command bar itself is AI-first (model picker, skills, attachments in `BoostCommandBar.ToolbarView`); stripping that is a bigger job. If item 1 removes the navigation bar, most of these buttons go with it. Check Dia's settings first for an official switch; I saw none in strings (`chatDisabled` is only a scheduled-task status, not a preference). |

### Suggested order of investigation (inference)

1. Decide how to treat the integrity check and signing constraints in Part 1.6; that determines whether items 1, 3, 4, 5, 7 are in scope at all.
2. In the running app, with no modification: switch to sidebar layout, set a Space theme, remap Cmd+T to Open Command Bar, try double-click on empty sidebar space. Record what is already close to Arc.
3. Take Arc screenshots at 1x and 2x for the Part 4.2 table.
4. If injection is in scope: items 5 and 7 are the cheapest first proofs; then 3; then 4; then 1; item 6 last or via a separate helper app.

### Limits of this report

- Static only. Every statement about behaviour (what a method does when called, which view is on screen in which mode) is inferred from names and types.
- I did not disassemble code, so numeric constants, default shortcut assignments and control flow are not covered.
- Private Swift class names carry a per-file hash in their ObjC runtime name; the exact strings are in `dia.meth.raw` in the scratch folder and will change if The Browser Company moves or renames source files.
- User data was not read, so nothing here reflects this machine's actual Dia or Arc settings, themes or flags.
