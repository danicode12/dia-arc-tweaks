// Centred command bar: Dia's command bar (⌘L) opens in the middle of the
// page area (the window without the sidebar), 765 points wide with corner radius 12, as Arc's did, instead of
// hanging off the toolbar's address field.
//
// How: the command bar lives in a floating panel view inside the browser
// window. Whenever Dia gives that panel a frame, the frame's left edge, width
// and top edge are replaced; Dia still decides the height.
//
// The visible sheet behind the bar and its shadow are shapes with Dia's
// radius 20; after Dia redraws them their outlines are replaced with the same
// rectangle at radius 12, and the large shadow is made darker and wider, as
// Arc's was.
//
// Known limit: the bar cannot be dragged or resized by hand while this is on.
//
// Touches: the frame of one panel view, the corner radius of the layers
// that frame the bar, and the outline, colour and radius of the bar's sheet
// and shadow.
// Reads nothing. No network.
#import "ArcLook.h"
#import <QuartzCore/QuartzCore.h>

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";
static const CGFloat kBarWidth = 765, kPanelMargin = 10, kSideRoom = 40;
// The bar is placed so that it is centred in the window when its list of
// suggestions is full (about this tall), and it does not jump as the list grows.
static const CGFloat kFullHeight = 327, kMinTop = 60, kRadius = 12, kShadowAlpha = 0.30, kShadowRadius = 34;

static IMP gSetFrame, gSetFrameOrigin, gMovedToSuperview, gLayout, gShadowLayout, gShadowUpdate;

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
    CGFloat top = MAX(kMinTop, round((height - kFullHeight) / 2)) - kPanelMargin;
    // In a short window a long list of suggestions must not run off the bottom.
    top = MAX(0, MIN(top, height - NSHeight(frame)));
    frame.size.width = width;
    // Centred over the page area (the window without the sidebar).
    CGFloat centre = room / 2;
    Class pageAreaClass = ALClass("Window.ContentContainerView");
    NSView *root = panel.window.contentView.superview ?: panel.window.contentView;
    NSView *pageArea = (pageAreaClass && root) ? ALFindSubview(root, pageAreaClass) : nil;
    if (pageArea && NSWidth(pageArea.frame) >= width) centre = NSMidX([holder convertRect:pageArea.bounds fromView:pageArea]);
    frame.origin.x = round(MAX(0, MIN(centre - width / 2, room - width)));
    frame.origin.y = holder.isFlipped ? top : height - top - NSHeight(frame);
    return frame;
}

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    @try { frame = Centred(self, frame); } @catch (NSException *exception) { ALLog(@"commandBarCenter: %@", exception.reason); }
    ((void (*)(id, SEL, NSRect))gSetFrame)(self, _cmd, frame);
}

// Dia moves the panel on its own when it is dragged; keep it centred.
static void SetFrameOrigin(NSView *self, SEL _cmd, NSPoint origin) {
    @try {
        NSRect frame = self.frame;
        frame.origin = origin;
        origin = Centred(self, frame).origin;
    } @catch (NSException *exception) {
        ALLog(@"commandBarCenter: %@", exception.reason);
    }
    ((void (*)(id, SEL, NSPoint))gSetFrameOrigin)(self, _cmd, origin);
}

// Arc's bar has gentler corners (radius 12) than Dia's (20).
static void SoftenCorners(NSView *view, int depth) {
    if (view.layer.cornerRadius > kRadius && view.layer.cornerRadius <= 24) view.layer.cornerRadius = kRadius;
    if (depth > 0) for (NSView *sub in view.subviews) SoftenCorners(sub, depth - 1);
}

static void Layout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gLayout)(self, _cmd);
    @try {
        Class barClass = ALClass("BoostCommandBar.RootView");
        if (!barClass || !ALFindSubview(self, barClass)) return;
        // Only the panel's own frame layers (down to the bar), not what is inside the bar.
        for (NSView *sub in self.subviews) if (ALFindSubview(sub, barClass)) SoftenCorners(sub, 2);
    } @catch (NSException *exception) {
        ALLog(@"commandBarCenter: %@", exception.reason);
    }
}

// The bar's visible sheet and its shadow are drawn by two shadow views
// behind the bar, as shapes with Dia's radius 20. After Dia redraws one, its
// shape and shadow outline are replaced by the same rectangle with radius 12.
// A rounded rectangle with radius 12 over the same box as `outline`, or NULL
// if the outline is not the view's own rectangle (a cut-out mask, an offset
// shape) or already is that rounded rectangle. The caller releases it.
static CGPathRef RoundedLike(CGPathRef outline, NSRect bounds) CF_RETURNS_RETAINED {
    CGRect box = CGPathGetBoundingBox(outline);
    if (fabs(box.size.width - NSWidth(bounds)) > 1 || fabs(box.size.height - NSHeight(bounds)) > 1) return NULL;
    if (box.size.width < 2 * kRadius || box.size.height < 2 * kRadius) return NULL;
    CGPathRef path = CGPathCreateWithRoundedRect(box, kRadius, kRadius, NULL);
    if (CGPathEqualToPath(path, outline)) { CGPathRelease(path); return NULL; }
    return path;
}

static void SetWithoutAnimation(void (^change)(void)) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    change();
    [CATransaction commit];
}

static void ReshapeShadow(NSView *view) {
    Class panelRoot = ALClass("AssistantPanelUIBase.AssistantPanelRootView"), panelClass = ALClass(kPanelClass);
    NSView *root = view.superview;
    if (!panelRoot || !panelClass || ![root isKindOfClass:panelRoot]) return;
    BOOL floating = NO;
    for (NSView *up = root.superview; up && !floating; up = up.superview) floating = [up isKindOfClass:panelClass];
    if (!floating) return; // the bar inside the New Tab page keeps Dia's shape
    Class barClass = ALClass("BoostCommandBar.RootView");
    if (!barClass || !ALFindSubview(root, barClass)) return; // another panel of Dia's, not the command bar
    for (CALayer *layer in view.layer.sublayers) {
        CGPathRef shape = [layer isKindOfClass:CAShapeLayer.class] ? ((CAShapeLayer *)layer).path : NULL;
        if (shape) {
            CGPathRef path = RoundedLike(shape, view.bounds);
            if (path) { SetWithoutAnimation(^{ ((CAShapeLayer *)layer).path = path; }); CGPathRelease(path); }
        }
        if (layer.shadowPath) {
            CGPathRef path = RoundedLike(layer.shadowPath, view.bounds);
            if (path) { SetWithoutAnimation(^{ layer.shadowPath = path; }); CGPathRelease(path); }
            // Dia's shadow is black at 12% with radius 24; Arc's was darker and wider.
            CGFloat alpha = layer.shadowColor ? CGColorGetAlpha(layer.shadowColor) : 0;
            if (layer.shadowOpacity > 0.5 && alpha > 0.05 && alpha < kShadowAlpha - 0.01 && layer.shadowRadius >= 16) {
                SetWithoutAnimation(^{
                    layer.shadowColor = [NSColor colorWithWhite:0 alpha:kShadowAlpha].CGColor;
                    layer.shadowRadius = kShadowRadius;
                });
            }
        }
    }
}

static void ShadowLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gShadowLayout)(self, _cmd);
    @try { ReshapeShadow(self); } @catch (NSException *exception) { ALLog(@"commandBarCenter: %@", exception.reason); }
}

static void ShadowUpdate(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gShadowUpdate)(self, _cmd);
    @try { ReshapeShadow(self); } @catch (NSException *exception) { ALLog(@"commandBarCenter: %@", exception.reason); }
}

// Dia may size the panel before putting it in the window; place it again once it is in.
static void MovedToSuperview(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gMovedToSuperview)(self, _cmd);
    @try {
        if (!self.superview) return;
        NSRect frame = self.frame;
        if (!NSEqualRects(frame, Centred(self, frame))) self.frame = frame; // only a command bar that is not yet where it belongs
    } @catch (NSException *exception) {
        ALLog(@"commandBarCenter: %@", exception.reason);
    }
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "viewDidMoveToSuperview", "v16@0:8"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrameOrigin:", "v32@0:8{CGPoint=dd}16"},
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "layout", "v16@0:8"},
    {"BoostCommandBar.RootView", NULL, NULL},
    {"ARCUI.ShadowView", "layout", "v16@0:8"},
    {"ARCUI.ShadowView", "updateLayer", "v16@0:8"},
    {"AssistantPanelUIBase.AssistantPanelRootView", NULL, NULL},
    {"Window.PlatformWindow", NULL, NULL},
    {"Window.ContentContainerView", NULL, NULL},
};

static BOOL Install(void) {
    Class panel = ALClass(kPanelClass);
    return ALHook(panel, @selector(setFrame:), (IMP)SetFrame, &gSetFrame) &&
           ALHook(panel, @selector(setFrameOrigin:), (IMP)SetFrameOrigin, &gSetFrameOrigin) &&
           ALHook(panel, @selector(layout), (IMP)Layout, &gLayout) &&
           ALHook(ALClass("ARCUI.ShadowView"), @selector(layout), (IMP)ShadowLayout, &gShadowLayout) &&
           ALHook(ALClass("ARCUI.ShadowView"), @selector(updateLayer), (IMP)ShadowUpdate, &gShadowUpdate) &&
           ALHook(panel, @selector(viewDidMoveToSuperview), (IMP)MovedToSuperview, &gMovedToSuperview);
}

AL_TWEAK(commandBarCenter, "Centred command bar", "The command bar opens in the middle of the window, as in Arc.", kNeeds, Install)
