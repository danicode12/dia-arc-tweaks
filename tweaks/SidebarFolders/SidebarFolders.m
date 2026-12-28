// Sidebar folders: Dia's tab groups look like Arc's folders.
//  - A folder icon in place of the first tab's icon.
//  - The group's name in 14 point semibold text, starting where tab titles do.
//  - No tinted card around the group: its tabs are simply indented under it.
// Groups are Dia's own feature (right-click a tab, "New Group with Tab");
// folding, renaming and dragging are untouched.
//
// How: after Dia lays out a group's cell, the card behind it and the small
// icon in its header are faded out, an icon view of our own is put where the
// icon was, and the name's font and frame are adjusted (only a name that
// still has Dia's 13 point font, or the frame we gave it).
//
// Adds: one icon view of our own per group.
// Touches: transparency of the group's card and header icon; font and frame
// of its name; position of the small arrow after the name.
// Reads: the group's name, only to measure how wide it is in the bigger
// font. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const CGFloat kDiaNameSize = 13, kArcNameSize = 14, kNameShift = 3, kIcon = 16;

static IMP gGroupLayout, gGroupUpdate;
static char kIconKey, kNameKey;

@interface ALFolderIcon : NSImageView
@end
@implementation ALFolderIcon
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static BOOL Near(CGFloat a, CGFloat b) { return fabs(a - b) < 0.5; }

static void Arrange(NSView *group) {
    Class listClass = ALClass("TabList.TabListView"), labelClass = ALClass("ARCUI.FeatheredTruncatingLabel");
    if (!listClass || !labelClass) return;
    BOOL inSidebar = NO;
    for (NSView *up = group.superview; up && !inSidebar; up = up.superview) inSidebar = [up isKindOfClass:listClass];
    if (!inSidebar) return;
    if (group.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft) return;

    // The group's parts: the card behind it, and the header row holding icon, name and arrow.
    NSView *card = nil, *header = nil;
    for (NSView *sub in group.subviews) {
        if (!card && [NSStringFromClass(sub.class) hasSuffix:@"ContainerBackgroundView"]) card = sub;
        else if (!header && ALFindSubview(sub, labelClass)) header = sub;
    }
    if (!card || !header) return;
    NSTextField *name = nil;
    NSView *iconHolder = nil, *arrow = nil;
    for (NSView *sub in header.subviews) {
        if (!name && [sub isKindOfClass:labelClass] && [sub isKindOfClass:NSTextField.class]) name = (NSTextField *)sub;
        else if (!iconHolder && Near(NSWidth(sub.frame), kIcon) && Near(NSHeight(sub.frame), kIcon) && ![sub isKindOfClass:ALFolderIcon.class]) iconHolder = sub;
        else if (!arrow && sub.class == NSImageView.class && NSWidth(sub.frame) < kIcon) arrow = sub;
    }
    if (!name || !iconHolder || !name.font) return;

    // Card and Dia's icon: faded, never removed. Dia may set them again; so does every pass here.
    if (card.alphaValue != 0) card.alphaValue = 0;
    if (iconHolder.alphaValue != 0) iconHolder.alphaValue = 0;
    ALFolderIcon *icon = objc_getAssociatedObject(group, &kIconKey);
    if (!icon) {
        icon = [[ALFolderIcon alloc] initWithFrame:NSZeroRect];
        icon.imageScaling = NSImageScaleNone;
        NSImage *image = [NSImage imageWithSystemSymbolName:@"folder.fill" accessibilityDescription:nil];
        icon.image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium]];
        objc_setAssociatedObject(group, &kIconKey, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (icon.superview != header) [header addSubview:icon];
    if (!NSEqualRects(icon.frame, iconHolder.frame)) icon.frame = iconHolder.frame;
    icon.contentTintColor = name.textColor ?: NSColor.labelColor;

    // The name: bigger, bolder, a little further right.
    if (Near(name.font.pointSize, kDiaNameSize)) name.font = [NSFont systemFontOfSize:kArcNameSize weight:NSFontWeightSemibold];
    else if (!Near(name.font.pointSize, kArcNameSize)) return;
    NSRect frame = name.frame;
    NSValue *ours = objc_getAssociatedObject(name, &kNameKey);
    if (!(ours && NSEqualRects(ours.rectValue, frame))) {
        // Dia has just placed it for its own font.
        CGFloat fits = ceil([name.stringValue sizeWithAttributes:@{NSFontAttributeName: name.font}].width) + 6;
        CGFloat room = NSWidth(header.bounds) - 40 - (NSMinX(frame) + kNameShift); // short of the arrow and the close button
        CGFloat need = ceil(name.font.ascender - name.font.descender + name.font.leading);
        CGFloat grow = MAX(0, need - NSHeight(frame));
        frame.origin.x += kNameShift;
        frame.size.width = MAX(0, MIN(room, MAX(NSWidth(frame) - kNameShift, fits)));
        frame.origin.y -= floor(grow / 2);
        frame.size.height += grow;
        name.frame = frame;
        objc_setAssociatedObject(name, &kNameKey, [NSValue valueWithRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The small arrow follows the end of the name, as Dia has it.
    if (arrow) {
        NSRect theirs = ALDiaFrame(arrow);
        ALMoveFrame(arrow, NSMaxX(name.frame) - 2 - NSMinX(theirs), 0);
    }
}

static void GroupLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gGroupLayout)(self, _cmd);
    @try { Arrange(self); } @catch (NSException *exception) { ALLog(@"sidebarFolders: %@", exception.reason); }
}

static void GroupUpdate(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gGroupUpdate)(self, _cmd);
    @try { Arrange(self); } @catch (NSException *exception) { ALLog(@"sidebarFolders: %@", exception.reason); }
}

static const ALRequirement kNeeds[] = {
    {"TabUI.TabGroupCellView", "layout", "v16@0:8"},
    {"TabUI.TabGroupCellView", "updateLayer", "v16@0:8"},
    {"ARCUI.FeatheredTruncatingLabel", NULL, NULL},
    {"TabList.TabListView", NULL, NULL},
};

static BOOL Install(void) {
    Class group = ALClass("TabUI.TabGroupCellView");
    return ALHook(group, @selector(layout), (IMP)GroupLayout, &gGroupLayout) &&
           ALHook(group, @selector(updateLayer), (IMP)GroupUpdate, &gGroupUpdate);
}

AL_TWEAK(sidebarFolders, "Sidebar folders", "Dia's tab groups look like Arc's folders: a folder icon, a bold name, no card.", kNeeds, Install)
