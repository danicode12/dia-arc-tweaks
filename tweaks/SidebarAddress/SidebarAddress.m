// Address in sidebar: shows the current page's address in a rounded box at the
// top of the sidebar, as Arc did, and tucks Dia's toolbar away so the page
// reaches the top of its card. Clicking the box opens Dia's command bar.
// Right-clicking it offers Back, Forward, Reload, Copy URL and Show Toolbar.
//
// How:
//  - After Dia lays out its sidebar, the tab area is moved down 39 points and
//    in 2 points from each side (Arc's 8 point side padding), and our box is
//    placed in the gap under the window buttons.
//  - After Dia lays out a page pane, the pane is slid up by the height of its
//    toolbar, so the toolbar sits just above the visible card and the page
//    fills the card. The toolbar is never hidden, removed or resized, and it
//    comes back with "Show Toolbar".
//  - The toolbar is only tucked away in a window whose sidebar holds the box
//    and where the box has found an address field to show (with split panes,
//    the focused pane's), and only while the "centred
//    command bar" tweak is active, because Dia otherwise opens its command
//    bar hanging from the toolbar. Without that tweak you get the box and
//    keep the toolbar.
//
// Known limits: anything Dia hangs from a toolbar button (a site's camera or
// microphone prompt, extension buttons, downloads) is out of sight while the
// toolbar is tucked away; "Show Toolbar" brings it back. With the sidebar
// auto-hidden, the address is in the sidebar when you hover it out, as in Arc.
//
// Adds: one view of our own (the box) to the sidebar, one observer for window
// updates and one for the address field's text.
// Touches: the frames of the sidebar's tab area and of the page pane; the
// main menu (to trigger Dia's own "Open Command Bar" and "Refresh"); Dia's
// own actions navigateTabBack:, navigateTabForward: and copyCurrentURL:,
// sent the way a menu would (nothing happens if Dia no longer has them).
// Reads: the text Dia itself shows in its toolbar address field (the current
// page's address), only to display it in the box. It is not stored, logged or
// sent anywhere. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kContainerClass = "_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView";
// Arc's numbers, measured from screenshots: the box is 36 points high, starts
// 45 points below the window's top edge and 8 points in from the sidebar's
// sides; the favourites start 8 points under it. Dia's header is 50 points
// high and its sidebar content is 6 points in from the sides.
static const CGFloat kBoxHeight = 36, kBoxInset = 8, kBoxOverlap = 5, kShift = 39, kSideInset = 2, kMinSidebarWidth = 120;

static IMP gContainerLayout, gPaneLayout;
static BOOL gToolbarShown; // the user asked for the toolbar back (this run only)
static NSHashTable<NSView *> *gBoxes;
static char kBoxKey;

static void CollectSubviews(NSView *root, Class cls, NSMutableArray<NSView *> *into) {
    for (NSView *sub in root.subviews) {
        if ([sub isKindOfClass:cls]) [into addObject:sub];
        else CollectSubviews(sub, cls, into);
    }
}

static void RelayoutPanes(NSWindow *window) {
    Class paneClass = ALClass("ContentPane.ContentPaneView");
    NSView *root = window.contentView.superview ?: window.contentView;
    if (!paneClass || !root) return;
    NSMutableArray<NSView *> *panes = [NSMutableArray array];
    CollectSubviews(root, paneClass, panes);
    for (NSView *pane in panes) pane.needsLayout = YES;
}

#pragma mark - The box

@interface ALAddressBox : NSView
@property (nonatomic) NSTextField *label;
@property (nonatomic, weak) NSTextView *source; // Dia's toolbar address field
@property (nonatomic) id observer;
@property (nonatomic, weak) NSResponder *lastFocus;
@property (nonatomic) NSTimeInterval lastSearch;
@property (nonatomic) BOOL hovered, pressed, onScreen;
@end

@implementation ALAddressBox

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        _label = [NSTextField labelWithString:@""];
        _label.font = [NSFont systemFontOfSize:13];
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        _label.autoresizingMask = NSViewWidthSizable;
        [self addSubview:_label];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                             owner:self userInfo:nil]];
        self.accessibilityElement = YES;
        self.accessibilityRole = NSAccessibilityButtonRole;
        self.accessibilityLabel = @"Address";
        [self showText:@""];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)wantsUpdateLayer { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)layout {
    [super layout];
    CGFloat h = ceil(self.label.intrinsicContentSize.height);
    self.label.frame = NSMakeRect(10, floor((NSHeight(self.bounds) - h) / 2), MAX(0, NSWidth(self.bounds) - 20), h); // the text itself starts 3 further in
}

- (void)updateLayer {
    CGFloat alpha = self.pressed ? 0.18 : (self.hovered ? 0.15 : 0.11);
    // labelColor is white in a dark sidebar and black in a light one, so the
    // fill is a soft step away from the sidebar colour either way.
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:alpha].CGColor;
}

- (void)viewDidChangeEffectiveAppearance { self.needsDisplay = YES; }

- (void)showText:(NSString *)text {
    BOOL empty = text.length == 0;
    NSString *shown = empty ? @"Search or Enter URL…" : text;
    if (![self.label.stringValue isEqualToString:shown]) self.label.stringValue = shown;
    self.label.textColor = empty ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor; // Arc's address is quieter than tab titles
    self.accessibilityValue = text;
}

// Reads what Dia's own toolbar address field is showing in this window.
- (void)refresh {
    NSWindow *window = self.window;
    if (!window) return;
    NSTextView *source = self.source;
    NSResponder *focus = window.firstResponder;
    BOOL focusMoved = focus != self.lastFocus; // another split pane may now be the active one
    self.lastFocus = focus;
    if (!source || source.window != window || focusMoved) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (!focusMoved && now - self.lastSearch < 0.5) return;
        self.lastSearch = now;
        NSTextView *before = source;
        source = [self addressFieldIn:window];
        self.source = source;
        if (source != before) [self watch:source];
        if ((source != nil) != (before != nil)) RelayoutPanes(window); // the toolbar follows the box
    }
    // Dia's field shows "site / page title"; Arc's box showed the site only.
    NSString *text = source.string ?: @"";
    NSRange cut = [text rangeOfString:@" / "];
    if (cut.location != NSNotFound && cut.location > 0) text = [text substringToIndex:cut.location];
    [self showText:text];
}

// Dia's toolbar address field in this window. With split panes there is one
// per pane: the pane that has keyboard focus wins, else the first.
- (NSTextView *)addressFieldIn:(NSWindow *)window {
    Class fieldClass = ALClass("NavigationBar.TextView"), paneClass = ALClass("ContentPane.ContentPaneView");
    NSView *root = window.contentView.superview ?: window.contentView;
    if (!fieldClass || !paneClass || !root) return nil;
    NSMutableArray<NSView *> *panes = [NSMutableArray array];
    CollectSubviews(root, paneClass, panes);
    NSResponder *focus = window.firstResponder;
    NSView *first = nil;
    for (NSView *pane in panes) {
        NSView *field = ALFindSubview(pane, fieldClass);
        if (![field isKindOfClass:NSTextView.class]) continue;
        if (!first) first = field;
        if ([focus isKindOfClass:NSView.class] && [(NSView *)focus isDescendantOf:pane]) return (NSTextView *)field;
    }
    return (NSTextView *)first;
}

// Dia changes the field's text when a page loads, which can happen with no
// click or key press in the window, so the field's text storage is watched.
- (void)watch:(NSTextView *)source {
    if (self.observer) [NSNotificationCenter.defaultCenter removeObserver:self.observer];
    self.observer = nil;
    if (!source.textStorage) return;
    __weak ALAddressBox *weakSelf = self;
    self.observer = [NSNotificationCenter.defaultCenter addObserverForName:NSTextStorageDidProcessEditingNotification
                                                                    object:source.textStorage queue:nil
                                                                usingBlock:^(NSNotification *note) {
        // Read it once the edit is finished, not in the middle of it.
        dispatch_async(dispatch_get_main_queue(), ^{
            @try { [weakSelf refresh]; } @catch (NSException *exception) { ALLog(@"sidebarAddress: %@", exception.reason); }
        });
    }];
}

- (void)dealloc {
    if (_observer) [NSNotificationCenter.defaultCenter removeObserver:_observer];
}

- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent *)event { self.pressed = YES; self.needsDisplay = YES; }

- (void)mouseUp:(NSEvent *)event {
    BOOL inside = NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
    self.pressed = NO;
    self.needsDisplay = YES;
    if (inside) ALSendMenuItem(@"File", @"Open Command Bar");
}

- (BOOL)accessibilityPerformPress { return ALSendMenuItem(@"File", @"Open Command Bar"); }

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    void (^add)(NSString *, SEL) = ^(NSString *title, SEL action) {
        [menu addItemWithTitle:title action:action keyEquivalent:@""].target = self;
    };
    add(@"Back", @selector(goBack:));
    add(@"Forward", @selector(goForward:));
    add(@"Reload", @selector(reload:));
    [menu addItem:NSMenuItem.separatorItem];
    add(@"Copy URL", @selector(copyAddress:));
    [menu addItem:NSMenuItem.separatorItem];
    add(gToolbarShown ? @"Hide Toolbar" : @"Show Toolbar", @selector(toggleToolbar:));
    return menu;
}

// These pass Dia's own actions along; nothing here talks to the page itself.
- (void)goBack:(id)sender { [NSApp sendAction:NSSelectorFromString(@"navigateTabBack:") to:nil from:self]; }
- (void)goForward:(id)sender { [NSApp sendAction:NSSelectorFromString(@"navigateTabForward:") to:nil from:self]; }
- (void)reload:(id)sender { ALSendMenuItem(@"View", @"Refresh"); }
- (void)copyAddress:(id)sender { [NSApp sendAction:NSSelectorFromString(@"copyCurrentURL:") to:nil from:self]; }

- (void)toggleToolbar:(id)sender {
    gToolbarShown = !gToolbarShown;
    for (NSWindow *window in NSApp.windows) RelayoutPanes(window);
}

@end

#pragma mark - Sidebar

static BOOL WindowHasBox(NSWindow *window) {
    if (!window) return NO;
    for (NSView *box in gBoxes) {
        // The box counts only while it is showing an address field's text.
        if (box.window == window && ((ALAddressBox *)box).onScreen && ((ALAddressBox *)box).source) return YES;
    }
    return NO;
}

static void ArrangeSidebar(NSView *container) {
    if (!container.isFlipped) return; // not the layout this was written for
    Class headerClass = ALClass("TabSidebar.SidebarHeaderView"), edgeClass = ALClass("TabSidebar.SidebarResizeRegionView");
    if (!headerClass || !edgeClass) return;
    Class footerClass = ALClass("TabSidebar.SidebarContainerFooterView"); // only there with several profiles
    ALAddressBox *box = objc_getAssociatedObject(container, &kBoxKey);
    NSView *header = nil, *content = nil;
    for (NSView *sub in container.subviews) {
        if (sub == box || [sub isKindOfClass:edgeClass]) continue;
        if ([sub isKindOfClass:NSClassFromString(@"ALBottomBar")]) continue; // the sidebarBottomBar tweak's view
        if ([sub isKindOfClass:headerClass]) { if (!header) header = sub; continue; }
        if (footerClass && [sub isKindOfClass:footerClass]) continue; // Dia's row of profile dots
        // The tab area is the one remaining child (its class differs between
        // ordinary and incognito windows). Two candidates: not a layout we know.
        if (content) return;
        content = sub;
    }
    // Room for the bottom bar, if that tweak is on.
    // With Dia's own footer showing, Dia has left that room already and the bar sits on the footer.
    CGFloat bottom = (ALTweakInstalled("sidebarBottomBar") && !ALSidebarDiaFooter(container) &&
                      ALSidebarBottomBarFits(container, header)) ? ALSidebarBottomBarHeight : 0;
    // It must be the full-width block under the header.
    if (header && content && (NSMinY(content.frame) < NSMaxY(header.frame) - 0.5 ||
                              NSWidth(content.frame) != NSWidth(container.bounds))) return;
    if (!header || !content) return;

    if (!box) {
        box = [[ALAddressBox alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(container, &kBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gBoxes addObject:box];
    }
    if (box.superview != container) [container addSubview:box];
    CGFloat width = NSWidth(container.bounds);
    BOOL show = width >= kMinSidebarWidth && !header.hidden;
    box.hidden = !show;
    if (show) {
        box.frame = NSMakeRect(kBoxInset, NSMaxY(header.frame) - kBoxOverlap, width - 2 * kBoxInset, kBoxHeight);
        ALInsetFrameEdges(content, kShift, kSideInset, bottom, kSideInset);
        [box refresh];
    } else {
        ALInsetFrameEdges(content, 0, 0, bottom, 0);
    }
    if (box.onScreen != show) {
        box.onScreen = show;
        RelayoutPanes(container.window); // the toolbar follows the box
    }
}

static void ContainerLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gContainerLayout)(self, _cmd);
    @try { ArrangeSidebar(self); } @catch (NSException *exception) { ALLog(@"sidebarAddress: %@", exception.reason); }
}

#pragma mark - Page pane and toolbar

static void ArrangePane(NSView *pane) {
    NSView *holder = pane.superview;
    if (!pane.isFlipped || !holder.isFlipped) return; // not the layout this was written for
    Class toolbarClass = ALClass("NavigationBar.NavigationBarView");
    NSView *toolbar = nil;
    for (NSView *sub in pane.subviews) {
        if ([sub isKindOfClass:toolbarClass]) { toolbar = sub; break; }
    }
    // Only when the toolbar is the strip along the pane's top edge, and the
    // pane's holder cuts off whatever sticks out above it.
    // Dia hangs its command bar from the toolbar's address field, so with the
    // toolbar tucked away the bar would open off the top of the window. The
    // toolbar therefore stays unless the centred command bar tweak is active.
    BOOL tuck = toolbar && !toolbar.hidden && !gToolbarShown && WindowHasBox(pane.window) && NSMinY(toolbar.frame) == 0 &&
                holder.layer.masksToBounds && ALTweakInstalled("commandBarCenter");
    // The whole pane slides up by the toolbar's height, so the toolbar sits
    // just above the visible card and Dia's own layout fills the card with
    // the page. Nothing inside the pane is touched.
    ALShiftTop(pane, tuck ? -NSHeight(toolbar.frame) : 0);
}

// A pane is laid out when a tab is opened or switched to, which can happen
// with no click or key press, so that is also a moment to re-read the address.
static void RefreshBoxesSoon(NSWindow *window) {
    static BOOL pending;
    if (pending || !window) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        @try {
            for (NSView *box in gBoxes.allObjects) {
                if (!box.hidden && box.window) {
                    ((ALAddressBox *)box).lastFocus = nil; // look for the address field again
                    [(ALAddressBox *)box refresh];
                }
            }
        } @catch (NSException *exception) {
            ALLog(@"sidebarAddress: %@", exception.reason);
        }
    });
}

static void PaneLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gPaneLayout)(self, _cmd);
    @try { ArrangePane(self); RefreshBoxesSoon(self.window); } @catch (NSException *exception) { ALLog(@"sidebarAddress: %@", exception.reason); }
}

#pragma mark - Install

static const ALRequirement kNeeds[] = {
    {"_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView", "layout", "v16@0:8"},
    {"TabSidebar.SidebarHeaderView", NULL, NULL},
    {"TabSidebar.SidebarResizeRegionView", NULL, NULL},
    {"ContentPane.ContentPaneView", "layout", "v16@0:8"},
    {"NavigationBar.NavigationBarView", NULL, NULL},
    {"NavigationBar.TextView", NULL, NULL},
};

static BOOL Install(void) {
    gBoxes = [NSHashTable weakObjectsHashTable];
    // The pane hook goes in first: if the sidebar hook then fails, no box is
    // ever made and the pane hook does nothing.
    if (!ALHook(ALClass("ContentPane.ContentPaneView"), @selector(layout), (IMP)PaneLayout, &gPaneLayout)) return NO;
    if (!ALHook(ALClass(kContainerClass), @selector(layout), (IMP)ContainerLayout, &gContainerLayout)) return NO;
    // Keep the box's text current. This fires after each event a window
    // handles; the work is one string comparison.
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidUpdateNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        @try {
            for (NSView *box in gBoxes.allObjects) {
                if (box.window == note.object && !box.hidden) [(ALAddressBox *)box refresh];
            }
        } @catch (NSException *exception) {
            ALLog(@"sidebarAddress: %@", exception.reason);
        }
    }];
    return YES;
}

AL_TWEAK(sidebarAddress, "Address in sidebar", "Shows the page address at the top of the sidebar and tucks the toolbar away.", kNeeds, Install)
