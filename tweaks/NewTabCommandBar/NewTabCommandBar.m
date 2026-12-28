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
//  - The reminder belongs to one window. If its bar closes any other way, or
//    ⌘L is used, the reminder is dropped.
//  - The bar opens with Dia's usual prefilled address removed, by sending the
//    standard delete action to the bar's own text field and nothing else.
//  - On Dia's own New Tab page, which is already an empty tab, New Tab just
//    puts the cursor in that page's bar; no second empty tab is made.
// If "Open Command Bar" is missing, no floating bar appears anywhere else, or
// Dia has no entry point for outside links, every path falls back to Dia's
// own New Tab.
//
// Known limits: the new tab is opened through Dia's entry point for links
// from other apps (-application:openURLs: on its app delegate), so Dia's
// rules for such links apply. Dia's load call is answered with "no
// navigation" for the current tab; Dia 1.63.0 accepts that.
//
// Touches: one menu-item method, two sidebar click methods, Dia's page-load
// call, the command bar panel's leave-the-window notification, and the app
// delegate's -application:openURLs:.
// Reads: the one address Dia is about to load from that bar, only to pass it
// straight back to Dia. It is not stored, logged or sent anywhere. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";

static IMP gPerform, gNewButtonClick, gDoubleClick, gLoad, gPanelWillMove;
static BOOL gOpeningBar;      // we are the ones sending "Open Command Bar" right now
static NSUInteger gGeneration;
static char kForNewTabKey;    // on a window: its open command bar stands for a new tab

static BOOL IsForNewTab(NSWindow *window) {
    return window && objc_getAssociatedObject(window, &kForNewTabKey) != nil;
}

static void SetForNewTab(NSWindow *window, BOOL on) {
    if (!window) return;
    objc_setAssociatedObject(window, &kForNewTabKey, on ? @(++gGeneration) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL HoldsCommandBar(NSView *panel) {
    Class barClass = ALClass("BoostCommandBar.RootView");
    return barClass && ALFindSubview(panel, barClass) != nil;
}

// The floating command bar currently open in this window, or nil.
static NSView *OpenBar(NSWindow *window) {
    Class panelClass = ALClass(kPanelClass);
    NSView *root = window.contentView.superview ?: window.contentView;
    NSView *panel = (panelClass && root) ? ALFindSubview(root, panelClass) : nil;
    return (panel && HoldsCommandBar(panel)) ? panel : nil;
}

// Dia's entry point for a link clicked in another app. It opens the address
// in a new tab.
static BOOL CanOpenInNewTab(void) {
    return [NSApp.delegate respondsToSelector:@selector(application:openURLs:)];
}

// Whether the window is showing Dia's New Tab page (in any pane).
static BOOL ShowsNewTabPage(NSWindow *window) {
    Class pageClass = ALClass("NewTabPage.NewTabPageContentView");
    NSView *root = window.contentView.superview ?: window.contentView;
    NSView *page = (pageClass && root) ? ALFindSubview(root, pageClass) : nil;
    return page && page.window && !page.isHiddenOrHasHiddenAncestor;
}

// YES if New Tab has been taken care of: a floating command bar is now open
// in the front window and marked as standing for a new tab, or the window is
// already on Dia's empty New Tab page with its bar focused. On NO the caller
// runs Dia's own New Tab.
static BOOL OpenBarForNewTab(NSWindow *window) {
    @try {
        if (!window) window = NSApp.keyWindow ?: NSApp.mainWindow;
        if (!window || !CanOpenInNewTab()) return NO;
        if (!OpenBar(window)) {
            gOpeningBar = YES;
            BOOL sent = ALSendMenuItem(@"File", @"Open Command Bar");
            gOpeningBar = NO;
            if (!sent) return NO;
            if (!OpenBar(window)) {
                // On Dia's New Tab page the item only focuses the page's own
                // bar and no floating bar appears. That page is already an
                // empty new tab, so its bar is the place to type: nothing
                // more to do, and no second empty tab is made. Anywhere else,
                // Dia's own New Tab runs.
                return ShowsNewTabPage(window);
            }
            // Dia fills the bar with the current page's address, selected. A
            // new tab starts empty. Dia focuses the bar's text field a moment
            // after opening it, so this waits for the next turn of the run loop.
            dispatch_async(dispatch_get_main_queue(), ^{
                @try {
                    if (!IsForNewTab(window) || !OpenBar(window)) return;
                    NSResponder *focus = window.firstResponder;
                    // Only ever delete inside the command bar's own text field.
                    if ([focus isKindOfClass:NSTextView.class] && [NSStringFromClass(focus.class) containsString:@"BoostCommandBar"])
                        [(NSTextView *)focus delete:nil];
                } @catch (NSException *exception) {
                    ALLog(@"newTabCommandBar: %@", exception.reason);
                }
            });
        }
        // A bar that was already open (⌘L, then ⌘T) simply becomes a new-tab bar.
        SetForNewTab(window, YES);
        return YES;
    } @catch (NSException *exception) {
        gOpeningBar = NO;
        ALLog(@"newTabCommandBar: %@", exception.reason);
        return NO;
    }
}

static BOOL IsFileMenuItem(NSMenuItem *item, NSString *title) {
    return [item isKindOfClass:NSMenuItem.class] && [item.title isEqualToString:title] &&
           item.menu == [NSApp.mainMenu itemWithTitle:@"File"].submenu;
}

static void Perform(NSMenuItem *self, SEL _cmd, id sender) {
    BOOL handled = NO;
    @try {
        if (IsFileMenuItem(self, @"New Tab")) handled = OpenBarForNewTab(nil);
        // Someone opened the ordinary command bar (⌘L): it is for the current tab.
        else if (!gOpeningBar && IsFileMenuItem(self, @"Open Command Bar")) SetForNewTab(NSApp.keyWindow ?: NSApp.mainWindow, NO);
    } @catch (NSException *exception) {
        ALLog(@"newTabCommandBar: %@", exception.reason);
    }
    if (!handled) ((void (*)(id, SEL, id))gPerform)(self, _cmd, sender);
}

static void NewButtonClick(NSView *self, SEL _cmd) {
    if (OpenBarForNewTab([self isKindOfClass:NSView.class] ? self.window : nil)) return;
    ((void (*)(id, SEL))gNewButtonClick)(self, _cmd);
}

static void DoubleClick(NSView *self, SEL _cmd, id recognizer) {
    if (OpenBarForNewTab([self isKindOfClass:NSView.class] ? self.window : nil)) return;
    ((void (*)(id, SEL, id))gDoubleClick)(self, _cmd, recognizer);
}

static id Load(id self, SEL _cmd, NSURL *url, id origin, long long transition, BOOL fromAddressBar, BOOL typedWithHttpScheme) {
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    if (fromAddressBar && IsForNewTab(window)) {
        SetForNewTab(window, NO);
        @try {
            if ([url isKindOfClass:NSURL.class] && CanOpenInNewTab()) {
                [NSApp.delegate application:NSApp openURLs:@[url]];
                return nil; // nothing was loaded in this tab
            }
        } @catch (NSException *exception) {
            ALLog(@"newTabCommandBar: %@", exception.reason);
        }
    }
    return ((id (*)(id, SEL, id, id, long long, BOOL, BOOL))gLoad)(self, _cmd, url, origin, transition, fromAddressBar, typedWithHttpScheme);
}

// The command bar's panel is leaving its window: it was dismissed. Dia closes
// the panel just before it loads a chosen address, so the window's mark is
// kept for a moment and dropped only if no load used it.
static void PanelWillMove(NSView *self, SEL _cmd, NSWindow *newWindow) {
    @try {
        NSWindow *window = self.window;
        if (!newWindow && IsForNewTab(window) && HoldsCommandBar(self)) {
            id mark = objc_getAssociatedObject(window, &kForNewTabKey);
            __weak NSWindow *weakWindow = window;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSWindow *strong = weakWindow;
                if (strong && objc_getAssociatedObject(strong, &kForNewTabKey) == mark) SetForNewTab(strong, NO);
            });
        }
    } @catch (NSException *exception) {
        ALLog(@"newTabCommandBar: %@", exception.reason);
    }
    ((void (*)(id, SEL, id))gPanelWillMove)(self, _cmd, newWindow);
}

static const ALRequirement kNeeds[] = {
    {"ARCUI.CallbackMenuItem", "performWithSender:", "v24@0:8@16"},
    {"TabList.NewTabCellView", "handleClick", "v16@0:8"},
    {"TabList.TabListView", "handleBackgroundDoubleClick:", "v24@0:8@16"},
    {"ArcWebContentsNavigationController", "load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:", "@48@0:8@16@24q32B40B44"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "viewWillMoveToWindow:", "v24@0:8@16"},
    {"BoostCommandBar.RootView", NULL, NULL},
};

static BOOL Install(void) {
    // Order matters: the load hook only acts once a bar was opened for a new
    // tab, so it goes in before the hooks that open one.
    return ALHook(ALClass(kPanelClass), @selector(viewWillMoveToWindow:), (IMP)PanelWillMove, &gPanelWillMove) &&
           ALHook(ALClass("ArcWebContentsNavigationController"),
                  NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"), (IMP)Load, &gLoad) &&
           ALHook(ALClass("ARCUI.CallbackMenuItem"), NSSelectorFromString(@"performWithSender:"), (IMP)Perform, &gPerform) &&
           ALHook(ALClass("TabList.NewTabCellView"), NSSelectorFromString(@"handleClick"), (IMP)NewButtonClick, &gNewButtonClick) &&
           ALHook(ALClass("TabList.TabListView"), NSSelectorFromString(@"handleBackgroundDoubleClick:"), (IMP)DoubleClick, &gDoubleClick);
}

AL_TWEAK(newTabCommandBar, "New tab in command bar", "New Tab opens the command bar over the page; your pick opens in a new tab.", kNeeds, Install)
