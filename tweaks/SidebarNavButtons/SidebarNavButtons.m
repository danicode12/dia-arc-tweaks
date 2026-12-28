// Sidebar navigation buttons: Back, Forward and Reload sit at the top right of
// the sidebar, next to the window buttons, as in Arc.
//
// How: after Dia lays out the sidebar's header row, three small buttons of our
// own are placed at its right end. Dia's own controls that would sit under
// them (the profile badge and the "Recent tabs" search button) are faded out,
// never hidden or removed. Each button sends Dia's own action: Back and
// Forward as the History menu does, Reload through the View menu's "Refresh".
// Back and Forward are dimmed when Dia's own menu items are disabled.
//
// Adds: three views of our own to the sidebar header, and one observer for
// window updates. After each event a window handles, the buttons are placed
// again (a few frame comparisons) and Dia's controls under them re-faded;
// Back and Forward are re-dimmed at most twice a second.
// Touches: the transparency of the header controls under the buttons; the
// main menu (read, and to trigger "Refresh"); Dia's actions navigateTabBack:
// and navigateTabForward: (nothing happens if Dia no longer has them).
// Reads nothing about pages. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kContainerClass = "_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView";
static const CGFloat kMaxPitch = 34, kMinPitch = 22, kRightInset = 5, kButtonHeight = 28, kMinWidth = 170;

static IMP gHeaderLayout;
static NSHashTable<NSView *> *gBars;
static char kBarKey, kFadedKey;

typedef NS_ENUM(NSInteger, ALNavKind) { ALNavBack, ALNavForward, ALNavReload };

@interface ALNavButton : NSView
@property (nonatomic) ALNavKind kind;
@property (nonatomic) NSImageView *icon;
@property (nonatomic) BOOL hovered, pressed, enabled;
@end

@implementation ALNavButton

- (instancetype)initWithKind:(ALNavKind)kind {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _kind = kind;
        _enabled = YES;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 6;
        NSString *symbol = kind == ALNavBack ? @"arrow.left" : kind == ALNavForward ? @"arrow.right" : @"arrow.clockwise";
        NSString *label = kind == ALNavBack ? @"Back" : kind == ALNavForward ? @"Forward" : @"Reload";
        NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
        image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightSemibold]];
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
    CGFloat alpha = !self.enabled ? 0 : self.pressed ? 0.16 : self.hovered ? 0.10 : 0;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:alpha].CGColor;
    self.icon.alphaValue = self.enabled ? 1 : 0.35;
}

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    _enabled = enabled;
    self.needsDisplay = YES;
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

- (BOOL)accessibilityPerformPress {
    @try {
        // Dia's actions go to the window in front; make that this button's window.
        if (self.window && self.window != NSApp.keyWindow) [self.window makeKeyAndOrderFront:nil];
        if (self.kind == ALNavReload) return ALSendMenuItem(@"View", @"Refresh");
        NSString *action = self.kind == ALNavBack ? @"navigateTabBack:" : @"navigateTabForward:";
        return [NSApp sendAction:NSSelectorFromString(action) to:nil from:self];
    } @catch (NSException *exception) {
        ALLog(@"sidebarNavButtons: %@", exception.reason);
        return NO;
    }
}

@end

// Holds the three buttons; one per sidebar header.
@interface ALNavBar : NSView
@property (nonatomic) NSArray<ALNavButton *> *buttons;
@property (nonatomic) NSTimeInterval lastCheck;
@property (nonatomic, weak) NSStackView *row; // Dia's header row
@property (nonatomic, weak) NSView *toggle;   // Dia's sidebar toggle in that row
@end

static NSMenuItem *ItemWithAction(NSMenu *menu, SEL action) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action == action) return item;
        if (item.submenu) {
            NSMenuItem *found = ItemWithAction(item.submenu, action);
            if (found) return found;
        }
    }
    return nil;
}

@implementation ALNavBar

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _buttons = @[[[ALNavButton alloc] initWithKind:ALNavBack], [[ALNavButton alloc] initWithKind:ALNavForward],
                     [[ALNavButton alloc] initWithKind:ALNavReload]];
        for (ALNavButton *button in _buttons) [self addSubview:button];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)layout {
    [super layout];
    CGFloat pitch = NSWidth(self.bounds) / 3;
    for (NSUInteger i = 0; i < 3; i++)
        self.buttons[i].frame = NSMakeRect(round(i * pitch), 0, round(pitch), NSHeight(self.bounds));
}

// Dims Back and Forward to match Dia's own menu items. Only for the window in front.
- (void)refreshEnabled {
    if (self.hidden || self.window != NSApp.keyWindow) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now - self.lastCheck < 0.5) return;
    self.lastCheck = now;
    NSMenuItem *back = ItemWithAction(NSApp.mainMenu, NSSelectorFromString(@"navigateTabBack:"));
    NSMenuItem *forward = ItemWithAction(NSApp.mainMenu, NSSelectorFromString(@"navigateTabForward:"));
    [back.menu update];
    if (forward.menu != back.menu) [forward.menu update];
    self.buttons[0].enabled = back ? back.enabled : YES;
    self.buttons[1].enabled = forward ? forward.enabled : YES;
}

@end

static void FadeControlsUnder(NSView *header, NSView *bar, NSStackView *row, NSView *toggle, BOOL show);

static void ArrangeHeader(NSView *header) {
    // Only the header inside the sidebar, not the stub shown when the sidebar is closed.
    Class containerClass = ALClass(kContainerClass);
    if (!containerClass || ![header.superview isKindOfClass:containerClass] || !header.isFlipped) return;
    ALNavBar *bar = objc_getAssociatedObject(header, &kBarKey);
    if (!bar) {
        bar = [[ALNavBar alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(header, &kBarKey, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gBars addObject:bar];
    }
    if (bar.superview != header) [header addSubview:bar];

    // Dia's row: window buttons, then the sidebar toggle, then the rest.
    NSStackView *row = nil;
    for (NSView *sub in header.subviews) if ([sub isKindOfClass:NSStackView.class]) { row = (NSStackView *)sub; break; }
    Class lightsClass = ALClass("ARCUI.WindowStandardButtons");
    NSView *toggle = nil;
    NSArray<NSView *> *controls = row.arrangedSubviews;
    for (NSUInteger i = 0; i + 1 < controls.count; i++) {
        if (lightsClass && [controls[i] isKindOfClass:lightsClass]) { toggle = controls[i + 1]; break; }
    }
    CGFloat width = NSWidth(header.bounds);
    CGFloat leftLimit = toggle ? NSMaxX([header convertRect:toggle.bounds fromView:toggle]) - 4 : width;
    CGFloat pitch = MIN(kMaxPitch, floor((width - kRightInset - leftLimit) / 3));
    BOOL leftToRight = header.userInterfaceLayoutDirection != NSUserInterfaceLayoutDirectionRightToLeft; // mirrored layouts keep Dia's header
    BOOL show = row && toggle && leftToRight && width >= kMinWidth && pitch >= kMinPitch;
    bar.hidden = !show;
    bar.row = row;
    bar.toggle = toggle;
    if (show) {
        CGFloat centre = NSMidY([header convertRect:toggle.bounds fromView:toggle]);
        NSRect frame = NSMakeRect(width - kRightInset - 3 * pitch, round(2 * (centre - kButtonHeight / 2)) / 2, 3 * pitch, kButtonHeight);
        if (!NSEqualRects(bar.frame, frame)) bar.frame = frame;
        [bar refreshEnabled];
    }
    FadeControlsUnder(header, bar, row, toggle, show);
}

// Fades Dia's controls that sit under our buttons, and brings them back when
// the buttons are not shown. Dia sets their transparency again when the mouse
// passes over them, so this also runs after each event the window handles.
static void FadeControlsUnder(NSView *header, NSView *bar, NSStackView *row, NSView *toggle, BOOL show) {
    Class lightsClass = ALClass("ARCUI.WindowStandardButtons");
    for (NSView *control in row.arrangedSubviews) {
        if (control == toggle || (lightsClass && [control isKindOfClass:lightsClass])) continue;
        BOOL under = show && NSIntersectsRect([header convertRect:control.bounds fromView:control], bar.frame);
        BOOL faded = [objc_getAssociatedObject(control, &kFadedKey) boolValue];
        if (under && control.alphaValue != 0) control.alphaValue = 0;
        if (!under && faded) control.alphaValue = 1;
        if (under != faded) objc_setAssociatedObject(control, &kFadedKey, @(under), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void HeaderLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gHeaderLayout)(self, _cmd);
    @try { ArrangeHeader(self); } @catch (NSException *exception) { ALLog(@"sidebarNavButtons: %@", exception.reason); }
}

static const ALRequirement kNeeds[] = {
    {"TabSidebar.SidebarHeaderView", "layout", "v16@0:8"},
    {"_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView", NULL, NULL},
    {"ARCUI.WindowStandardButtons", NULL, NULL},
};

static BOOL Install(void) {
    gBars = [NSHashTable weakObjectsHashTable];
    if (!ALHook(ALClass("TabSidebar.SidebarHeaderView"), @selector(layout), (IMP)HeaderLayout, &gHeaderLayout)) return NO;
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidUpdateNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        @try {
            for (NSView *view in gBars.allObjects) {
                ALNavBar *bar = (ALNavBar *)view;
                if (bar.window != note.object || !bar.superview) continue;
                // Arranged again here, cheaply, because another tweak may move
                // the header's row after our own pass over it.
                ArrangeHeader(bar.superview);
            }
        } @catch (NSException *exception) {
            ALLog(@"sidebarNavButtons: %@", exception.reason);
        }
    }];
    return YES;
}

AL_TWEAK(sidebarNavButtons, "Sidebar navigation buttons", "Back, Forward and Reload at the top of the sidebar, as in Arc.", kNeeds, Install)
