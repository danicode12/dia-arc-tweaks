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

static void HandleBackgroundDoubleClick(id self, SEL _cmd, id recognizer) {
    // Dia builds its menu items as callbacks with no selector of their own,
    // so the title is the only way to name this one.
    // With "new tab in command bar" on, that tweak answers this gesture (the
    // bar it opens is for a new tab), so pass the click along to it.
    if (!ALTweakInstalled("newTabCommandBar") && ALSendMenuItem(@"File", @"Open Command Bar")) return;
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
