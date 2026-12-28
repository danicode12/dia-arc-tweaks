// Arc-style command bar: the floating command bar (⌘L) is shaped like Arc's.
//  - Just a text field and its list of suggestions: Dia's bottom row ("Add
//    tabs or files", the microphone and the Go button) is tucked out of sight.
//    Enter still goes.
//  - A taller input area (63.5 points) with 18 point text and Arc's
//    placeholder, "Search or Enter URL…", and a hairline under it.
//  - Taller suggestion rows (50 point pitch) with 14 point text, the
//    highlight inset 10 points with corner radius 6.5, icon and text where
//    Arc had them.
//  - Arc's hairline edge around the bar.
// The bar inside Dia's New Tab page is left as it is.
//
// How: the floating panel's height is adjusted by the difference, and after
// Dia lays the bar out, its parts are re-placed: the input lower and taller,
// the list below it and stretched to the panel's bottom edge, Dia's bottom
// row moved just below the visible area (never hidden or removed). The text
// view's font and placeholder are set through AppKit's own text-view
// properties. Rows are made taller by adding to the height Dia reports.
//
// Adds: one hairline view of our own inside the bar, and one around it (a
// hairline edge on top, which never takes clicks).
// Touches: the height of the command bar panel; the frames of the views
// inside it named above; the font and placeholder of its text view; its row
// height; in each suggestion row, the highlight's frame and corner radius,
// the spacing after the icon and the font size of the row's text.
// Reads: the styled text of each suggestion row, to set it again with 14
// point fonts in place of 13. Nothing is kept or passed on. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";

static IMP gSetFrame, gBarLayout, gRowHeight, gCellLayout, gTitleLayout, gInputLayout;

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
static const CGFloat kPanelBorder = 20;  // the panel's invisible margin for its resize handles, 10 points a side
static const CGFloat kInputFont = 18, kExtraRow = 10, kDividerInset = 11.5, kInputArea = 63.5, kListTopPad = 4.5, kBottomPad = 9.5;
// Suggestion rows: Dia's and Arc's numbers.
static const CGFloat kDiaRowFont = 13, kArcRowFont = 14, kDiaRowInset = 8, kArcRowInset = 10, kRowRadius = 6.5;
static const CGFloat kIconShift = 2, kTextShift = 4, kDiaIconGap = 4;
static char kDividerKey, kEdgeKey;

// A view of ours that never takes clicks.
@interface ALBarDecoration : NSView
@end
@implementation ALBarDecoration
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isFlipped { return YES; }
@end

static BOOL InsidePanel(NSView *view) {
    Class panelClass = ALClass(kPanelClass);
    for (NSView *up = view.superview; up; up = up.superview) if (panelClass && [up isKindOfClass:panelClass]) return YES;
    return NO;
}

static void SetFrame(NSView *self, SEL _cmd, NSRect frame) {
    @try {
        NSView *row = BottomRow(self);
        if (row) {
            // The height is worked out from the bar's own parts, not from the
            // height Dia asks for (which is for its shorter rows and its
            // bottom row), so setting the same frame twice changes nothing.
            CGFloat was = frame.size.height, want = kInputArea + kPanelBorder;
            NSView *list = DirectChild(row.superview, "BoostCommandBar.SuggestionsView");
            NSTableView *table = list ? (NSTableView *)ALFindSubview(list, NSTableView.class) : nil;
            NSInteger rows = [table isKindOfClass:NSTableView.class] ? table.numberOfRows : 0;
            if (rows > 0 && rows <= 12 && !list.hidden) {
                CGFloat listHeight = NSMaxY([table rectOfRow:rows - 1]);
                if (listHeight > 0) want = kInputArea + kListTopPad + listHeight + kBottomPad + kPanelBorder;
            } else if (rows == 0 && ALCommandBarExtraList && ALCommandBarExtraList(self) > 0) {
                // Another tweak's list (open tabs) under an empty input.
                want = ALCommandBarListTop + ALCommandBarExtraList(self) + kBottomPad + kPanelBorder;
            } else if (rows > 12) {
                want = was - (NSHeight(row.frame) - kExtraInput); // a list longer than we expect: Dia's height less its bottom row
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
static NSTextView *StyleInput(NSView *input) {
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
    if (!text) return nil;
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
        NSFont *placeholderFont = [NSFont systemFontOfSize:kInputFont weight:NSFontWeightMedium]; // Arc's placeholder is a little heavier than typed text
        NSFont *has = now.length ? [now attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
        if ([now isKindOfClass:NSAttributedString.class] && now.length &&
            (![now.string isEqualToString:want] || ![has isKindOfClass:NSFont.class] || ![has.fontName isEqualToString:placeholderFont.fontName] || has.pointSize != kInputFont)) {
            NSMutableDictionary *attributes = [[now attributesAtIndex:0 effectiveRange:NULL] mutableCopy];
            attributes[NSFontAttributeName] = placeholderFont;
            [text setValue:[[NSAttributedString alloc] initWithString:want attributes:attributes] forKey:@"placeholderAttributedString"];
        }
    }
    return text;
}

// Arc's hairline edge around the bar. `sheet` is the bar's rounded sheet,
// `holder` the view that frames it. (Dia already draws a large soft shadow.)
static void Decorate(NSView *holder, NSView *sheet) {
    ALBarDecoration *edge = objc_getAssociatedObject(holder, &kEdgeKey);
    if (!edge) {
        edge = [[ALBarDecoration alloc] initWithFrame:NSZeroRect];
        edge.wantsLayer = YES;
        edge.layer.borderWidth = 0.5;
        objc_setAssociatedObject(holder, &kEdgeKey, edge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (edge.superview != holder || holder.subviews.lastObject != edge)
        [holder addSubview:edge positioned:NSWindowAbove relativeTo:nil];
    if (!NSEqualRects(edge.frame, sheet.frame)) edge.frame = sheet.frame;
    edge.layer.cornerRadius = sheet.layer.cornerRadius;
    edge.layer.cornerCurve = sheet.layer.cornerCurve;
    BOOL dark = [[holder.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    edge.layer.borderColor = (dark ? [NSColor colorWithWhite:1 alpha:0.14] : [NSColor colorWithWhite:0 alpha:0.28]).CGColor;
}

// The input's icon and text a little further right, as in Arc.
static void ShiftInputParts(NSView *input) {
    ALAdjustFrame(DirectChild(input, "BoostCommandBar.IconContainerView"), kIconShift, 0, 0, 0);
    ALAdjustFrame(DirectChild(input, "BoostCommandBar.TextContainerView"), kTextShift, 0, -kTextShift, 0);
}

static void InputLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gInputLayout)(self, _cmd);
    @try { if (InsidePanel(self)) ShiftInputParts(self); } @catch (NSException *exception) { ALLog(@"plainCommandBar: %@", exception.reason); }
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
        NSTextView *text = StyleInput(input);
        CGFloat grow = ceil(kInputFont * 1.35) - NSHeight(inputFrame); // room for the larger text
        if (grow < 0 || grow > 12) grow = 0;
        inputFrame.size.height += grow;
        // The line of text starts at the top of the input; its middle goes in
        // the middle of the input area.
        NSFont *font = text.font ?: [NSFont systemFontOfSize:kInputFont];
        CGFloat line = font.ascender - font.descender + font.leading;
        CGFloat top = kInputArea / 2 - (text.textContainerInset.height + line / 2 + 1.5);
        inputFrame.origin.y = MAX(0, round(top * 2) / 2);
        listFrame.origin.y = kInputArea + kListTopPad; // Dia hangs the list from the bottom row; ours starts under the input
        listFrame.size.height = MAX(0, bottom - NSMinY(listFrame));
        if (!self.superview.layer.masksToBounds) return; // nothing would clip the bottom row: leave the bar as Dia has it
        rowFrame.origin.y = bottom; // just below the visible area, which is clipped
        if (!NSEqualRects(row.frame, rowFrame)) row.frame = rowFrame;
        if (!NSEqualRects(list.frame, listFrame)) list.frame = listFrame;
        if (!NSEqualRects(input.frame, inputFrame)) input.frame = inputFrame;
        ShiftInputParts(input);

        // The bar's rounded sheet is our parent; the view around it gets the edge.
        NSView *sheet = self.superview, *holder = sheet.superview;
        if (sheet && holder && sheet.layer.cornerRadius > 0) Decorate(holder, sheet);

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
        BOOL extra = NO;
        for (NSView *up = self.superview; up && !extra; up = up.superview)
            if ([up isKindOfClass:ALClass(kPanelClass)]) { extra = ALCommandBarExtraList && ALCommandBarExtraList(up) > 0; break; }
        divider.hidden = NSHeight(listFrame) < 8 && !extra;
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
}

static CGFloat RowHeight(NSView *self, SEL _cmd, NSTableView *table, NSInteger row) {
    CGFloat height = ((CGFloat (*)(id, SEL, id, NSInteger))gRowHeight)(self, _cmd, table, row);
    return (height > 20 && InsidePanel(self)) ? height + kExtraRow : height;
}

// One suggestion row: the highlight a little narrower with a smaller corner
// radius, the icon and text a little further right.
static void CellLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gCellLayout)(self, _cmd);
    @try {
        if (!InsidePanel(self)) return;
        for (NSView *sub in self.subviews) {
            if ([sub isKindOfClass:NSStackView.class]) {
                NSStackView *stack = (NSStackView *)sub;
                ALAdjustFrame(stack, kIconShift, 0, -kIconShift, 0);
                NSView *icon = stack.arrangedSubviews.firstObject;
                CGFloat gap = kDiaIconGap + kTextShift - kIconShift;
                if (icon && stack.arrangedSubviews.count > 1 && fabs([stack customSpacingAfterView:icon] - gap) > 0.1)
                    [stack setCustomSpacing:gap afterView:icon];
            } else if (sub.class == NSView.class && sub.layer.cornerRadius > 0) {
                // The highlight: recognised by Dia's inset, or by the frame we gave it.
                CGFloat delta = kArcRowInset - kDiaRowInset;
                if (fabs(NSMinX(sub.frame) - kDiaRowInset) < 0.5) ALAdjustFrame(sub, delta, 0, -2 * delta, 0);
                if (sub.layer.cornerRadius != kRowRadius && sub.layer.cornerRadius <= 10) sub.layer.cornerRadius = kRowRadius;
            }
        }
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
}

// A copy of `text` with every 13 point font made 14 point, or nil if it has none.
static NSAttributedString *Enlarged(NSAttributedString *text) {
    if (!text.length) return nil;
    NSMutableAttributedString *out = nil;
    NSRange range = NSMakeRange(0, 0);
    for (NSUInteger at = 0; at < text.length; at = NSMaxRange(range)) {
        NSFont *font = [text attribute:NSFontAttributeName atIndex:at effectiveRange:&range];
        if (![font isKindOfClass:NSFont.class] || fabs(font.pointSize - kDiaRowFont) > 0.01) continue;
        NSFont *bigger = [NSFont fontWithDescriptor:font.fontDescriptor size:kArcRowFont];
        if (!bigger) continue;
        if (!out) out = [text mutableCopy];
        [out addAttribute:NSFontAttributeName value:bigger range:range];
    }
    return out;
}

// The row's title and detail text, enlarged before Dia measures and places them.
static void TitleLayout(NSView *self, SEL _cmd) {
    @try {
        if (InsidePanel(self)) {
            for (NSView *sub in self.subviews) {
                if (![sub isKindOfClass:NSTextField.class]) continue;
                NSTextField *label = (NSTextField *)sub;
                NSAttributedString *bigger = Enlarged(label.attributedStringValue);
                if (bigger) label.attributedStringValue = bigger;
                if (label.font && fabs(label.font.pointSize - kDiaRowFont) < 0.01) {
                    NSFont *font = [NSFont fontWithDescriptor:label.font.fontDescriptor size:kArcRowFont];
                    if (font) label.font = font;
                }
            }
        }
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
    ((void (*)(id, SEL))gTitleLayout)(self, _cmd);
    @try {
        // Dia leaves the title one point taller than the detail next to it; line their tops up.
        if (!InsidePanel(self)) return;
        CGFloat top = CGFLOAT_MAX, bottom = 0;
        for (NSView *sub in self.subviews) {
            if (![sub isKindOfClass:NSTextField.class] || sub.hidden) continue;
            top = MIN(top, NSMinY(sub.frame));
            bottom = MAX(bottom, NSMaxY(sub.frame));
        }
        if (bottom - top < 10 || bottom - top > 24) return;
        for (NSView *sub in self.subviews) {
            if (![sub isKindOfClass:NSTextField.class] || sub.hidden) continue;
            NSRect frame = sub.frame;
            if (fabs(NSMinY(frame) - top) < 0.01 && fabs(NSMaxY(frame) - bottom) < 0.01) continue;
            if (fabs(NSMinY(frame) - top) > 2 || fabs(NSMaxY(frame) - bottom) > 2) continue; // not on the same line
            frame.origin.y = top;
            frame.size.height = bottom - top;
            sub.frame = frame;
        }
    } @catch (NSException *exception) {
        ALLog(@"plainCommandBar: %@", exception.reason);
    }
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", "setFrame:", "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"},
    {"BoostCommandBar.RootView", "layout", "v16@0:8"},
    {"BoostCommandBar.ToolbarView", NULL, NULL},
    {"BoostCommandBar.SuggestionsView", "tableView:heightOfRow:", "d32@0:8@16q24"},
    {"BoostCommandBar.InputContainerView", "layout", "v16@0:8"},
    {"BoostCommandBar.SuggestionTableViewCell", "layout", "v16@0:8"},
    {"BoostCommandBar.SuggestionTitleView", "layout", "v16@0:8"},
};

static BOOL Install(void) {
    return ALHook(ALClass("BoostCommandBar.SuggestionsView"), @selector(tableView:heightOfRow:), (IMP)RowHeight, &gRowHeight) &&
           ALHook(ALClass("BoostCommandBar.SuggestionTableViewCell"), @selector(layout), (IMP)CellLayout, &gCellLayout) &&
           ALHook(ALClass("BoostCommandBar.SuggestionTitleView"), @selector(layout), (IMP)TitleLayout, &gTitleLayout) &&
           ALHook(ALClass("BoostCommandBar.InputContainerView"), @selector(layout), (IMP)InputLayout, &gInputLayout) &&
           ALHook(ALClass("BoostCommandBar.RootView"), @selector(layout), (IMP)BarLayout, &gBarLayout) &&
           ALHook(ALClass(kPanelClass), @selector(setFrame:), (IMP)SetFrame, &gSetFrame);
}

AL_TWEAK(plainCommandBar, "Arc-style command bar", "The floating command bar is shaped like Arc's: a large text field and suggestions only.", kNeeds, Install)
