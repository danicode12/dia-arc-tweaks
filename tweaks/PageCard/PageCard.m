// Page card: the page sits in the window as Arc's did, with a 10 point margin
// at the top, right and bottom (Dia uses 5) and gently rounded corners
// (radius 6; Dia uses 12).
//
// How: whenever Dia gives a page pane's frame view a frame, the frame is
// pulled in by 5 more points on three sides. After Dia styles the pane, any
// corner radius above 6 on its direct layers is lowered to 6.
//
// Touches: the frame of the page pane's frame view and the corner radius of
// the layers directly inside it.
// Reads nothing. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kFrameClass = "_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView";
static const CGFloat kExtraInset = 5, kRadius = 6;

static IMP gSetFrame, gLayout;

static char kOursKey;

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSValue *ours = objc_getAssociatedObject(self, &kOursKey);
    // A frame equal to the one we last set is Dia writing the current frame
    // back (read, modify nothing, write): it is already inset.
    BOOL already = ours && NSEqualRects(ours.rectValue, frame);
    // Only for a pane in a browser window, and only if it stays a sensible size.
    if (!already && frame.size.width > 200 && frame.size.height > 200 && self.superview.isFlipped) {
        frame.origin.y += kExtraInset;
        frame.size.height -= 2 * kExtraInset;
        frame.size.width -= kExtraInset;
        objc_setAssociatedObject(self, &kOursKey, [NSValue valueWithRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ((void (*)(id, SEL, NSRect))gSetFrame)(self, _cmd, frame);
}

static void Layout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gLayout)(self, _cmd);
    for (NSView *sub in self.subviews) {
        if (sub.layer.cornerRadius > kRadius) sub.layer.cornerRadius = kRadius;
    }
}

static const ALRequirement kNeeds[] = {
    {"_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView", "layout", "v16@0:8"},
};

static BOOL Install(void) {
    Class frame = ALClass(kFrameClass);
    return ALHook(frame, @selector(setFrame:), (IMP)SetFrame, &gSetFrame) &&
           ALHook(frame, @selector(layout), (IMP)Layout, &gLayout);
}

AL_TWEAK(pageCard, "Page card", "Arc's page margins and corner radius.", kNeeds, Install)
