// Plain command bar: the floating command bar (⌘L) is just a text field and
// its list of suggestions, as Arc's was. Dia's bottom row ("Add tabs or
// files", the microphone and the Go button) is tucked out of sight. Enter
// still goes. The bar inside Dia's New Tab page is left as it is.
//
// How: the floating panel is made shorter by the height of that row, and after
// Dia lays the bar out, the row is moved just below the panel's visible area
// and the suggestions list is stretched down to the panel's bottom edge. The
// row is never hidden or removed.
//
// Touches: the height of the command bar panel and the frames of two views
// inside it. Reads nothing. No network.
#import "ArcLook.h"

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";

static IMP gSetFrame, gBarLayout;

static NSView *DirectChild(NSView *parent, const char *className) {
    Class cls = ALClass(className);
    for (NSView *sub in parent.subviews) if (cls && [sub isKindOfClass:cls]) return sub;
    return nil;
}

// The bottom row of the bar inside this panel, or nil.
static NSView *BottomRow(NSView *panel) {
    Class barClass = ALClass("BoostCommandBar.RootView"), rowClass = ALClass("BoostCommandBar.ToolbarView");
    NSView *bar = barClass ? ALFindSubview(panel, barClass) : nil;
    return (bar && rowClass) ? ALFindSubview(bar, rowClass) : nil;
}

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    @try {
        NSView *row = BottomRow(self);
        CGFloat cut = row ? NSHeight(row.frame) : 0;
        if (cut > 0 && cut < 120 && frame.size.height - cut >= 40) {
            frame.size.height -= cut;
            if (self.superview && !self.superview.isFlipped) frame.origin.y += cut; // keep the top edge where it was
        }
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
    ((void (*)(id, SEL, NSRect))gSetFrame)(self, _cmd, frame);
}

static BOOL InsidePanel(NSView *view) {
    Class panelClass = ALClass(kPanelClass);
    for (NSView *up = view.superview; up; up = up.superview) if (panelClass && [up isKindOfClass:panelClass]) return YES;
    return NO;
}

static void BarLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gBarLayout)(self, _cmd);
    @try {
        if (!InsidePanel(self)) return; // the New Tab page's bar keeps its row
        NSView *row = ALFindSubview(self, ALClass("BoostCommandBar.ToolbarView"));
        NSView *content = row.superview;
        NSView *list = content ? DirectChild(content, "BoostCommandBar.SuggestionsView") : nil;
        if (!row || !list || !content.isFlipped) return;
        CGFloat bottom = NSHeight(content.bounds);
        NSRect rowFrame = row.frame, listFrame = list.frame;
        rowFrame.origin.y = bottom; // just below the visible area, which is clipped
        listFrame.size.height = MAX(0, bottom - NSMinY(listFrame));
        if (!NSEqualRects(row.frame, rowFrame)) row.frame = rowFrame;
        if (!NSEqualRects(list.frame, listFrame)) list.frame = listFrame;
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"BoostCommandBar.RootView", "layout", "v16@0:8"},
    {"BoostCommandBar.ToolbarView", NULL, NULL},
    {"BoostCommandBar.SuggestionsView", NULL, NULL},
};

static BOOL Install(void) {
    return ALHook(ALClass("BoostCommandBar.RootView"), @selector(layout), (IMP)BarLayout, &gBarLayout) &&
           ALHook(ALClass(kPanelClass), @selector(setFrame:), (IMP)SetFrame, &gSetFrame);
}

AL_TWEAK(plainCommandBar, "Plain command bar", "The floating command bar is a text field and suggestions only.", kNeeds, Install)
