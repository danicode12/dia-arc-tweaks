// Sidebar metrics: Arc's sizes for the sidebar's favourites and tab rows.
//  - Favourite tiles are 47 points high with 8 point gaps (Dia: 41 and 6).
//  - The rounded highlight behind a tab row is 35 points high inside the
//    41 point row (Dia: 38).
//
// How: after Dia lays out its favourites area, each tile is re-placed on Arc's
// grid; after Dia lays out the tab list, the favourites area is made taller by
// the difference and the list below it moved down by the same amount; after
// Dia lays out a row's background, the highlight shapes in it are made 3
// points shorter and re-centred. Only frames that still have Dia's exact
// sizes are touched, so anything unexpected is left as Dia made it.
//
// Touches: frames of the favourite tiles, the favourites area, the tab list's
// scroll view and the row highlight shapes. Reads nothing. No network.
#import "ArcLook.h"
#import <objc/runtime.h>

static const CGFloat kDiaTile = 41, kDiaGap = 6, kArcTile = 47, kArcGap = 8, kDockSide = 6;
static const CGFloat kDiaHighlight = 38, kArcHighlight = 35;

static IMP gDockLayout, gListLayout, gRowLayout;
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
    ALShiftTop(scroll, added);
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
    } @catch (NSException *exception) {
        ALLog(@"sidebarMetrics: %@", exception.reason);
    }
}

static const ALRequirement kNeeds[] = {
    {"TabSurface.TabDockView", "layout", "v16@0:8"},
    {"TabList.TabListView", "layout", "v16@0:8"},
    {"TabUI.TabBackgroundView", "layout", "v16@0:8"},
};

static BOOL Install(void) {
    return ALHook(ALClass("TabSurface.TabDockView"), @selector(layout), (IMP)DockLayout, &gDockLayout) &&
           ALHook(ALClass("TabList.TabListView"), @selector(layout), (IMP)ListLayout, &gListLayout) &&
           ALHook(ALClass("TabUI.TabBackgroundView"), @selector(layout), (IMP)RowLayout, &gRowLayout);
}

AL_TWEAK(sidebarMetrics, "Sidebar metrics", "Arc's sizes for favourite tiles and tab row highlights.", kNeeds, Install)
