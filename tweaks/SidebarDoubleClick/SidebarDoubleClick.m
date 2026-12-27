// Sidebar double-click: double-clicking empty space in the sidebar's tab list
// opens Dia's command bar, as it did in Arc. Dia's own action there is to
// open a new tab.
//
// How: Dia's tab list has a handler for exactly this gesture. We replace it
// and trigger Dia's own "Open Command Bar" menu item instead. If that menu
// item cannot be found or is disabled, Dia's original handler runs, so the
// worst case is Dia's normal behaviour.
//
// Touches: one method on one sidebar view, and the main menu (read only).
// Reads no page content, tabs, history or settings. No network.
#import "ArcLook.h"

static IMP gOriginal;

static NSMenuItem *FindItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title] && item.action) return item;
        if (item.submenu) {
            NSMenuItem *found = FindItem(item.submenu, title);
            if (found) return found;
        }
    }
    return nil;
}

static void HandleBackgroundDoubleClick(id self, SEL _cmd, id recognizer) {
    @try {
        // Dia builds its menu items as callbacks with no selector of their own,
        // so the title is the only way to name this one.
        // Only the File menu is searched, so a page or tab that happens to be
        // titled the same in another menu can never be picked instead.
        NSMenu *fileMenu = [NSApp.mainMenu itemWithTitle:@"File"].submenu;
        NSMenuItem *item = fileMenu ? FindItem(fileMenu, @"Open Command Bar") : nil;
        if (item && item.enabled && [NSApp sendAction:item.action to:item.target from:item]) return;
    } @catch (NSException *exception) {
        ALLog(@"sidebarDoubleClick: %@", exception.reason);
    }
    ((void (*)(id, SEL, id))gOriginal)(self, _cmd, recognizer);
}

static const ALRequirement kNeeds[] = {
    {"TabList.TabListView", "handleBackgroundDoubleClick:", "v24@0:8@16"},
};

static BOOL Install(void) {
    return ALHook(ALClass("TabList.TabListView"), @selector(handleBackgroundDoubleClick:),
                  (IMP)HandleBackgroundDoubleClick, &gOriginal);
}

AL_TWEAK(sidebarDoubleClick, "Sidebar double-click", "Double-clicking empty sidebar space opens the command bar.", kNeeds, Install)
