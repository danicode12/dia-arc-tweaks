// Address in sidebar: shows the current page's address in a rounded box at the
// top of the sidebar, as Arc did, and tucks Dia's toolbar away so the page
// reaches the top of its card. Clicking the box opens Dia's command bar.
// Right-clicking it offers Back, Forward, Reload, Copy URL and Show Toolbar.
//
// How:
//  - After Dia lays out its sidebar, the tab area is moved down 41 points and
//    our box is placed in the gap under the window buttons.
//  - After Dia lays out a page pane, the pane is slid up by the height of its
//    toolbar, so the toolbar sits just above the visible card and the page
//    fills the card. The toolbar is never hidden, removed or resized, and it
//    comes back with "Show Toolbar".
//  - The toolbar is only tucked away in a window where the box is on screen,
//    so there is always an address to look at, and only while the "centred
//    command bar" tweak is active, because Dia otherwise opens its command
//    bar hanging from the toolbar. Without that tweak you get the box and
//    keep the toolbar.
//
// Touches: the frames of the sidebar's tab area and of the page pane; the
// main menu (to trigger Dia's own items).
// Reads: the text Dia itself shows in its toolbar address field (the current
// page's address), only to display it in the box. It is not stored, logged or
// sent anywhere. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kContainerClass = "_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView";
static const CGFloat kBoxHeight = 36, kBoxInset = 6, kBoxOverlap = 3, kShift = 41, kMinSidebarWidth = 120;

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
    self.label.frame = NSMakeRect(12, floor((NSHeight(self.bounds) - h) / 2), MAX(0, NSWidth(self.bounds) - 24), h);
}

- (void)updateLayer {
    CGFloat alpha = self.pressed ? 0.16 : (self.hovered ? 0.13 : 0.09);
    // labelColor is white in a dark sidebar and black in a light one, so the
    // fill is a soft step away from the sidebar colour either way.
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:alpha].CGColor;
}

- (void)viewDidChangeEffectiveAppearance { self.needsDisplay = YES; }

- (void)showText:(NSString *)text {
    BOOL empty = text.length == 0;
    NSString *shown = empty ? @"Search or Enter URL…" : text;
    if (![self.label.stringValue isEqualToString:shown]) self.label.stringValue = shown;
    self.label.textColor = empty ? NSColor.tertiaryLabelColor : NSColor.labelColor;
    self.accessibilityValue = text;
}

// Reads what Dia's own toolbar address field is showing in this window.
- (void)refresh {
    NSWindow *window = self.window;
    if (!window) return;
    NSTextView *source = self.source;
    if (!source || source.window != window) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (now - self.lastSearch < 0.5) return;
        self.lastSearch = now;
        Class fieldClass = ALClass("NavigationBar.TextView");
        NSView *root = window.contentView.superview ?: window.contentView;
        NSView *found = (fieldClass && root) ? ALFindSubview(root, fieldClass) : nil;
        source = [found isKindOfClass:NSTextView.class] ? (NSTextView *)found : nil;
        self.source = source;
        [self watch:source];
    }
    [self showText:source.string ?: @""];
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
        if (box.window == window && ((ALAddressBox *)box).onScreen) return YES;
    }
    return NO;
}

static void ArrangeSidebar(NSView *container) {
    if (!container.isFlipped) return; // not the layout this was written for
    Class headerClass = ALClass("TabSidebar.SidebarHeaderView"), contentClass = ALClass("ARCUI.FlippedView");
    NSView *header = nil, *content = nil;
    for (NSView *sub in container.subviews) {
        if (!header && [sub isKindOfClass:headerClass]) header = sub;
        else if (!content && sub.class == contentClass) content = sub;
    }
    if (!header || !content) return;

    ALAddressBox *box = objc_getAssociatedObject(container, &kBoxKey);
    if (!box) {
        box = [[ALAddressBox alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(container, &kBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [container addSubview:box];
        [gBoxes addObject:box];
    }
    CGFloat width = NSWidth(container.bounds);
    BOOL show = width >= kMinSidebarWidth && !header.hidden;
    box.hidden = !show;
    if (show) {
        box.frame = NSMakeRect(kBoxInset, NSMaxY(header.frame) - kBoxOverlap, width - 2 * kBoxInset, kBoxHeight);
        ALShiftTop(content, kShift);
        [box refresh];
    } else {
        ALShiftTop(content, 0);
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
    BOOL tuck = toolbar && !gToolbarShown && WindowHasBox(pane.window) && NSMinY(toolbar.frame) == 0 &&
                holder.layer.masksToBounds && ALTweakInstalled("commandBarCenter");
    // The whole pane slides up by the toolbar's height, so the toolbar sits
    // just above the visible card and Dia's own layout fills the card with
    // the page. Nothing inside the pane is touched.
    ALShiftTop(pane, tuck ? -NSHeight(toolbar.frame) : 0);
}

static void PaneLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gPaneLayout)(self, _cmd);
    @try { ArrangePane(self); } @catch (NSException *exception) { ALLog(@"sidebarAddress: %@", exception.reason); }
}

#pragma mark - Install

static const ALRequirement kNeeds[] = {
    {"_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView", "layout", "v16@0:8"},
    {"TabSidebar.SidebarHeaderView", NULL, NULL},
    {"ARCUI.FlippedView", NULL, NULL},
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
