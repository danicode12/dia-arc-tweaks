// Arc-style command bar: the floating command bar (⌘L) is shaped like Arc's.
//  - Just a text field and its list of suggestions: Dia's bottom row ("Add
//    tabs or files", the microphone and the Go button) is tucked out of sight.
//    Enter still goes.
//  - A taller input area (63.5 points) with 18 point text and Arc's
//    placeholder, "Search or Enter URL…", and a hairline under it.
//  - Taller suggestion rows (50 point pitch).
// The bar inside Dia's New Tab page is left as it is.
//
// How: the floating panel's height is adjusted by the difference, and after
// Dia lays the bar out, its parts are re-placed: the input lower and taller,
// the list below it and stretched to the panel's bottom edge, Dia's bottom
// row moved just below the visible area (never hidden or removed). The text
// view's font and placeholder are set through AppKit's own text-view
// properties. Rows are made taller by adding to the height Dia reports.
//
// Adds: one hairline view of our own inside the bar.
// Touches: the height of the command bar panel; the frames of three views
// inside it; the font and placeholder of its text view; its row height.
// Reads nothing. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";

static IMP gSetFrame, gBarLayout, gRowHeight;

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

static const CGFloat kExtraInput = 16.5; // Dia's input area is 47 points tall; Arc's is 63.5
static const CGFloat kInputFont = 18, kExtraRow = 10, kDividerInset = 11.5, kInputArea = 63.5, kListTopPad = 6, kBottomPad = 8;
static char kDividerKey;

static BOOL InsidePanel(NSView *view) {
    Class panelClass = ALClass(kPanelClass);
    for (NSView *up = view.superview; up; up = up.superview) if (panelClass && [up isKindOfClass:panelClass]) return YES;
    return NO;
}

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    @try {
        NSView *row = BottomRow(self);
        if (row) {
            CGFloat was = frame.size.height, want = was - (NSHeight(row.frame) - kExtraInput);
            // With suggestions showing, the height is worked out from the rows
            // themselves, because Dia sized the panel for its own shorter rows.
            NSView *list = DirectChild(row.superview, "BoostCommandBar.SuggestionsView");
            NSTableView *table = list ? (NSTableView *)ALFindSubview(list, NSTableView.class) : nil;
            NSInteger rows = [table isKindOfClass:NSTableView.class] ? table.numberOfRows : 0;
            if (rows > 0 && rows <= 12 && NSHeight(list.frame) > 0) {
                CGFloat listHeight = NSMaxY([table rectOfRow:rows - 1]);
                NSView *holder = row.superview;
                CGFloat border = NSHeight(self.frame) - NSHeight([self convertRect:holder.bounds fromView:holder]); // the panel's invisible margin
                if (listHeight > 0 && border >= 0 && border <= 40)
                    want = kInputArea + kListTopPad + listHeight + kBottomPad + border;
            }
            if (want >= 40 && want < 900) {
                frame.size.height = want;
                if (self.superview && !self.superview.isFlipped) frame.origin.y += was - want; // keep the top edge where it was
            }
        }
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
    ((void (*)(id, SEL, NSRect))gSetFrame)(self, _cmd, frame);
}

// Arc's larger text and placeholder, through NSTextView's own properties.
static void StyleInput(NSView *input) {
    NSTextView *text = nil;
    for (NSView *view = input; view && !text;) {
        NSView *next = nil;
        for (NSView *sub in view.subviews) {
            if ([sub isKindOfClass:NSTextView.class]) { text = (NSTextView *)sub; break; }
            if (!next && ([sub isKindOfClass:NSScrollView.class] || [sub isKindOfClass:NSClipView.class] ||
                          [NSStringFromClass(sub.class) containsString:@"TextContainerView"])) next = sub;
        }
        view = next;
    }
    if (!text) return;
    NSFont *font = [NSFont systemFontOfSize:kInputFont];
    if (text.font.pointSize != kInputFont) text.font = font;
    if ([text.typingAttributes[NSFontAttributeName] pointSize] != kInputFont) {
        NSMutableDictionary *typing = [text.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        typing[NSFontAttributeName] = font;
        text.typingAttributes = typing;
    }
    // The placeholder is an AppKit text-view property that has no public
    // header; it is only touched if this text view has it.
    SEL getter = NSSelectorFromString(@"placeholderAttributedString"), setter = NSSelectorFromString(@"setPlaceholderAttributedString:");
    if ([text respondsToSelector:getter] && [text respondsToSelector:setter]) {
        NSAttributedString *now = [text valueForKey:@"placeholderAttributedString"];
        NSString *want = @"Search or Enter URL…";
        if ([now isKindOfClass:NSAttributedString.class] && now.length &&
            (![now.string isEqualToString:want] || [[now attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize] != kInputFont)) {
            NSMutableDictionary *attributes = [[now attributesAtIndex:0 effectiveRange:NULL] mutableCopy];
            attributes[NSFontAttributeName] = font;
            [text setValue:[[NSAttributedString alloc] initWithString:want attributes:attributes] forKey:@"placeholderAttributedString"];
        }
    }
}

static void BarLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gBarLayout)(self, _cmd);
    @try {
        if (!InsidePanel(self)) return; // the New Tab page's bar is left alone
        NSView *row = ALFindSubview(self, ALClass("BoostCommandBar.ToolbarView"));
        NSView *content = row.superview;
        NSView *list = content ? DirectChild(content, "BoostCommandBar.SuggestionsView") : nil;
        NSView *input = content ? DirectChild(content, "BoostCommandBar.InputContainerView") : nil;
        if (!row || !list || !input || !content.isFlipped) return;
        CGFloat bottom = NSHeight(content.bounds);
        // Dia has just placed these three; re-place them from where it put them.
        NSRect rowFrame = row.frame, listFrame = list.frame, inputFrame = input.frame;
        CGFloat grow = ceil(kInputFont * 1.35) - NSHeight(inputFrame); // room for the larger text
        if (grow < 0 || grow > 12) grow = 0;
        inputFrame.origin.y += round((kExtraInput - grow) / 2);
        inputFrame.size.height += grow;
        listFrame.origin.y = kInputArea + kListTopPad; // Dia hangs the list from the bottom row; ours starts under the input
        listFrame.size.height = MAX(0, bottom - NSMinY(listFrame));
        rowFrame.origin.y = bottom; // just below the visible area, which is clipped
        if (!NSEqualRects(row.frame, rowFrame)) row.frame = rowFrame;
        if (!NSEqualRects(list.frame, listFrame)) list.frame = listFrame;
        if (!NSEqualRects(input.frame, inputFrame)) input.frame = inputFrame;
        StyleInput(input);

        // Arc's hairline between the input and the list, shown when there is a list.
        NSView *divider = objc_getAssociatedObject(content, &kDividerKey);
        if (!divider) {
            divider = [[NSView alloc] initWithFrame:NSZeroRect];
            divider.wantsLayer = YES;
            objc_setAssociatedObject(content, &kDividerKey, divider, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (divider.superview != content) [content addSubview:divider];
        divider.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.12].CGColor;
        divider.frame = NSMakeRect(kDividerInset, kInputArea - 0.5, MAX(0, NSWidth(content.bounds) - 2 * kDividerInset), 0.5);
        divider.hidden = NSHeight(listFrame) < 8;
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
}

static CGFloat RowHeight(NSView *self, SEL _cmd, NSTableView *table, NSInteger row) {
    CGFloat height = ((CGFloat (*)(id, SEL, id, NSInteger))gRowHeight)(self, _cmd, table, row);
    return (height > 20 && InsidePanel(self)) ? height + kExtraRow : height;
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"BoostCommandBar.RootView", "layout", "v16@0:8"},
    {"BoostCommandBar.ToolbarView", NULL, NULL},
    {"BoostCommandBar.SuggestionsView", "tableView:heightOfRow:", "d32@0:8@16q24"},
    {"BoostCommandBar.InputContainerView", NULL, NULL},
};

static BOOL Install(void) {
    return ALHook(ALClass("BoostCommandBar.SuggestionsView"), @selector(tableView:heightOfRow:), (IMP)RowHeight, &gRowHeight) &&
           ALHook(ALClass("BoostCommandBar.RootView"), @selector(layout), (IMP)BarLayout, &gBarLayout) &&
           ALHook(ALClass(kPanelClass), @selector(setFrame:), (IMP)SetFrame, &gSetFrame);
}

AL_TWEAK(plainCommandBar, "Arc-style command bar", "The floating command bar is shaped like Arc's: a large text field and suggestions only.", kNeeds, Install)
