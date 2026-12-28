// Switch to Tab: the floating command bar knows about tabs that are already
// open, as Arc's did.
//  - A suggestion whose title is the title of an open tab shows "Switch to
//    Tab" with an arrow at its right. Choosing it (Return, or a click) goes to
//    that tab instead of loading the page again.
//  - While the bar is empty (after ⌘T), it lists up to five open tabs, each
//    with "Switch to Tab". Up and Down move through them; Return or a click
//    goes to the tab; typing brings back Dia's suggestions.
// The list needs the Arc-style command bar (plainCommandBar), which sizes the
// bar; "Switch to Tab" on suggestions works without it. The tabs must be in
// the sidebar (not the horizontal strip); otherwise the bar is as Dia has it.
//
// How: the open tabs are the rows of the sidebar's tab list, asked through
// AppKit's accessibility interface (title, whether it is the current tab,
// and "press"). Going to a tab is that row's own press action, after the bar
// is closed the way Escape closes it. Nothing is loaded and no tab is made.
//
// Known limits: tabs are matched by title only, so a suggestion with the same
// title as an open tab but another address also offers the switch; a tab
// scrolled far out of the sidebar's view may not be listed.
//
// Adds: a list view of our own inside the bar; a small label-and-arrow view
// in suggestion rows.
// Touches: the right-hand inset of a suggestion row that offers the switch.
// Takes over, in the floating bar only: Return on a row that offers the
// switch; Up, Down and Return while our list shows; a plain click on a
// suggestion row that offers the switch. Everything else goes to Dia.
// Reads: the titles and icons of the tabs shown in the sidebar, and the title
// of each suggestion row, to compare the two and to show the list. Our list
// forgets its rows when the bar closes; a suggestion row remembers the one
// title it matched until Dia reuses it. Nothing is logged or sent. No network.
#import "ArcLook.h"
#import <objc/runtime.h>
#import <objc/message.h>

static const char *kPanelClass = "_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView";
static const char *kTabListClass = "_TtCC7TabList11TabListView14CollectionView";

// Arc's row: 50 point pitch, a 46 point highlight inset 10 with radius 6.5, icon centred 32 from the bar's
// left edge, text from 52, the arrow tile 24 square ending 19.5 from the right edge.
static const CGFloat kRowPitch = 50, kRowHeight = 46, kRowInset = 10, kRowRadius = 6.5, kIconBox = 28, kIconLeft = 18;
static const CGFloat kTextLeft = 50, kTile = 24, kTileRight = 19.5, kBadgeGap = 8, kFont = 14;
static const NSInteger kMaxTabs = 5;

static IMP gBarLayout, gTextChanged, gDoCommand, gCellLayout, gCellMouseDown;
static char kListKey, kBadgeKey, kTabKey, kInsetKey;

#pragma mark - Finding things

static NSView *PanelOf(NSView *view) {
    Class panelClass = ALClass(kPanelClass);
    for (NSView *up = view; up && panelClass; up = up.superview) if ([up isKindOfClass:panelClass]) return up;
    return nil;
}

static NSView *Find(NSView *root, const char *className) {
    Class cls = ALClass(className);
    return (root && cls) ? ALFindSubview(root, cls) : nil;
}

static NSTextView *TextViewIn(NSView *container) {
    NSView *found = container ? ALFindSubview(container, NSTextView.class) : nil;
    return [found isKindOfClass:NSTextView.class] ? (NSTextView *)found : nil;
}

// The sidebar's rows for open tabs in this window, in the sidebar's order.
// Asked once per turn of the run loop and per window: every suggestion row
// asks during one layout pass.
static NSArray<NSView *> *AskOpenTabs(NSWindow *window);
static NSArray<NSView *> *gTabs;
static __weak NSWindow *gTabsWindow;

static NSArray<NSView *> *OpenTabs(NSWindow *window) {
    if (!window) return @[];
    if (gTabs && gTabsWindow == window) return gTabs;
    BOOL scheduled = gTabs != nil;
    gTabs = AskOpenTabs(window);
    gTabsWindow = window;
    if (!scheduled) dispatch_async(dispatch_get_main_queue(), ^{ gTabs = nil; });
    return gTabs;
}

static NSArray<NSView *> *AskOpenTabs(NSWindow *window) {
    NSView *root = window.contentView.superview ?: window.contentView;
    NSView *list = Find(root, kTabListClass);
    Class tabClass = ALClass("TabUI.TabView");
    if (!list || !tabClass) return @[];
    NSMutableArray<NSView *> *tabs = [NSMutableArray array];
    for (id child in list.accessibilityChildren) {
        if (![child isKindOfClass:tabClass] || ![(NSView *)child window]) continue;
        NSString *title = [child accessibilityTitle];
        if ([title isKindOfClass:NSString.class] && title.length) [tabs addObject:child];
    }
    return tabs;
}

static BOOL IsCurrentTab(NSView *tab) {
    id value = tab.accessibilityValue;
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

// The tab's icon as its row shows it: a 16 point image view.
static NSImage *IconOf(NSView *tab, int depth) {
    for (NSView *sub in tab.subviews) {
        if (sub.hidden) continue; // nor anything inside a hidden view (a close button, say)
        if ([sub isKindOfClass:NSImageView.class] && fabs(NSWidth(sub.frame) - 16) < 1 && fabs(NSHeight(sub.frame) - 16) < 1) {
            NSImage *image = ((NSImageView *)sub).image;
            if (image) return image;
        }
        if (depth > 0) {
            NSImage *deeper = IconOf(sub, depth - 1);
            if (deeper) return deeper;
        }
    }
    return nil;
}

#pragma mark - Going to a tab

// A tab row and the title it had when it was offered. Rows are reused as the
// sidebar scrolls, so the title is checked again before the row is pressed.
@interface ALTabTarget : NSObject
@property (nonatomic, weak) NSView *tab;
@property (nonatomic, copy) NSString *title;
@end
@implementation ALTabTarget
@end

static ALTabTarget *TargetFor(NSView *tab) {
    ALTabTarget *target = [ALTabTarget new];
    target.tab = tab;
    target.title = tab.accessibilityTitle;
    return target;
}

// Whether the row is still there and still the tab it was when offered.
static BOOL Usable(ALTabTarget *target) {
    NSView *tab = target.tab;
    return tab && tab.window && target.title.length && [tab.accessibilityTitle isEqualToString:target.title];
}

// Closes the bar the way Escape does, then presses the tab's row. NO, having
// done nothing, if the row is not usable.
static BOOL SwitchTo(ALTabTarget *target, NSView *panel) {
    if (!Usable(target)) return NO;
    NSView *container = Find(panel, "BoostCommandBar.TextContainerView");
    NSTextView *text = TextViewIn(container);
    SEL command = @selector(textView:doCommandBySelector:);
    if (container && text && [container respondsToSelector:command])
        ((BOOL (*)(id, SEL, id, SEL))objc_msgSend)(container, command, text, @selector(cancelOperation:));
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (Usable(target) && ![target.tab accessibilityPerformPress]) ALLog(@"commandBarOpenTabs: the tab did not take the press");
        } @catch (NSException *exception) {
            ALLog(@"commandBarOpenTabs: %@", exception.reason);
        }
    });
    return YES;
}

#pragma mark - "Switch to Tab" badge

// The label and arrow tile at the right of a row. Never takes clicks: the row does.
@interface ALSwitchBadge : NSView
@property (nonatomic) NSTextField *label;
@property (nonatomic) NSView *tile;
@property (nonatomic) NSImageView *arrow;
@property (nonatomic) BOOL strong;
@end

@implementation ALSwitchBadge

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _label = [NSTextField labelWithString:@"Switch to Tab"];
        _label.font = [NSFont systemFontOfSize:kFont weight:NSFontWeightMedium];
        [self addSubview:_label];
        _tile = [[NSView alloc] initWithFrame:NSZeroRect];
        _tile.wantsLayer = YES;
        _tile.layer.cornerRadius = 6;
        [self addSubview:_tile];
        NSImage *image = [NSImage imageWithSystemSymbolName:@"arrow.right" accessibilityDescription:nil];
        image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold]];
        _arrow = [NSImageView imageViewWithImage:image ?: [NSImage new]];
        _arrow.imageScaling = NSImageScaleNone;
        [_tile addSubview:_arrow];
        [_label sizeToFit];
        NSSize text = _label.frame.size;
        self.frame = NSMakeRect(0, 0, ceil(text.width) + kBadgeGap + kTile, kTile);
        _label.frame = NSMakeRect(0, round((kTile - text.height) / 2), ceil(text.width), text.height);
        _tile.frame = NSMakeRect(ceil(text.width) + kBadgeGap, 0, kTile, kTile);
        _arrow.frame = _tile.bounds;
    }
    return self;
}

- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)setStrong:(BOOL)strong { if (_strong != strong) { _strong = strong; self.needsDisplay = YES; } }

- (void)updateLayer {
    self.label.textColor = self.strong ? NSColor.labelColor : NSColor.tertiaryLabelColor;
    self.arrow.contentTintColor = self.strong ? NSColor.labelColor : NSColor.secondaryLabelColor;
    self.tile.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:self.strong ? 0.16 : 0.08].CGColor;
}

@end

#pragma mark - The list of open tabs in an empty bar

@interface ALTabRow : NSView
@property (nonatomic) ALTabTarget *target;
@property (nonatomic) NSView *highlight;
@property (nonatomic) NSImageView *icon;
@property (nonatomic) NSTextField *title;
@property (nonatomic) ALSwitchBadge *badge;
@property (nonatomic) BOOL chosen;
@end

@interface ALTabList : NSView
@property (nonatomic) NSArray<ALTabRow *> *rows;
@property (nonatomic) NSInteger chosen;
- (void)showTabs:(NSArray<NSView *> *)tabs;
- (void)choose:(NSInteger)index;
- (void)hover:(ALTabRow *)row;
@end

@implementation ALTabRow

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _highlight = [[NSView alloc] initWithFrame:NSZeroRect];
        _highlight.wantsLayer = YES;
        _highlight.layer.cornerRadius = kRowRadius;
        [self addSubview:_highlight];
        _icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        _icon.wantsLayer = YES;
        _icon.layer.cornerRadius = 4;
        _icon.layer.masksToBounds = YES;
        [self addSubview:_icon];
        _title = [NSTextField labelWithString:@""];
        _title.font = [NSFont systemFontOfSize:kFont weight:NSFontWeightMedium];
        _title.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_title];
        _badge = [[ALSwitchBadge alloc] initWithFrame:NSZeroRect];
        [self addSubview:_badge];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                           options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                             owner:self userInfo:nil]];
        self.accessibilityElement = YES;
        self.accessibilityRole = NSAccessibilityButtonRole;
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }

- (void)layout {
    [super layout];
    CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    self.highlight.frame = NSMakeRect(kRowInset, round((height - kRowHeight) / 2), MAX(0, width - 2 * kRowInset), kRowHeight);
    self.icon.frame = NSMakeRect(kIconLeft + (kIconBox - 16) / 2, round((height - 16) / 2), 16, 16);
    NSRect badge = self.badge.frame;
    badge.origin = NSMakePoint(width - kTileRight - NSWidth(badge), round((height - NSHeight(badge)) / 2));
    self.badge.frame = badge;
    CGFloat textHeight = ceil(self.title.intrinsicContentSize.height);
    self.title.frame = NSMakeRect(kTextLeft, round((height - textHeight) / 2), MAX(0, NSMinX(badge) - 12 - kTextLeft), textHeight);
}

- (void)updateLayer {
    self.highlight.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:self.chosen ? 0.14 : 0].CGColor;
    self.title.textColor = NSColor.labelColor;
    self.badge.strong = self.chosen;
}

- (void)setChosen:(BOOL)chosen { if (_chosen != chosen) { _chosen = chosen; self.needsDisplay = YES; } }

- (void)mouseEntered:(NSEvent *)event { [(ALTabList *)self.superview hover:self]; }
- (void)mouseMoved:(NSEvent *)event { [(ALTabList *)self.superview hover:self]; }
- (void)mouseDown:(NSEvent *)event { [(ALTabList *)self.superview hover:self]; }

- (void)mouseUp:(NSEvent *)event {
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self accessibilityPerformPress];
}

- (BOOL)accessibilityPerformPress {
    @try {
        NSView *panel = PanelOf(self);
        return panel && self.target && SwitchTo(self.target, panel);
    } @catch (NSException *exception) {
        ALLog(@"commandBarOpenTabs: %@", exception.reason);
        return NO;
    }
}

@end

@implementation ALTabList

- (BOOL)isFlipped { return YES; }

// The bar has closed: forget the tabs.
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) return;
    for (ALTabRow *row in self.rows) [row removeFromSuperview];
    self.rows = @[];
    self.chosen = -1;
}

- (void)showTabs:(NSArray<NSView *> *)tabs {
    // Same tabs as before: keep the rows and the choice.
    if (tabs.count == self.rows.count) {
        BOOL same = YES;
        for (NSUInteger i = 0; i < tabs.count && same; i++)
            same = self.rows[i].target.tab == tabs[i] && [self.rows[i].target.title isEqualToString:tabs[i].accessibilityTitle];
        if (same) return;
    }
    for (ALTabRow *row in self.rows) [row removeFromSuperview];
    NSMutableArray<ALTabRow *> *rows = [NSMutableArray array];
    for (NSView *tab in tabs) {
        ALTabRow *row = [[ALTabRow alloc] initWithFrame:NSZeroRect];
        row.target = TargetFor(tab);
        row.title.stringValue = row.target.title ?: @"";
        row.icon.image = IconOf(tab, 6);
        row.accessibilityLabel = [NSString stringWithFormat:@"Switch to Tab: %@", row.target.title ?: @""];
        [self addSubview:row];
        [rows addObject:row];
    }
    self.rows = rows;
    self.chosen = rows.count ? 0 : -1; // Arc starts on the first row
    for (NSUInteger i = 0; i < rows.count; i++) rows[i].chosen = (NSInteger)i == self.chosen;
    self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    for (NSUInteger i = 0; i < self.rows.count; i++)
        self.rows[i].frame = NSMakeRect(0, i * kRowPitch, NSWidth(self.bounds), kRowPitch);
}

- (void)choose:(NSInteger)index {
    if (!self.rows.count) return;
    index = MAX(0, MIN((NSInteger)self.rows.count - 1, index));
    self.chosen = index;
    for (NSUInteger i = 0; i < self.rows.count; i++) self.rows[i].chosen = (NSInteger)i == index;
}

- (void)hover:(ALTabRow *)row {
    NSUInteger index = [self.rows indexOfObject:row];
    if (index != NSNotFound) [self choose:(NSInteger)index];
}

@end

static ALTabList *ListIn(NSView *panel) {
    return panel ? objc_getAssociatedObject(panel, &kListKey) : nil;
}

static CGFloat ExtraList(NSView *panel) {
    ALTabList *list = ListIn(panel);
    return (list && !list.hidden && list.superview) ? list.rows.count * kRowPitch : 0;
}

// Shows the list while the input is empty and Dia has no suggestions of its
// own; hides it otherwise. Asks the bar to size itself again when that changes.
static void UpdateList(NSView *panel) {
    if (!panel || !ALTweakInstalled("plainCommandBar")) return;
    NSView *row = Find(panel, "BoostCommandBar.ToolbarView");
    NSView *content = row.superview;
    NSView *suggestions = content ? Find(content, "BoostCommandBar.SuggestionsView") : nil;
    NSTextView *text = TextViewIn(Find(panel, "BoostCommandBar.TextContainerView"));
    if (!content || !content.isFlipped || !suggestions || !text) return;
    NSTableView *table = (NSTableView *)ALFindSubview(suggestions, NSTableView.class);
    BOOL empty = text.string.length == 0 && !text.hasMarkedText && [table isKindOfClass:NSTableView.class] && table.numberOfRows == 0;

    ALTabList *list = ListIn(panel);
    CGFloat before = ExtraList(panel);
    if (empty) {
        NSMutableArray<NSView *> *tabs = [NSMutableArray array];
        for (NSView *tab in OpenTabs(panel.window)) {
            if (IsCurrentTab(tab)) continue;
            [tabs addObject:tab];
            if ((NSInteger)tabs.count == kMaxTabs) break;
        }
        if (tabs.count && !list) {
            list = [[ALTabList alloc] initWithFrame:NSZeroRect];
            objc_setAssociatedObject(panel, &kListKey, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (list) {
            [list showTabs:tabs];
            if (list.superview != content) [content addSubview:list];
            list.hidden = tabs.count == 0;
            NSRect frame = NSMakeRect(0, ALCommandBarListTop, NSWidth(content.bounds), tabs.count * kRowPitch);
            if (!NSEqualRects(list.frame, frame)) list.frame = frame;
        }
    } else if (list && !list.hidden) {
        list.hidden = YES;
    }
    if (fabs(ExtraList(panel) - before) > 0.5) panel.frame = panel.frame; // the bar works its height out again
}

#pragma mark - Suggestion rows

static NSString *TitleOfCell(NSView *cell) {
    NSView *titles = Find(cell, "BoostCommandBar.SuggestionTitleView");
    for (NSView *sub in titles.subviews)
        if ([sub isKindOfClass:NSTextField.class] && !sub.hidden) return ((NSTextField *)sub).stringValue;
    return nil;
}

// Shows or hides "Switch to Tab" on one of Dia's suggestion rows.
static void MarkCell(NSView *cell) {
    NSView *panel = PanelOf(cell);
    if (!panel) return;
    ALTabTarget *target = nil;
    NSString *title = TitleOfCell(cell);
    if (title.length) {
        for (NSView *tab in OpenTabs(cell.window)) {
            if (IsCurrentTab(tab) || ![tab.accessibilityTitle isEqualToString:title]) continue;
            target = TargetFor(tab);
            break;
        }
    }
    objc_setAssociatedObject(cell, &kTabKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    ALSwitchBadge *badge = objc_getAssociatedObject(cell, &kBadgeKey);
    if (target && !badge) {
        badge = [[ALSwitchBadge alloc] initWithFrame:NSZeroRect];
        objc_setAssociatedObject(cell, &kBadgeKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (badge && badge.superview != cell && target) [cell addSubview:badge];
    badge.hidden = !target;
    // The row's own contents stop short of the badge.
    NSStackView *stack = nil;
    for (NSView *sub in cell.subviews) if ([sub isKindOfClass:NSStackView.class]) { stack = (NSStackView *)sub; break; }
    // Dia's right-hand inset and ours, remembered while ours is in place.
    NSArray<NSNumber *> *insets = objc_getAssociatedObject(cell, &kInsetKey);
    if (target) {
        NSRect frame = badge.frame;
        CGFloat y = (NSHeight(cell.bounds) - NSHeight(frame)) / 2;
        frame.origin = NSMakePoint(NSWidth(cell.bounds) - kTileRight - NSWidth(frame), round(y));
        if (!NSEqualRects(badge.frame, frame)) badge.frame = frame;
        badge.strong = cell.superview && [cell.superview isKindOfClass:NSTableRowView.class] && ((NSTableRowView *)cell.superview).selected;
        if (stack) {
            NSEdgeInsets now = stack.edgeInsets;
            // Anything other than the value we set is Dia's (first time, or set again on reuse).
            if (insets.count != 2 || fabs(now.right - insets[1].doubleValue) > 0.01) {
                CGFloat ours = now.right + NSWidth(frame) + kTileRight;
                objc_setAssociatedObject(cell, &kInsetKey, @[@(now.right), @(ours)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                now.right = ours;
                stack.edgeInsets = now;
            }
        }
    } else if (insets.count == 2) {
        NSEdgeInsets now = stack.edgeInsets;
        if (stack && fabs(now.right - insets[1].doubleValue) < 0.01) { // still ours: give Dia's back
            now.right = insets[0].doubleValue;
            stack.edgeInsets = now;
        }
        objc_setAssociatedObject(cell, &kInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// The switch a suggestion row offers right now, or nil: the mark it got at
// its last layout must still match what the row says and a usable tab.
static ALTabTarget *TargetOfCell(NSView *cell) {
    ALTabTarget *target = cell ? objc_getAssociatedObject(cell, &kTabKey) : nil;
    if (!target) return nil;
    if (!Usable(target) || ![TitleOfCell(cell) isEqualToString:target.title]) {
        MarkCell(cell); // out of date: mark it again from what it says now
        target = objc_getAssociatedObject(cell, &kTabKey);
        if (!Usable(target) || ![TitleOfCell(cell) isEqualToString:target.title]) return nil;
    }
    return target;
}

// The suggestion Dia has highlighted, if it offers the switch.
static ALTabTarget *HighlightedTarget(NSView *panel) {
    NSView *suggestions = Find(panel, "BoostCommandBar.SuggestionsView");
    NSTableView *table = suggestions ? (NSTableView *)ALFindSubview(suggestions, NSTableView.class) : nil;
    if (![table isKindOfClass:NSTableView.class]) return nil;
    NSInteger row = table.selectedRow;
    if (row < 0 || row >= table.numberOfRows) return nil;
    return TargetOfCell([table viewAtColumn:0 row:row makeIfNecessary:NO]);
}

#pragma mark - Hooks

static void BarLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gBarLayout)(self, _cmd);
    @try { UpdateList(PanelOf(self)); } @catch (NSException *exception) { ALLog(@"commandBarOpenTabs: %@", exception.reason); }
}

static void TextChanged(NSView *self, SEL _cmd, id note) {
    ((void (*)(id, SEL, id))gTextChanged)(self, _cmd, note);
    @try { UpdateList(PanelOf(self)); } @catch (NSException *exception) { ALLog(@"commandBarOpenTabs: %@", exception.reason); }
}

// Up, Down and Return while our list is showing; Return on a suggestion that offers the switch.
static BOOL DoCommand(NSView *self, SEL _cmd, NSTextView *text, SEL command) {
    @try {
        NSView *panel = PanelOf(self);
        ALTabList *list = ListIn(panel);
        BOOL typing = [text isKindOfClass:NSTextView.class] && (text.string.length > 0 || text.hasMarkedText);
        if (panel && list && !list.hidden && list.superview && list.rows.count && typing) {
            UpdateList(panel); // text arrived without telling us (Dia filled it in): the list goes
        } else if (panel && list && !list.hidden && list.superview && list.rows.count) {
            if (command == @selector(moveDown:)) { [list choose:list.chosen + 1]; return YES; }
            if (command == @selector(moveUp:)) { [list choose:list.chosen - 1]; return YES; }
            if (command == @selector(insertNewline:) && list.chosen >= 0 && list.chosen < (NSInteger)list.rows.count) {
                NSInteger chosen = list.chosen;
                if (SwitchTo(list.rows[chosen].target, panel)) return YES;
                // That tab has changed since it was listed: list again and try the same place once.
                gTabs = nil;
                UpdateList(panel);
                if (!list.hidden && chosen < (NSInteger)list.rows.count && SwitchTo(list.rows[chosen].target, panel)) return YES;
            }
        } else if (panel && command == @selector(insertNewline:) && !([text isKindOfClass:NSTextView.class] && text.hasMarkedText)) {
            ALTabTarget *target = HighlightedTarget(panel);
            if (target && SwitchTo(target, panel)) return YES;
        }
    } @catch (NSException *exception) {
        ALLog(@"commandBarOpenTabs: %@", exception.reason);
    }
    return ((BOOL (*)(id, SEL, id, SEL))gDoCommand)(self, _cmd, text, command);
}

static void CellLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gCellLayout)(self, _cmd);
    @try { MarkCell(self); } @catch (NSException *exception) { ALLog(@"commandBarOpenTabs: %@", exception.reason); }
}

static void CellMouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    @try {
        // Only a plain single left click; anything with a modifier key is Dia's.
        NSEventModifierFlags keys = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift;
        BOOL plain = [event isKindOfClass:NSEvent.class] && event.type == NSEventTypeLeftMouseDown && !(event.modifierFlags & keys);
        NSView *panel = plain ? PanelOf(self) : nil;
        ALTabTarget *target = panel ? TargetOfCell(self) : nil;
        if (target && SwitchTo(target, panel)) return;
    } @catch (NSException *exception) {
        ALLog(@"commandBarOpenTabs: %@", exception.reason);
    }
    ((void (*)(id, SEL, id))gCellMouseDown)(self, _cmd, event);
}

static const ALRequirement kNeeds[] = {
    {"_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView", NULL, NULL},
    {"BoostCommandBar.RootView", "layout", "v16@0:8"},
    {"BoostCommandBar.TextContainerView", "textDidChange:", "v24@0:8@16"},
    {"BoostCommandBar.TextContainerView", "textView:doCommandBySelector:", "B32@0:8@16:24"},
    {"BoostCommandBar.SuggestionTableViewCell", "layout", "v16@0:8"},
    {"BoostCommandBar.SuggestionTableViewCell", "mouseDown:", "v24@0:8@16"},
    {"BoostCommandBar.SuggestionTitleView", NULL, NULL},
    {"BoostCommandBar.SuggestionsView", NULL, NULL},
    {"BoostCommandBar.ToolbarView", NULL, NULL},
    {"_TtCC7TabList11TabListView14CollectionView", NULL, NULL},
    {"TabUI.TabView", "accessibilityPerformPress", "B16@0:8"},
    {"TabUI.TabView", "accessibilityTitle", "@16@0:8"},
};

static BOOL Install(void) {
    Class container = ALClass("BoostCommandBar.TextContainerView"), cell = ALClass("BoostCommandBar.SuggestionTableViewCell");
    // The tab row's title and press must be Dia's own, not what every AppKit control answers.
    Class tab = ALClass("TabUI.TabView");
    for (NSString *name in @[@"accessibilityTitle", @"accessibilityPerformPress"]) {
        SEL sel = NSSelectorFromString(name);
        if (class_getInstanceMethod(tab, sel) == class_getInstanceMethod(NSControl.class, sel)) return NO;
    }
    if (!(ALHook(ALClass("BoostCommandBar.RootView"), @selector(layout), (IMP)BarLayout, &gBarLayout) &&
          ALHook(container, @selector(textDidChange:), (IMP)TextChanged, &gTextChanged) &&
          ALHook(container, @selector(textView:doCommandBySelector:), (IMP)DoCommand, &gDoCommand) &&
          ALHook(cell, @selector(layout), (IMP)CellLayout, &gCellLayout) &&
          ALHook(cell, @selector(mouseDown:), (IMP)CellMouseDown, &gCellMouseDown))) return NO;
    ALCommandBarExtraList = ExtraList;
    return YES;
}

AL_TWEAK(commandBarOpenTabs, "Switch to Tab", "The command bar offers open tabs: \"Switch to Tab\" on matching suggestions, and a list of open tabs while it is empty.", kNeeds, Install)
