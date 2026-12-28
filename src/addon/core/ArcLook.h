// ArcLook add-on: public interface for tweaks.
//
// A tweak is one .m file in tweaks/<Name>/ that declares itself with
// AL_TWEAK. The core decides whether it may run. Rules every tweak follows
// are in docs/PRINCIPLES.md.
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Something in Dia a tweak depends on. If any requirement is not met in the
// running Dia, the tweak is not installed at all.
typedef struct {
    const char *cls;             // Objective-C runtime name, e.g. "TabList.TabListView"
    const char *_Nullable sel;   // instance selector the class must respond to, or NULL
    const char *_Nullable types; // exact type encoding the method must have, or NULL
} ALRequirement;

typedef struct {
    const char *key;     // defaults key and command-line name, e.g. "sidebarDoubleClick"
    const char *title;
    const char *detail;  // one line: what it changes
    const ALRequirement *requirements;
    unsigned long requirementCount;
    BOOL (*install)(void); // return NO to report failure; must not throw
} ALTweak;

// Registers a tweak. Usage, at file scope:
//   static const ALRequirement kNeeds[] = { {"Mod.Class", "selector:", "v24@0:8@16"} };
//   static BOOL Install(void) { ... }
//   AL_TWEAK(myTweak, "Title", "What it changes.", kNeeds, Install)
#define AL_TWEAK(KEY, TITLE, DETAIL, REQS, INSTALL)                                   \
    __attribute__((used, section("__DATA,__arclook")))                                \
    static const ALTweak al_tweak_##KEY = {#KEY, TITLE, DETAIL, REQS,                 \
                                           sizeof(REQS) / sizeof(REQS[0]), INSTALL};

// Looks a class up by runtime name. Returns Nil if Dia does not have it.
Class _Nullable ALClass(const char *name);

// Replaces an instance method and hands back the previous implementation.
// Fails (returns NO, changes nothing) if the class or method is missing.
// If the method is inherited, an override is added on `cls` only.
BOOL ALHook(Class cls, SEL sel, IMP replacement, IMP _Nullable *_Nonnull original);

// Log line in Console under subsystem "dev.arclook".
void ALLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// First subview (depth-first) of the given class, or nil.
NSView *_Nullable ALFindSubview(NSView *root, Class cls);

// Whether another tweak was installed in this run of Dia (it is switched on,
// its requirements were met and its install succeeded). Ask at the time of
// use, not during install: tweaks install in no particular order.
BOOL ALTweakInstalled(const char *key);

// Triggers Dia's own main-menu item, found by its English title inside one
// named top-level menu (so nothing with the same title elsewhere can be
// picked). Returns NO, having done nothing, if it is missing or disabled.
BOOL ALSendMenuItem(NSString *menuTitle, NSString *itemTitle);

// Moves the top edge of a view in a flipped parent down by `delta` points
// (negative moves it up), keeping its bottom edge. Safe to call after every
// layout pass: it recognises a frame it set itself and does not shift twice.
// Pass 0 to give the view back the frame Dia last assigned.
void ALShiftTop(NSView *view, CGFloat delta);

// The same, with the left and right edges moved inwards as well.
void ALInsetFrame(NSView *view, CGFloat top, CGFloat left, CGFloat right);

// The same, with the bottom edge moved up as well.
void ALInsetFrameEdges(NSView *view, CGFloat top, CGFloat left, CGFloat bottom, CGFloat right);

// Moves a view by (dx, dy) in its parent's coordinates without resizing it.
// Safe to call after every layout pass, like ALShiftTop. Use one or the
// other on a view, not both.
void ALMoveFrame(NSView *view, CGFloat dx, CGFloat dy);

// The frame Dia last gave a view that ALMoveFrame or ALAdjustFrame may have
// moved: the remembered one while the view still has ours, else its frame.
// Changes nothing.
NSRect ALDiaFrame(NSView *view);

// The same as ALMoveFrame, also changing the size by (dw, dh).
void ALAdjustFrame(NSView *view, CGFloat dx, CGFloat dy, CGFloat dw, CGFloat dh);

// Height the sidebarBottomBar tweak keeps free at the bottom of the sidebar.
// sidebarAddress, which also sizes the sidebar's tab area, leaves the same
// room when that tweak is installed.
static const CGFloat ALSidebarBottomBarHeight = 44;

// Whether a sidebar of this size shows the bottom bar (wide and tall enough,
// header showing). Both tweaks ask this, so the room is kept exactly when the
// bar is shown.
BOOL ALSidebarBottomBarFits(NSView *container, NSView *header);
// Dia's own sidebar footer (the row of profile dots it shows once there is
// more than one profile), if it is showing in this sidebar; else nil.
NSView *ALSidebarDiaFooter(NSView *container);

// The Arc-style command bar (plainCommandBar) asks this, if set, how tall a
// list another tweak shows under the input is, in points, for the bar inside
// `panel`; 0 for none. commandBarOpenTabs sets it. The list starts
// ALCommandBarListTop points below the top of the bar.
extern CGFloat (*_Nullable ALCommandBarExtraList)(NSView *panel);
static const CGFloat ALCommandBarListTop = 68;

NS_ASSUME_NONNULL_END
