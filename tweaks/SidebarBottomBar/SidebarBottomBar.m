// Sidebar bottom bar: three quiet buttons along the bottom of the sidebar,
// where Arc had its archive button, Space dots and "+".
//  - Left, an archive box: opens Dia's History (History > Show History…).
//  - Middle, a dot for the profile: opens Dia's profile switcher
//    (Window > Open Profile Switcher).
//  - Right, a plus: a short menu of Dia's own commands (New Tab, New Window,
//    New Incognito Window, New Profile…).
// Every button only triggers a command Dia already has in its menu bar.
//
// How: after Dia lays out the sidebar, a bar of our own is placed along its
// bottom edge and the tab area above is made shorter by the bar's height
// (sidebarAddress does that itself when it is on, since it sizes the same
// view). In a sidebar narrower than 150 points or shorter than 264 the bar is
// not shown and no room is taken.
//
// Adds: one bar view with three buttons to the sidebar.
// Touches: the height of the sidebar's tab area; the main menu (to trigger
// the commands above). Reads nothing. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kContainerClass = "_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView";
// Arc: icons centred 25 points above the window's bottom edge, the outer two 23 to 25 points in from the sidebar's edges.
static const CGFloat kCentreAboveBottom = 25, kEdgeInset = 9, kButton = 28;

static IMP gContainerLayout;
static char kBarKey;

typedef NS_ENUM(NSInteger, ALBottomKind) { ALBottomArchive, ALBottomProfile, ALBottomPlus };

@interface ALBottomButton : NSView
@property (nonatomic) ALBottomKind kind;
@property (nonatomic) NSImageView *icon;
@property (nonatomic) BOOL hovered, pressed;
@end

@implementation ALBottomButton

- (instancetype)initWithKind:(ALBottomKind)kind {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _kind = kind;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 6;
        NSString *symbol = kind == ALBottomArchive ? @"archivebox.fill" : kind == ALBottomProfile ? @"circle.fill" : @"plus";
        NSString *label = kind == ALBottomArchive ? @"History" : kind == ALBottomProfile ? @"Profiles" : @"New";
        CGFloat size = kind == ALBottomProfile ? 7 : kind == ALBottomPlus ? 15 : 13;
        NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
        image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]];
        _icon = [NSImageView imageViewWithImage:image ?: [NSImage new]];
        _icon.contentTintColor = NSColor.secondaryLabelColor;
        _icon.imageScaling = NSImageScaleNone;
        _icon.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_icon];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                             owner:self userInfo:nil]];
        self.toolTip = label;
        self.accessibilityElement = YES;
        self.accessibilityRole = NSAccessibilityButtonRole;
        self.accessibilityLabel = label;
    }
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
// The button itself takes the click, never the icon inside it.
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (void)layout { [super layout]; self.icon.frame = self.bounds; }

- (void)updateLayer {
    CGFloat alpha = self.pressed ? 0.16 : self.hovered ? 0.10 : 0;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:alpha].CGColor;
}

- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent *)event { self.pressed = YES; self.needsDisplay = YES; }

- (void)mouseUp:(NSEvent *)event {
    BOOL inside = NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
    self.pressed = NO;
    self.needsDisplay = YES;
    if (inside) [self accessibilityPerformPress];
}

// Dia's commands act on the window in front; make that this button's window.
- (void)bringWindowForward {
    if (self.window && self.window != NSApp.keyWindow) [self.window makeKeyAndOrderFront:nil];
}

- (BOOL)accessibilityPerformPress {
    @try {
        [self bringWindowForward];
        if (self.kind == ALBottomArchive) return ALSendMenuItem(@"History", @"Show History…");
        if (self.kind == ALBottomProfile) return ALSendMenuItem(@"Window", @"Open Profile Switcher");
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        NSArray<NSString *> *titles = @[@"New Tab", @"New Window", @"New Incognito Window", @"New Profile…"];
        for (NSUInteger i = 0; i < titles.count; i++) {
            NSMenuItem *item = [menu addItemWithTitle:titles[i] action:@selector(choose:) keyEquivalent:@""];
            item.target = self;
            item.tag = (NSInteger)i;
        }
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(self.bounds) + 4) inView:self];
        return YES;
    } @catch (NSException *exception) {
        ALLog(@"sidebarBottomBar: %@", exception.reason);
        return NO;
    }
}

- (void)choose:(NSMenuItem *)item {
    @try {
        [self bringWindowForward];
        switch (item.tag) {
            case 0: ALSendMenuItem(@"File", @"New Tab"); break;
            case 1: ALSendMenuItem(@"File", @"New Window"); break;
            case 2: ALSendMenuItem(@"File", @"New Incognito Window"); break;
            case 3: ALSendMenuItem(@"Window", @"New Profile…"); break;
        }
    } @catch (NSException *exception) {
        ALLog(@"sidebarBottomBar: %@", exception.reason);
    }
}

@end

@interface ALBottomBar : NSView
@property (nonatomic) NSArray<ALBottomButton *> *buttons;
// Set while the bar lies over Dia's own footer: the middle of the buttons, in
// points above the bar's bottom edge, and no profile dot of ours (Dia shows
// one dot per profile there). Zero otherwise.
@property (nonatomic) CGFloat diaDotsCentre;
@end

@implementation ALBottomBar

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _buttons = @[[[ALBottomButton alloc] initWithKind:ALBottomArchive], [[ALBottomButton alloc] initWithKind:ALBottomProfile],
                     [[ALBottomButton alloc] initWithKind:ALBottomPlus]];
        for (ALBottomButton *button in _buttons) [self addSubview:button];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
// Only the buttons take clicks; the rest of the bar lets them through (to
// Dia's resize edge, for one).
- (NSView *)hitTest:(NSPoint)point { NSView *hit = [super hitTest:point]; return hit == self ? nil : hit; }

- (void)layout {
    [super layout];
    CGFloat width = NSWidth(self.bounds);
    CGFloat centre = self.diaDotsCentre > 0 ? self.diaDotsCentre : kCentreAboveBottom;
    CGFloat y = round(NSHeight(self.bounds) - centre - kButton / 2);
    self.buttons[1].hidden = self.diaDotsCentre > 0;
    self.buttons[0].frame = NSMakeRect(kEdgeInset, y, kButton, kButton);
    self.buttons[1].frame = NSMakeRect(round((width - kButton) / 2), y, kButton, kButton);
    self.buttons[2].frame = NSMakeRect(width - kEdgeInset - kButton, y, kButton, kButton);
}

@end

static void Arrange(NSView *container) {
    ALBottomBar *bar = objc_getAssociatedObject(container, &kBarKey);
    Class headerClass = ALClass("TabSidebar.SidebarHeaderView"), edgeClass = ALClass("TabSidebar.SidebarResizeRegionView");
    Class footerClass = ALClass("TabSidebar.SidebarContainerFooterView"); // only there with several profiles
    NSView *header = nil, *content = nil;
    BOOL known = container.isFlipped && headerClass && edgeClass; // the layout this was written for
    for (NSView *sub in container.subviews) {
        if (!known) break;
        if (sub == bar || [sub isKindOfClass:edgeClass] || [sub isKindOfClass:NSClassFromString(@"ALAddressBox")]) continue;
        if ([sub isKindOfClass:headerClass]) { if (!header) header = sub; continue; }
        if (footerClass && [sub isKindOfClass:footerClass]) continue; // Dia's row of profile dots
        if (content) known = NO; // two candidates for the tab area
        content = sub;
    }
    if (!known || !header || !content) {
        bar.hidden = YES; // a layout we do not know: no bar
        return;
    }
    if (!bar) {
        bar = [[ALBottomBar alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(container, &kBarKey, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (bar.superview != container) [container addSubview:bar];
    CGFloat width = NSWidth(container.bounds), height = NSHeight(container.bounds);
    BOOL show = ALSidebarBottomBarFits(container, header);
    // With several profiles Dia shows its own footer: a dot per profile, as
    // Arc had. Then the bar lies over that footer, its two outer buttons
    // either side of Dia's dots, and takes no room of its own.
    NSView *footer = ALSidebarDiaFooter(container);
    CGFloat dotsCentre = 0;
    if (footer) {
        Class dotsClass = ALClass("TabSidebar.SpaceSwitcherView");
        NSView *dots = nil;
        for (NSView *sub in footer.subviews) {
            if (dotsClass && [sub isKindOfClass:dotsClass]) { dots = sub; continue; }
            // Anything else Dia shows in its footer would sit under our buttons: no bar then.
            if (!sub.hidden && sub.alphaValue > 0 && NSWidth(sub.frame) > 0 && NSHeight(sub.frame) > 0) show = NO;
        }
        if (!dots || dots.hidden) show = NO;
        else dotsCentre = footer.isFlipped ? NSHeight(footer.bounds) - NSMidY(dots.frame) : NSMidY(dots.frame);
        if (dotsCentre < kButton / 2 || dotsCentre > NSHeight(footer.bounds) - kButton / 2) show = NO;
    }
    bar.hidden = !show;
    NSRect frame = footer ? footer.frame : NSMakeRect(0, height - ALSidebarBottomBarHeight, width, ALSidebarBottomBarHeight);
    if (show) {
        if (!NSEqualRects(bar.frame, frame)) bar.frame = frame;
        if (bar.diaDotsCentre != dotsCentre) { bar.diaDotsCentre = dotsCentre; bar.needsLayout = YES; }
        // Above Dia's footer, so the buttons get their clicks.
        if (footer && [container.subviews indexOfObject:bar] < [container.subviews indexOfObject:footer])
            [container addSubview:bar positioned:NSWindowAbove relativeTo:footer];
    }
    // The tab area ends where the bar begins, while the bar shows. sidebarAddress
    // sizes the same view and leaves the room itself. Dia's footer has its own room.
    if (!ALTweakInstalled("sidebarAddress")) ALInsetFrameEdges(content, 0, 0, (show && !footer) ? ALSidebarBottomBarHeight : 0, 0);
}

static void ContainerLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gContainerLayout)(self, _cmd);
    @try { Arrange(self); } @catch (NSException *exception) { ALLog(@"sidebarBottomBar: %@", exception.reason); }
}

// Dia sizes its footer after the sidebar itself; arrange again when it does.
static IMP gFooterLayout;
static void FooterLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gFooterLayout)(self, _cmd);
    @try {
        if ([self.superview isKindOfClass:ALClass(kContainerClass)]) Arrange(self.superview);
    } @catch (NSException *exception) { ALLog(@"sidebarBottomBar: %@", exception.reason); }
}

static const ALRequirement kNeeds[] = {
    {"TabSidebar.SidebarContainerFooterView", "layout", "v16@0:8"},
    {"_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView", "layout", "v16@0:8"},
    {"TabSidebar.SidebarHeaderView", NULL, NULL},
    {"TabSidebar.SidebarResizeRegionView", NULL, NULL},
};

static BOOL Install(void) {
    if (!ALHook(ALClass(kContainerClass), @selector(layout), (IMP)ContainerLayout, &gContainerLayout)) return NO;
    return ALHook(ALClass("TabSidebar.SidebarContainerFooterView"), @selector(layout), (IMP)FooterLayout, &gFooterLayout);
}

AL_TWEAK(sidebarBottomBar, "Sidebar bottom bar", "History, profiles and a New menu along the bottom of the sidebar, where Arc had its bar.", kNeeds, Install)
