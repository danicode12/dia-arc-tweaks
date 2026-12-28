// Sidebar sections: the tab list's section labels look like Arc's.
//  - The first label in the list ("Pinned" when tabs are pinned as rows, else
//    "Recents") gets a small icon at the left with its text beside it, and
//    reads as the profile's name ("Work", say), like Arc's Space name.
//  - Every label further down (the "Recents" label under pinned tabs) becomes
//    Arc's hairline divider between pinned tabs and today's tabs: the text is
//    faded out and a thin line is drawn in its place. Clicking there still
//    folds the section, as in Dia.
//
// Pinning a tab as a row is Dia's own feature: right-click a tab, hold
// Option, "Pin as Tab".
//
// How: after Dia lays out a section label, its text field is moved (first
// label) or faded (later labels), and a view of our own is placed: an icon or
// a line. Which label is first is told from its position in the list, not
// from its text.
//
// Adds: an icon view, a line view and a text label of our own per section
// label.
// Touches: the frame and transparency of the label's text field and of the
// small arrow Dia shows beside it. Reads the label's colour, font and text
// (to place the arrow), and the profile's name from the title Dia gives the
// profile menu inside its Window menu. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const CGFloat kIconLeft = 15, kIconSize = 16, kTextShift = 24; // icon where row icons are, text where row titles are
static const CGFloat kLineInset = 15, kLineHeight = 1, kFirstLabelMaxY = 20;

static IMP gHeaderLayout, gHeaderUpdate;
static char kIconKey, kLineKey, kNameKey, kFadedKey, kRecheckKey;

// A view of ours that never takes clicks.
@interface ALSectionDecoration : NSImageView
@end
@implementation ALSectionDecoration
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

// Our own text for the first label. Never takes clicks.
@interface ALSectionName : NSTextField
@end
@implementation ALSectionName
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static BOOL InSidebarList(NSView *view) {
    Class listClass = ALClass("TabList.TabListView");
    for (NSView *up = view.superview; up && listClass; up = up.superview) if ([up isKindOfClass:listClass]) return YES;
    return NO;
}

static void SetFaded(NSView *view, BOOL faded) {
    BOOL was = [objc_getAssociatedObject(view, &kFadedKey) boolValue];
    if (faded && view.alphaValue != 0) view.alphaValue = 0;
    if (!faded && was) { view.alphaValue = 1; view.superview.needsDisplay = YES; } // Dia then sets its own value again
    if (faded != was) objc_setAssociatedObject(view, &kFadedKey, @(faded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The current profile's name: the title of the submenu in Dia's Window menu
// that holds "New Profile…". nil if there is no such menu.
static NSTimeInterval gAskedProfile;

static NSString *ProfileName(void) {
    // Looked up at most every few seconds: Dia fills that menu in when it is
    // brought up to date, which is too much to ask for on every layout.
    static NSString *name;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (gAskedProfile && now - gAskedProfile < 5) return name;
    gAskedProfile = now;
    name = nil;
    NSMenu *menu = [NSApp.mainMenu itemWithTitle:@"Window"].submenu;
    [menu update];
    for (NSMenuItem *item in menu.itemArray) {
        if (!item.submenu || !item.title.length || item.title.length > 40) continue;
        for (NSMenuItem *inner in item.submenu.itemArray)
            if ([inner.title isEqualToString:@"New Profile…"]) { name = [item.title copy]; return name; }
    }
    return nil;
}

static void Arrange(NSView *header) {
    if (!InSidebarList(header)) return;
    if (header.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft) return;
    // The label's text and the small arrow Dia shows beside it on hover.
    NSTextField *label = nil;
    NSImageView *arrow = nil;
    for (NSView *sub in header.subviews) {
        if (!label && sub.class == NSTextField.class) label = (NSTextField *)sub;
        else if (!arrow && sub.class == NSImageView.class) arrow = (NSImageView *)sub;
    }
    if (!label) return;
    // The first label sits at the top of the list's own coordinates, however far the list is scrolled.
    BOOL first = header.superview.isFlipped ? NSMinY(header.frame) < kFirstLabelMaxY
                                             : NSMaxY(header.frame) > NSHeight(header.superview.bounds) - kFirstLabelMaxY;

    ALSectionDecoration *icon = objc_getAssociatedObject(header, &kIconKey);
    ALSectionDecoration *line = objc_getAssociatedObject(header, &kLineKey);
    if (!icon) {
        icon = [[ALSectionDecoration alloc] initWithFrame:NSZeroRect];
        icon.imageScaling = NSImageScaleNone;
        NSImage *image = [NSImage imageWithSystemSymbolName:@"square.stack.3d.up.fill" accessibilityDescription:nil];
        icon.image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium]];
        objc_setAssociatedObject(header, &kIconKey, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        line = [[ALSectionDecoration alloc] initWithFrame:NSZeroRect];
        line.wantsLayer = YES;
        objc_setAssociatedObject(header, &kLineKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (icon.superview != header) [header addSubview:icon];
    if (line.superview != header) [header addSubview:line];
    icon.hidden = !first;
    line.hidden = first;

    // Arc named the first label after the Space; ours shows the profile's
    // name in a label of our own over Dia's, which is faded (Dia sets its own
    // text again whenever it likes). Without a profile name, Dia's text shows.
    NSString *profile = first ? ProfileName() : nil;
    // Just after launch Dia's menu still carries a stand-in title; each first
    // label is arranged once more a few seconds after it first appears.
    if (first && !objc_getAssociatedObject(header, &kRecheckKey)) {
        objc_setAssociatedObject(header, &kRecheckKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak NSView *weak = header;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            gAskedProfile = 0;
            weak.needsLayout = YES;
        });
    }
    ALSectionName *name = objc_getAssociatedObject(header, &kNameKey);
    if (profile && !name) {
        name = [ALSectionName labelWithString:@""];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        objc_setAssociatedObject(header, &kNameKey, name, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (name && name.superview != header) [header addSubview:name];
    name.hidden = !profile;

    // Dia's text and arrow: beside the icon for the first label, faded for the others.
    ALAdjustFrame(label, first ? kTextShift : 0, 0, first ? -kTextShift : 0, 0);
    SetFaded(label, !first || profile != nil);
    NSColor *colour = label.textColor ?: NSColor.secondaryLabelColor;
    if (profile) {
        if (![name.stringValue isEqualToString:profile]) name.stringValue = profile;
        if (label.font && ![name.font isEqual:label.font]) name.font = label.font;
        name.textColor = colour;
        if (!NSEqualRects(name.frame, label.frame)) name.frame = label.frame;
    }
    if (arrow) {
        // Dia puts the arrow after its own text; it goes after ours.
        CGFloat shift = first ? kTextShift : 0;
        if (profile && label.font) {
            NSDictionary *attributes = @{NSFontAttributeName: label.font};
            shift += [profile sizeWithAttributes:attributes].width - [label.stringValue sizeWithAttributes:attributes].width;
        }
        ALMoveFrame(arrow, round(shift), 0);
        SetFaded(arrow, !first);
    }

    if (first) {
        NSRect text = ALDiaFrame(label);
        NSRect frame = NSMakeRect(kIconLeft, round(NSMidY(text) - kIconSize / 2), kIconSize, kIconSize);
        if (!NSEqualRects(icon.frame, frame)) icon.frame = frame;
        icon.contentTintColor = colour;
    } else {
        NSRect frame = NSMakeRect(kLineInset, round(NSMidY(header.bounds) - kLineHeight / 2),
                                  MAX(0, NSWidth(header.bounds) - 2 * kLineInset), kLineHeight);
        if (!NSEqualRects(line.frame, frame)) line.frame = frame;
        line.layer.backgroundColor = [colour colorWithAlphaComponent:0.16].CGColor;
    }
}

static void HeaderLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gHeaderLayout)(self, _cmd);
    @try { Arrange(self); } @catch (NSException *exception) { ALLog(@"sidebarSections: %@", exception.reason); }
}

// Dia sets the label's transparency and colour again when it redraws (on hover, say).
static void HeaderUpdate(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gHeaderUpdate)(self, _cmd);
    @try { Arrange(self); } @catch (NSException *exception) { ALLog(@"sidebarSections: %@", exception.reason); }
}

static const ALRequirement kNeeds[] = {
    {"TabList.TabListSectionHeaderView", "layout", "v16@0:8"},
    {"TabList.TabListSectionHeaderView", "updateLayer", "v16@0:8"},
    {"TabList.TabListView", NULL, NULL},
};

static BOOL Install(void) {
    Class header = ALClass("TabList.TabListSectionHeaderView");
    return ALHook(header, @selector(layout), (IMP)HeaderLayout, &gHeaderLayout) &&
           ALHook(header, @selector(updateLayer), (IMP)HeaderUpdate, &gHeaderUpdate);
}

AL_TWEAK(sidebarSections, "Sidebar sections", "Section labels like Arc's: an icon beside the first, a hairline in place of the others.", kNeeds, Install)
