// New tab in command bar: New Tab (⌘T, the File menu item, the sidebar's "New"
// button and a double-click on empty sidebar space) opens the command bar
// over the current page, as Arc did,
// instead of opening an empty tab. What you pick in the bar then opens in a
// new tab. Escape leaves everything as it was: no tab is created.
//
// How:
//  - Dia's "New Tab" menu item, the sidebar's New button and the sidebar's
//    double-click are answered by sending Dia's own "Open Command Bar" item and remembering that this bar
//    stands for a new tab.
//  - When that bar asks Dia to load an address in the current tab, the address
//    is handed to Dia the way a link clicked in another app is, which opens it
//    in a new tab, and the current tab is left alone.
//  - If the bar closes any other way, the reminder is dropped.
// If "Open Command Bar" is missing, every path falls back to Dia's own New Tab.
//
// Touches: one menu-item method, two sidebar click methods, Dia's page-load
// call, and the command bar panel's window notification.
// Reads: the one address Dia is about to load from that bar, only to pass it
// straight back to Dia. It is not stored, logged or sent anywhere. No network.
#import "ArcLook.h"

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";

static IMP gPerform, gNewButtonClick, gDoubleClick, gLoad, gPanelMovedToWindow;
static BOOL gForNewTab;   // the open command bar stands for a new tab
static BOOL gOpeningBar;  // we are the ones sending "Open Command Bar" right now
static NSUInteger gGeneration;

static BOOL OpenBarForNewTab(void) {
    gOpeningBar = YES;
    BOOL opened = ALSendMenuItem(@"File", @"Open Command Bar");
    gOpeningBar = NO;
    if (!opened) return NO;
    gForNewTab = YES;
    gGeneration++;
    // Dia fills the bar with the current page's address, selected. A new tab
    // starts empty, so delete that selection (a standard editing action).
    // Dia focuses the bar's text field a moment after opening it, so this
    // waits for the next turn of the run loop.
    NSUInteger generation = gGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != gGeneration || !gForNewTab) return;
        NSResponder *focus = NSApp.keyWindow.firstResponder;
        // Only ever delete inside the command bar's own text field.
        if ([focus isKindOfClass:NSTextView.class] && [NSStringFromClass(focus.class) containsString:@"BoostCommandBar"])
            [(NSTextView *)focus delete:nil];
    });
    return YES;
}

static BOOL IsFileMenuItem(NSMenuItem *item, NSString *title) {
    return [item isKindOfClass:NSMenuItem.class] && [item.title isEqualToString:title] &&
           item.menu == [NSApp.mainMenu itemWithTitle:@"File"].submenu;
}

static void Perform(NSMenuItem *self, SEL _cmd, id sender) {
    @try {
        if (IsFileMenuItem(self, @"New Tab") && OpenBarForNewTab()) return;
        // Someone opened the ordinary command bar (⌘L): it is for the current tab.
        if (!gOpeningBar && IsFileMenuItem(self, @"Open Command Bar")) gForNewTab = NO;
    } @catch (NSException *exception) {
        ALLog(@"newTabCommandBar: %@", exception.reason);
    }
    ((void (*)(id, SEL, id))gPerform)(self, _cmd, sender);
}

static void NewButtonClick(id self, SEL _cmd) {
    if (OpenBarForNewTab()) return;
    ((void (*)(id, SEL))gNewButtonClick)(self, _cmd);
}

static void DoubleClick(id self, SEL _cmd, id recognizer) {
    if (OpenBarForNewTab()) return;
    ((void (*)(id, SEL, id))gDoubleClick)(self, _cmd, recognizer);
}

static id Load(id self, SEL _cmd, NSURL *url, id origin, long long transition, BOOL fromAddressBar, BOOL typedWithHttpScheme) {
    if (gForNewTab && fromAddressBar) {
        gForNewTab = NO;
        @try {
            id delegate = NSApp.delegate;
            if ([url isKindOfClass:NSURL.class] && [delegate respondsToSelector:@selector(application:openURLs:)]) {
                [delegate application:NSApp openURLs:@[url]];
                return nil; // nothing was loaded in this tab
            }
        } @catch (NSException *exception) {
            ALLog(@"newTabCommandBar: %@", exception.reason);
        }
    }
    return ((id (*)(id, SEL, id, id, long long, BOOL, BOOL))gLoad)(self, _cmd, url, origin, transition, fromAddressBar, typedWithHttpScheme);
}

// The bar's panel left its window: it was dismissed. Dia closes the panel just
// before it loads a chosen address, so the reminder is kept for a moment and
// dropped only if no load used it.
static void PanelMovedToWindow(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gPanelMovedToWindow)(self, _cmd);
    if (self.window || !gForNewTab) return;
    NSUInteger generation = gGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation == gGeneration) gForNewTab = NO;
    });
}

static const ALRequirement kNeeds[] = {
    {"ARCUI.CallbackMenuItem", "performWithSender:", "v24@0:8@16"},
    {"TabList.NewTabCellView", "handleClick", "v16@0:8"},
    {"TabList.TabListView", "handleBackgroundDoubleClick:", "v24@0:8@16"},
    {"ArcWebContentsNavigationController", "load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:", "@48@0:8@16@24q32B40B44"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "viewDidMoveToWindow", "v16@0:8"},
};

static BOOL Install(void) {
    // Order matters: the load hook only acts once a bar was opened for a new
    // tab, so it goes in before the hooks that open one.
    return ALHook(ALClass(kPanelClass), @selector(viewDidMoveToWindow), (IMP)PanelMovedToWindow, &gPanelMovedToWindow) &&
           ALHook(ALClass("ArcWebContentsNavigationController"),
                  NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"), (IMP)Load, &gLoad) &&
           ALHook(ALClass("ARCUI.CallbackMenuItem"), NSSelectorFromString(@"performWithSender:"), (IMP)Perform, &gPerform) &&
           ALHook(ALClass("TabList.NewTabCellView"), NSSelectorFromString(@"handleClick"), (IMP)NewButtonClick, &gNewButtonClick) &&
           ALHook(ALClass("TabList.TabListView"), NSSelectorFromString(@"handleBackgroundDoubleClick:"), (IMP)DoubleClick, &gDoubleClick);
}

AL_TWEAK(newTabCommandBar, "New tab in command bar", "New Tab opens the command bar over the page; your pick opens in a new tab.", kNeeds, Install)
