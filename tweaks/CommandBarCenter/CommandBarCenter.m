// Centred command bar: Dia's command bar (⌘L) opens in the middle of the
// window, 765 points wide, as Arc's did, instead of hanging off the toolbar's
// address field.
//
// How: the command bar lives in a floating panel view inside the browser
// window. Whenever Dia gives that panel a frame, the frame's left edge, width
// and top edge are replaced; Dia still decides the height.
//
// Known limit: the bar cannot be dragged or resized by hand while this is on.
//
// Touches: the frame of one panel view. Reads nothing. No network.
#import "ArcLook.h"

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";
static const CGFloat kBarWidth = 765, kPanelMargin = 10, kSideRoom = 40, kTopFraction = 0.2;

static IMP gSetFrame, gMovedToSuperview;

// The frame we want for a panel Dia wants at `frame`, or `frame` unchanged if
// this is not a command bar in a browser window.
static NSRect Centred(NSView *panel, NSRect frame) {
    NSView *holder = panel.superview;
    if (!holder || ![NSStringFromClass(panel.window.class) isEqualToString:@"Window.PlatformWindow"]) return frame;
    Class barClass = ALClass("BoostCommandBar.RootView");
    if (!barClass || !ALFindSubview(panel, barClass)) return frame;
    CGFloat room = NSWidth(holder.bounds), height = NSHeight(holder.bounds);
    // The panel has a 10 point invisible border for its resize handles.
    CGFloat width = MIN(kBarWidth, room - 2 * kSideRoom) + 2 * kPanelMargin;
    if (width < 300 || height < 200) return frame;
    CGFloat top = round(height * kTopFraction) - kPanelMargin;
    // In a short window a long list of suggestions must not run off the bottom.
    top = MAX(0, MIN(top, height - NSHeight(frame)));
    frame.size.width = width;
    frame.origin.x = round((room - width) / 2);
    frame.origin.y = holder.isFlipped ? top : height - top - NSHeight(frame);
    return frame;
}

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    @try { frame = Centred(self, frame); } @catch (NSException *exception) { ALLog(@"commandBarCenter: %@", exception.reason); }
    ((void (*)(id, SEL, NSRect))gSetFrame)(self, _cmd, frame);
}

// Dia may size the panel before putting it in the window; place it again once it is in.
static void MovedToSuperview(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gMovedToSuperview)(self, _cmd);
    if (self.superview) self.frame = self.frame;
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "viewDidMoveToSuperview", "v16@0:8"},
    {"BoostCommandBar.RootView", NULL, NULL},
    {"Window.PlatformWindow", NULL, NULL},
};

static BOOL Install(void) {
    Class panel = ALClass(kPanelClass);
    return ALHook(panel, @selector(setFrame:), (IMP)SetFrame, &gSetFrame) &&
           ALHook(panel, @selector(viewDidMoveToSuperview), (IMP)MovedToSuperview, &gMovedToSuperview);
}

AL_TWEAK(commandBarCenter, "Centred command bar", "The command bar opens in the middle of the window, as in Arc.", kNeeds, Install)
