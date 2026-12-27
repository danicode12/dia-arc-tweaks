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

NS_ASSUME_NONNULL_END
