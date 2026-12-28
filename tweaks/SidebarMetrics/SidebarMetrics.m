// Sidebar metrics: Arc's sizes for the sidebar's favourites and tab rows.
//  - Favourite tiles are 47 points high with 8 point gaps (Dia: 41 and 6).
//  - The rounded highlight behind a tab row is 35 points high inside the
//    41 point row (Dia: 38).
//  - The selected tab is a flat lighter patch: the gradient Dia lays over it
//    to brighten its edges is faded out.
//  - Tab titles are 14 point text starting 3 points further right (Dia: 13),
//    and the "New" row reads "New Tab".
//  - The window buttons and the sidebar toggle sit where Arc had them: 2.5
//    points higher, 5 further left and closer together. The toggle's icon
//    is a quarter larger.
//
// How: after Dia lays out its favourites area, each tile is re-placed on Arc's
// grid; after Dia lays out the tab list, the favourites area is made taller by
// the difference and the list below it moved down by the same amount; after
// Dia lays out a row's background, the highlight shapes in it are made 3
// points shorter and re-centred. Only frames that still have Dia's exact
// sizes are touched, so anything unexpected is left as Dia made it.
//
// After Dia lays out a tab row's contents, the title's font and frame are
// adjusted (only a title that still has Dia's 13 point font and position).
// After Dia lays out a sidebar header, its row of controls is moved as a
// whole and the spacing inside that row is set.
//
// Touches: frames of the favourite tiles, the favourites area, the tab list's
// scroll view, the row highlight shapes, tab titles (font, frame, and the
// text of the "New" row), the plus sign and the toggle's icon (the same
// symbols, larger), and the header row (frame and spacing).
// Reads: whether a label's text is exactly "New" (to show "New Tab"); this
// check runs wherever Dia sets the text of one of its truncating labels, and
// the text is neither kept nor passed on. A tab title's text is also used,
// only to measure how wide it is in the bigger font. No network.
#import "ArcLook.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static const CGFloat kDiaTile = 41, kDiaGap = 6, kArcTile = 47, kArcGap = 8, kDockSide = 6;
static const CGFloat kDiaHighlight = 38, kArcHighlight = 35;
static const CGFloat kListDrop = 2; // Arc's section label sits 2 points lower under the favourites than Dia's

static const CGFloat kDiaTitleSize = 13, kArcTitleSize = 14, kTitleShift = 3;
static const CGFloat kToggleScale = 1.25, kPlusScale = 1.28;
static const CGFloat kLightPitch = 20, kFirstLightCentre = 20, kToggleCentre = 87, kHeaderRise = 2.5;

static IMP gDockLayout, gListLayout, gRowLayout, gContentLayout, gNewCellLayout, gNewCellUpdate, gHeaderLayout, gLightsMoved, gLabelSetString;
static char kTitleKey; // on a title we restyled: its frame as we set it
static char kSymbolKey; // on an image view: the enlarged symbol we put in it
static char kGrownKey; // on the favourites area: @[our height, the points added]

static BOOL Near(CGFloat a, CGFloat b) { return fabs(a - b) < 0.5; }

// Number of tile rows in a favourites area of Dia's height, or 0 if the
// height is not one Dia's grid produces.
static NSInteger RowsForDiaHeight(CGFloat height) {
    NSInteger rows = (NSInteger)round((height + kDiaGap) / (kDiaTile + kDiaGap));
    return (rows >= 1 && rows <= 6 && Near(rows * kDiaTile + (rows - 1) * kDiaGap, height)) ? rows : 0;
}

static void ArrangeDock(NSView *dock) {
    if (!dock.isFlipped) return;
    CGFloat width = NSWidth(dock.bounds);
    for (NSView *tile in dock.subviews) {
        NSRect frame = tile.frame;
        if (!Near(NSHeight(frame), kDiaTile) || NSWidth(frame) < 20) continue; // not a tile as Dia sizes it
        NSInteger row = (NSInteger)round(NSMinY(frame) / (kDiaTile + kDiaGap));
        NSInteger column = (NSInteger)round((NSMinX(frame) - kDockSide) / (NSWidth(frame) + kDiaGap));
        NSInteger columns = (NSInteger)round((width - 2 * kDockSide + kDiaGap) / (NSWidth(frame) + kDiaGap));
        if (row < 0 || column < 0 || columns < 1 || column >= columns) continue;
        CGFloat tileWidth = (width - 2 * kDockSide - (columns - 1) * kArcGap) / columns;
        tile.frame = NSMakeRect(round(kDockSide + column * (tileWidth + kArcGap)), row * (kArcTile + kArcGap), floor(tileWidth), kArcTile);
    }
}

static void DockLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gDockLayout)(self, _cmd);
    @try { ArrangeDock(self); } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

static void ArrangeList(NSView *list) {
    if (!list.isFlipped) return;
    Class dockClass = ALClass("TabSurface.TabDockView");
    NSView *dock = nil, *scroll = nil;
    for (NSView *sub in list.subviews) {
        if (!dock && [sub isKindOfClass:dockClass]) dock = sub;
        else if (!scroll && [sub isKindOfClass:NSScrollView.class]) scroll = sub;
    }
    if (!dock || !scroll) return;
    NSArray<NSNumber *> *grown = objc_getAssociatedObject(dock, &kGrownKey);
    CGFloat height = NSHeight(dock.frame), added = 0;
    NSInteger rows = RowsForDiaHeight(height);
    if (rows) {
        // Dia has just sized the favourites area: make room for the taller tiles.
        added = rows * (kArcTile - kDiaTile) + (rows - 1) * (kArcGap - kDiaGap);
        NSRect frame = dock.frame;
        frame.size.height = height + added;
        dock.frame = frame;
        objc_setAssociatedObject(dock, &kGrownKey, @[@(height + added), @(added)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (grown.count == 2 && Near(grown[0].doubleValue, height)) {
        added = grown[1].doubleValue; // still the height we gave it
    } else if (grown) {
        objc_setAssociatedObject(dock, &kGrownKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    ALShiftTop(scroll, added + kListDrop);
}

static void ListLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gListLayout)(self, _cmd);
    @try { ArrangeList(self); } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

static void RowLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gRowLayout)(self, _cmd);
    @try {
        if (!self.isFlipped || !Near(NSHeight(self.bounds), kDiaHighlight)) return;
        for (NSView *shape in self.subviews) {
            NSRect frame = shape.frame;
            if (!Near(NSHeight(frame), kDiaHighlight)) continue;
            frame.origin.y += (kDiaHighlight - kArcHighlight) / 2;
            frame.size.height = kArcHighlight;
            shape.frame = frame;
        }
        // Arc's selected tab is a flat lighter patch. Dia lays a gradient
        // over its patch that brightens the edges; that layer is faded out.
        for (NSView *shape in self.subviews)
            for (NSView *part in shape.subviews)
                for (CALayer *layer in part.layer.sublayers)
                    if ([layer isKindOfClass:CAGradientLayer.class] && layer.opacity != 0) {
                        [CATransaction begin];
                        [CATransaction setDisableActions:YES];
                        layer.opacity = 0;
                        [CATransaction commit];
                    }
    } @catch (NSException *exception) {
        ALLog(@"sidebarMetrics: %@", exception.reason);
    }
}

// Replaces a symbol image shown by one of Dia's image views with the same
// symbol `scale` times larger. The image we set is remembered, so it is not
// enlarged twice; when Dia puts a new image in, that one is enlarged in turn.
static void EnlargeSymbol(NSImageView *view, CGFloat scale, NSFontWeight weight) {
    NSImage *image = view.image;
    if (!image || image == objc_getAssociatedObject(view, &kSymbolKey)) return;
    if (image.size.width < 8 || image.size.width > 24) return;
    NSImage *probe = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:16 weight:weight]];
    if (!probe || probe.size.width < 8) { // not a symbol: remembered, so it is not tried again
        objc_setAssociatedObject(view, &kSymbolKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CGFloat points = 16 * (image.size.width * scale) / probe.size.width;
    NSImage *bigger = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:points weight:weight]];
    BOOL usable = bigger && bigger.size.width >= image.size.width + 1 && bigger.size.width <= image.size.width * scale + 2;
    if (usable) view.image = bigger;
    objc_setAssociatedObject(view, &kSymbolKey, usable ? bigger : image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Restyles one title label inside `row` (a tab row's content view, or the
// "New" row). A label is taken only while it has Dia's font size; one we have
// already restyled is recognised by the frame we gave it.
static void StyleTitles(NSView *row, BOOL rename) {
    Class labelClass = ALClass("ARCUI.FeatheredTruncatingLabel"), listClass = ALClass("TabList.TabListView");
    if (!labelClass || !listClass) return;
    BOOL inSidebar = NO; // not the horizontal tab strip, which uses the same row views
    for (NSView *up = row.superview; up && !inSidebar; up = up.superview) inSidebar = [up isKindOfClass:listClass];
    if (!inSidebar) return;
    for (NSView *sub in row.subviews) {
        if (![sub isKindOfClass:labelClass] || ![sub isKindOfClass:NSTextField.class]) continue;
        NSTextField *label = (NSTextField *)sub;
        NSFont *font = label.font;
        if (!font) continue;
        if (rename && [label.stringValue isEqualToString:@"New"]) label.stringValue = @"New Tab";
        NSRect frame = label.frame;
        NSValue *ours = objc_getAssociatedObject(label, &kTitleKey);
        BOOL placed = ours && NSEqualRects(ours.rectValue, frame); // still as we placed it
        if (Near(font.pointSize, kDiaTitleSize)) {
            NSFont *bigger = [NSFont fontWithDescriptor:font.fontDescriptor size:kArcTitleSize];
            if (bigger) label.font = bigger;
        } else if (!Near(font.pointSize, kArcTitleSize)) {
            continue;
        }
        if (placed) continue;
        // The width the text needs in Dia's own font size, which is what Dia sized the label for.
        NSFont *diaFont = [NSFont fontWithDescriptor:label.font.fontDescriptor size:kDiaTitleSize] ?: label.font;
        CGFloat fitted = [label.stringValue sizeWithAttributes:@{NSFontAttributeName: diaFont}].width;
        // Dia has just placed it: move right, keep the right edge, make room for the taller text.
        CGFloat need = ceil(label.font.ascender - label.font.descender + label.font.leading);
        CGFloat grow = MAX(0, need - NSHeight(frame));
        CGFloat width = MAX(0, NSWidth(frame) - kTitleShift);
        // A title Dia sized to its text needs more for the bigger text, up to
        // 10 points short of the row's right edge. One that Dia cut short (for
        // the close button, say) keeps the right edge Dia gave it.
        if (fitted > 0 && NSWidth(frame) >= fitted + 2) {
            CGFloat fits = ceil([label.stringValue sizeWithAttributes:@{NSFontAttributeName: label.font}].width) + 6;
            CGFloat room = NSWidth(row.bounds) - 10 - (NSMinX(frame) + kTitleShift);
            width = MAX(0, MIN(room, MAX(width, fits)));
        }
        frame.origin.x += kTitleShift;
        frame.size.width = width;
        frame.origin.y -= floor(grow / 2);
        frame.size.height += grow;
        label.frame = frame;
        objc_setAssociatedObject(label, &kTitleKey, [NSValue valueWithRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void ContentLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gContentLayout)(self, _cmd);
    @try { StyleTitles(self, NO); } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

static void NewCellLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gNewCellLayout)(self, _cmd);
    @try {
        if (![self isKindOfClass:ALClass("TabList.NewTabCellView")]) return;
        StyleTitles(self, YES);
        // Arc's plus sign is a little larger.
        for (NSView *sub in self.subviews)
            if ([sub isKindOfClass:NSImageView.class]) EnlargeSymbol((NSImageView *)sub, kPlusScale, NSFontWeightRegular);
    } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

// Moves the header's row (window buttons, sidebar toggle, ...) to Arc's place.
static void ArrangeHeaderRow(NSView *header) {
    if (!header.isFlipped) return;
    // Right-to-left layouts mirror the window buttons; those are left as Dia has them.
    if (header.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft) return;
    Class lightsClass = ALClass("ARCUI.WindowStandardButtons");
    NSStackView *row = nil;
    for (NSView *sub in header.subviews) if ([sub isKindOfClass:NSStackView.class]) { row = (NSStackView *)sub; break; }
    NSView *lights = row.arrangedSubviews.firstObject;
    if (!row || !lightsClass || ![lights isKindOfClass:lightsClass] || row.arrangedSubviews.count < 2) return;
    NSStackView *inner = nil;
    for (NSView *sub in lights.subviews) if ([sub isKindOfClass:NSStackView.class]) { inner = (NSStackView *)sub; break; }
    NSArray<NSView *> *buttons = inner.arrangedSubviews;
    if (buttons.count != 3) return;
    CGFloat light = NSWidth(buttons[0].frame);
    if (light < 10 || light > 16) return; // not window buttons as we know them
    CGFloat spacing = kLightPitch - light;
    // The toggle's icon is centred in it. Dia keeps the window buttons' view
    // at a fixed width, so the gap after it may come out slightly negative.
    NSView *toggle = row.arrangedSubviews[1];
    if (![toggle isKindOfClass:ALClass("TabSurface.TabSurfaceButton")]) return;
    CGFloat lightsWidth = 2 * kLightPitch + light;
    CGFloat rowLeft = kFirstLightCentre - light / 2;
    CGFloat gap = kToggleCentre - NSWidth(toggle.frame) / 2 - (rowLeft + lightsWidth);
    if (gap <= -12 || gap >= 20) return; // sizes we do not know: leave the row as Dia has it
    if (!Near(inner.spacing, spacing)) inner.spacing = spacing;
    if (!Near([row customSpacingAfterView:lights], gap)) [row setCustomSpacing:gap afterView:lights];
    // Arc's toggle icon is a quarter larger than Dia's.
    for (NSView *sub in toggle.subviews)
        if ([sub isKindOfClass:NSImageView.class]) EnlargeSymbol((NSImageView *)sub, kToggleScale, NSFontWeightMedium);
    NSRect theirs = ALDiaFrame(row);
    // A row holding only the window buttons and the toggle (the corner of a
    // window whose sidebar is closed or beside a split view) is made exactly
    // as wide as the two need; with width to spare, the stack would put the
    // spare points back between them.
    CGFloat narrower = 0;
    if (row.arrangedSubviews.count == 2) narrower = MAX(0, NSWidth(theirs) - (lightsWidth + gap + NSWidth(toggle.frame)));
    ALAdjustFrame(row, rowLeft - NSMinX(theirs), -kHeaderRise, -narrower, 0);
}

static void HeaderLayout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gHeaderLayout)(self, _cmd);
    @try { ArrangeHeaderRow(self); } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

// Dia sets the "New" row's text again when the row redraws, without laying it out.
static void NewCellUpdate(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gNewCellUpdate)(self, _cmd);
    @try {
        if ([self isKindOfClass:ALClass("TabList.NewTabCellView")]) StyleTitles(self, YES);
    } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
}

// Dia also sets the "New" row's text at other times; the new text is swapped
// as it is set. Only a label that sits directly in the "New" row is touched.
static void LabelSetString(NSTextField *self, SEL _cmd, NSString *value) {
    @try {
        if ([value isKindOfClass:NSString.class] && [value isEqualToString:@"New"] &&
            [self.superview isKindOfClass:ALClass("TabList.NewTabCellView")]) value = @"New Tab";
    } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
    ((void (*)(id, SEL, id))gLabelSetString)(self, _cmd, value);
}

// Dia puts the window buttons into the header after the header's first
// layout, so the header is arranged once more when they arrive.
static void LightsMoved(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))gLightsMoved)(self, _cmd);
    if (!self.window) return;
    __weak NSView *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            Class headerClass = ALClass("TabSidebar.SidebarHeaderView");
            for (NSView *view = weak.superview; view && headerClass; view = view.superview)
                if ([view isKindOfClass:headerClass]) { ArrangeHeaderRow(view); break; }
        } @catch (NSException *exception) { ALLog(@"sidebarMetrics: %@", exception.reason); }
    });
}

static const ALRequirement kNeeds[] = {
    {"TabSurface.TabDockView", "layout", "v16@0:8"},
    {"TabList.TabListView", "layout", "v16@0:8"},
    {"TabUI.TabBackgroundView", "layout", "v16@0:8"},
    {"TabUI.TabContentView", "layout", "v16@0:8"},
    {"TabList.TabActionCellView", "layout", "v16@0:8"},
    {"TabList.TabActionCellView", "updateLayer", "v16@0:8"},
    {"ARCUI.WindowStandardButtons", "viewDidMoveToWindow", "v16@0:8"},
    {"ARCUI.FeatheredTruncatingLabel", "setStringValue:", "v24@0:8@16"},
    {"TabList.NewTabCellView", NULL, NULL},
    {"TabSidebar.SidebarHeaderView", "layout", "v16@0:8"},
};

static BOOL Install(void) {
    return ALHook(ALClass("TabSurface.TabDockView"), @selector(layout), (IMP)DockLayout, &gDockLayout) &&
           ALHook(ALClass("TabList.TabListView"), @selector(layout), (IMP)ListLayout, &gListLayout) &&
           ALHook(ALClass("TabUI.TabBackgroundView"), @selector(layout), (IMP)RowLayout, &gRowLayout) &&
           ALHook(ALClass("TabUI.TabContentView"), @selector(layout), (IMP)ContentLayout, &gContentLayout) &&
           ALHook(ALClass("TabList.TabActionCellView"), @selector(layout), (IMP)NewCellLayout, &gNewCellLayout) &&
           ALHook(ALClass("TabList.TabActionCellView"), @selector(updateLayer), (IMP)NewCellUpdate, &gNewCellUpdate) &&
           ALHook(ALClass("ARCUI.WindowStandardButtons"), @selector(viewDidMoveToWindow), (IMP)LightsMoved, &gLightsMoved) &&
           ALHook(ALClass("ARCUI.FeatheredTruncatingLabel"), @selector(setStringValue:), (IMP)LabelSetString, &gLabelSetString) &&
           ALHook(ALClass("TabSidebar.SidebarHeaderView"), @selector(layout), (IMP)HeaderLayout, &gHeaderLayout);
}

AL_TWEAK(sidebarMetrics, "Sidebar metrics", "Arc's sizes and positions for favourite tiles, tab rows, tab titles and the window buttons.", kNeeds, Install)
