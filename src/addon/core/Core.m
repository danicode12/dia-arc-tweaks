// ArcLook core: decides which tweaks run, and keeps a broken tweak from
// taking Dia down with it.
//
// Order of events when Dia loads this add-on (before Dia's main() runs):
//   1. Wrong host process                         -> do nothing.
//   2. Self-test requested by `arclook apply`     -> report and exit.
//   3. Paused, or no tweak switched on            -> do nothing.
//   4. Crash-loop bookkeeping; in safe mode       -> do nothing.
//   5. For each tweak that is switched on: check its requirements against
//      this Dia; install it only if every one is met.
#import "ArcLook.h"
#import <mach-o/getsect.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <fcntl.h>
#import <signal.h>

_Static_assert(sizeof(ALTweak) % _Alignof(ALTweak) == 0, "ALTweak entries must pack without padding");

#ifndef ARCLOOK_BUILD_ID
#define ARCLOOK_BUILD_ID "dev"
#endif

static NSString *const kHostBundleID = @"company.thebrowser.dia";
static NSString *const kDefaultsDomain = @"dev.arclook";
static const NSInteger kStrikeLimit = 2;        // unhealthy launches before safe mode
static const NSTimeInterval kHealthyAfter = 30; // seconds alive that count as healthy

void ALLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("dev.arclook", "addon"); });
    os_log(log, "%{public}@", line);
#ifdef ARCLOOK_DEV
    fprintf(stderr, "arclook: %s\n", line.UTF8String); // the dev harness keeps stderr in build/dev/io
#endif
}

Class ALClass(const char *name) {
    return name ? objc_lookUpClass(name) : Nil;
}

BOOL ALHook(Class cls, SEL sel, IMP replacement, IMP *original) {
    if (!cls || !sel || !replacement || !original) return NO;
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NO;
    const char *types = method_getTypeEncoding(method);
    // The previous implementation is stored before the replacement goes live,
    // so the replacement can never run with nothing to call.
    *original = method_getImplementation(method);
    if (!*original) return NO;
    // Add an override if the method is inherited, so the superclass is untouched.
    if (class_addMethod(cls, sel, replacement, types)) return YES;
    method_setImplementation(class_getInstanceMethod(cls, sel), replacement);
    return YES;
}

NSView *ALFindSubview(NSView *root, Class cls) {
    if (!root || !cls) return nil;
    for (NSView *sub in root.subviews) {
        if ([sub isKindOfClass:cls]) return sub;
        NSView *found = ALFindSubview(sub, cls);
        if (found) return found;
    }
    return nil;
}

static NSMenuItem *FindMenuItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title] && item.action) return item;
        if (item.submenu) {
            NSMenuItem *found = FindMenuItem(item.submenu, title);
            if (found) return found;
        }
    }
    return nil;
}

BOOL ALSendMenuItem(NSString *menuTitle, NSString *itemTitle) {
    @try {
        NSMenu *menu = [NSApp.mainMenu itemWithTitle:menuTitle].submenu;
        [menu update]; // enabled states are only refreshed when a menu is about to show
        NSMenuItem *item = menu ? FindMenuItem(menu, itemTitle) : nil;
        return item && item.enabled && [NSApp sendAction:item.action to:item.target from:item];
    } @catch (NSException *exception) {
        ALLog(@"menu item %@: %@", itemTitle, exception.reason);
        return NO;
    }
}

static char kInsetOurs, kInsetTheirs, kInsetLast;

void ALInsetFrame(NSView *view, CGFloat top, CGFloat left, CGFloat right) { ALInsetFrameEdges(view, top, left, 0, right); }

void ALInsetFrameEdges(NSView *view, CGFloat top, CGFloat left, CGFloat bottom, CGFloat right) {
    if (!view) return;
    NSValue *ours = objc_getAssociatedObject(view, &kInsetOurs);
    NSValue *theirs = objc_getAssociatedObject(view, &kInsetTheirs);
    NSValue *last = objc_getAssociatedObject(view, &kInsetLast); // the insets applied last time, as a rect
    NSRect base = view.frame;
    if (ours && theirs && NSEqualRects(ours.rectValue, base)) {
        // Still the frame we set last time: Dia has not laid the view out
        // again, so start from the frame Dia gave it.
        base = theirs.rectValue;
    } else if (ours && last && (last.rectValue.origin.x != 0 || last.rectValue.origin.y != 0) &&
               NSEqualPoints(base.origin, ours.rectValue.origin)) {
        // (Only when our insets moved the corner: with no top or left inset a
        // fresh frame from Dia has the same corner as ours and is not derived.)
        // Same corner as ours but another size: the frame was derived from
        // our inset one (a resize), so undo our insets before applying them again.
        NSRect was = last.rectValue; // x = left, y = top, width = right, height = bottom
        base.origin.x -= was.origin.x;
        base.origin.y -= was.origin.y;
        base.size.width += was.origin.x + was.size.width;
        base.size.height += was.origin.y + was.size.height;
    }
    NSRect want = base;
    want.origin.x += left;
    want.origin.y += top;
    want.size.width = MAX(0, want.size.width - left - right);
    want.size.height = MAX(0, want.size.height - top - bottom);
    objc_setAssociatedObject(view, &kInsetTheirs, [NSValue valueWithRect:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kInsetOurs, [NSValue valueWithRect:want], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kInsetLast, [NSValue valueWithRect:NSMakeRect(left, top, right, bottom)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!NSEqualRects(view.frame, want)) view.frame = want;
}

void ALShiftTop(NSView *view, CGFloat delta) { ALInsetFrame(view, delta, 0, 0); }

static char kMoveOurs, kMoveTheirs;

void ALAdjustFrame(NSView *view, CGFloat dx, CGFloat dy, CGFloat dw, CGFloat dh);

void ALMoveFrame(NSView *view, CGFloat dx, CGFloat dy) { ALAdjustFrame(view, dx, dy, 0, 0); }

NSRect ALDiaFrame(NSView *view) {
    if (!view) return NSZeroRect;
    NSValue *ours = objc_getAssociatedObject(view, &kMoveOurs);
    NSValue *theirs = objc_getAssociatedObject(view, &kMoveTheirs);
    return (ours && theirs && NSEqualRects(ours.rectValue, view.frame)) ? theirs.rectValue : view.frame;
}

void ALAdjustFrame(NSView *view, CGFloat dx, CGFloat dy, CGFloat dw, CGFloat dh) {
    if (!view) return;
    NSValue *ours = objc_getAssociatedObject(view, &kMoveOurs);
    NSValue *theirs = objc_getAssociatedObject(view, &kMoveTheirs);
    NSRect base = view.frame;
    // Still the frame we set last time: start again from the one Dia gave it.
    if (ours && theirs && NSEqualRects(ours.rectValue, base)) base = theirs.rectValue;
    NSRect want = NSMakeRect(NSMinX(base) + dx, NSMinY(base) + dy, MAX(0, NSWidth(base) + dw), MAX(0, NSHeight(base) + dh));
    objc_setAssociatedObject(view, &kMoveTheirs, [NSValue valueWithRect:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kMoveOurs, [NSValue valueWithRect:want], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!NSEqualRects(view.frame, want)) view.frame = want;
}

CGFloat (*ALCommandBarExtraList)(NSView *panel);

BOOL ALSidebarBottomBarFits(NSView *container, NSView *header) {
    return container && header && !header.hidden && NSWidth(container.bounds) >= 150 &&
           NSHeight(container.bounds) > 6 * ALSidebarBottomBarHeight;
}

NSView *ALSidebarDiaFooter(NSView *container) {
    Class footerClass = ALClass("TabSidebar.SidebarContainerFooterView");
    if (!footerClass) return nil;
    for (NSView *sub in container.subviews)
        if ([sub isKindOfClass:footerClass]) return (!sub.hidden && NSHeight(sub.frame) > 0) ? sub : nil;
    return nil;
}

static NSMutableSet<NSString *> *gInstalled;

BOOL ALTweakInstalled(const char *key) {
    return key && [gInstalled containsObject:@(key)];
}

#pragma mark - Tweak table

static const ALTweak *Tweaks(unsigned long *count) {
    unsigned long size = 0;
    const ALTweak *table = (const ALTweak *)getsectiondata((const struct mach_header_64 *)&__dso_handle, "__DATA", "__arclook", &size);
    if (!table || size % sizeof(ALTweak) != 0) { *count = 0; return NULL; } // unknown layout: run nothing
    *count = size / sizeof(ALTweak);
    return table;
}

// Returns nil if every requirement is met, else a description of the first one that is not.
static NSString *UnmetRequirement(const ALTweak *tweak) {
    for (unsigned long i = 0; i < tweak->requirementCount; i++) {
        const ALRequirement *req = &tweak->requirements[i];
        Class cls = ALClass(req->cls);
        if (!cls) return [NSString stringWithFormat:@"class %s is missing", req->cls];
        if (!req->sel) continue;
        Method method = class_getInstanceMethod(cls, sel_registerName(req->sel));
        if (!method) return [NSString stringWithFormat:@"-[%s %s] is missing", req->cls, req->sel];
        if (req->types) {
            const char *actual = method_getTypeEncoding(method);
            if (!actual || strcmp(actual, req->types) != 0)
                return [NSString stringWithFormat:@"-[%s %s] changed shape (%s)", req->cls, req->sel, actual ?: "?"];
        }
    }
    return nil;
}

#pragma mark - Settings

static NSUserDefaults *Settings(void) {
    static NSUserDefaults *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ defaults = [[NSUserDefaults alloc] initWithSuiteName:kDefaultsDomain]; });
    return defaults;
}

static BOOL IsSwitchedOn(const ALTweak *tweak) {
#ifdef ARCLOOK_DEV
    // Development builds can name tweaks in the environment, because the dev
    // copy runs with its own home folder and has no settings of its own.
    const char *env = getenv("ARCLOOK_TWEAKS");
    if (env) {
        NSArray *names = [@(env) componentsSeparatedByString:@","];
        return [names containsObject:@(tweak->key)] || [names containsObject:@"all"];
    }
#endif
    return [Settings() boolForKey:@(tweak->key)]; // off unless explicitly switched on
}

#pragma mark - Crash-loop guard

static NSString *StateDirectory(void) {
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    return [support stringByAppendingPathComponent:@"ArcLook/state"];
}

// Identifies this add-on build running in this Dia build. A new add-on or a
// new Dia starts with a clean record.
static NSString *RunIdentity(void) {
    NSString *diaBuild = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"?";
    return [NSString stringWithFormat:@"%s/%@", ARCLOOK_BUILD_ID, diaBuild];
}

static char gLaunchingPath[PATH_MAX]; // set only while this process owns the launch record

static void ClearLaunchRecord(void) {
    if (gLaunchingPath[0]) unlink(gLaunchingPath);
}

// The launch record is "identity\npid". Returns the pid if the record exists.
static pid_t ReadLaunchRecord(NSString *path, NSString **identity) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    if (lines.count < 2) return 0;
    *identity = lines[0];
    return (pid_t)lines[1].intValue;
}

static BOOL IsAlive(pid_t pid) {
    return pid > 0 && pid != getpid() && (kill(pid, 0) == 0 || errno == EPERM);
}

// Removes a launch record left by a process that is gone. Called when no tweak
// is switched on, so an old record cannot count against a later launch.
static void DropStaleLaunchRecord(void) {
    NSString *path = [StateDirectory() stringByAppendingPathComponent:@"launching"];
    NSString *identity = nil;
    pid_t pid = ReadLaunchRecord(path, &identity);
    if (pid && !IsAlive(pid)) [NSFileManager.defaultManager removeItemAtPath:path error:nil];
}

// Returns YES if tweaks may run. Records this launch as "in progress"; the
// record is cleared once Dia has stayed up for kHealthyAfter seconds or exits
// normally. A launch whose record was never cleared counts as a strike.
static BOOL CrashGuardAllowsTweaks(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = StateDirectory();
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]) {
        ALLog(@"cannot create state folder; tweaks stay off");
        return NO; // without a crash record we cannot be safe, so do nothing
    }
    NSString *launchingPath = [dir stringByAppendingPathComponent:@"launching"];
    NSString *strikesPath = [dir stringByAppendingPathComponent:@"strikes.plist"];
    NSString *identity = RunIdentity();

    NSDictionary *record = [NSDictionary dictionaryWithContentsOfFile:strikesPath];
    NSInteger strikes = [record[@"identity"] isEqual:identity] ? [record[@"count"] integerValue] : 0;

    NSString *previousIdentity = nil;
    pid_t previousPid = ReadLaunchRecord(launchingPath, &previousIdentity);
    if (IsAlive(previousPid)) {
        // Another Dia is still starting up and owns the record. This is a second
        // instance, not a crash: run tweaks unless already in safe mode, and
        // leave the bookkeeping to the first.
        return strikes < kStrikeLimit;
    }
    if (previousPid && [previousIdentity isEqualToString:identity]) {
        strikes++;
        [@{@"identity": identity, @"count": @(strikes)} writeToFile:strikesPath atomically:YES];
    }

    if (strikes >= kStrikeLimit) {
        [fm removeItemAtPath:launchingPath error:nil];
        ALLog(@"safe mode: Dia did not stay up %ld times with this build; tweaks are off. Run `arclook resume` to try again.", (long)strikes);
        return NO;
    }

    NSString *mine = [NSString stringWithFormat:@"%@\n%d\n", identity, getpid()];
    if (![mine writeToFile:launchingPath atomically:YES encoding:NSUTF8StringEncoding error:nil]) return NO;
    strlcpy(gLaunchingPath, launchingPath.fileSystemRepresentation, sizeof gLaunchingPath);

    // Healthy: stayed up long enough. Clear the record and the strike count.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kHealthyAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ClearLaunchRecord();
        gLaunchingPath[0] = 0;
        [fm removeItemAtPath:strikesPath error:nil];
    });
    // A normal exit before the timer is not a crash, however Dia chooses to exit.
    atexit(ClearLaunchRecord);
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) { ClearLaunchRecord(); }];
    return YES;
}

#pragma mark - Self-test

// Writes one line per tweak ("ok key" or "unmet key: reason") plus a final
// "arclook-selftest done" line, then exits before Dia's own code runs.
// `arclook apply` uses this to check a patched build before installing it.
static void RunSelfTestAndExit(const char *path) {
    NSMutableString *out = [NSMutableString string];
    unsigned long count = 0;
    const ALTweak *table = Tweaks(&count);
    for (unsigned long i = 0; i < count; i++) {
        NSString *unmet = UnmetRequirement(&table[i]);
        if (unmet) [out appendFormat:@"unmet %s: %@\n", table[i].key, unmet];
        else [out appendFormat:@"ok %s\n", table[i].key];
    }
    [out appendFormat:@"arclook-selftest done build=%s tweaks=%lu\n", ARCLOOK_BUILD_ID, count];
    // Only ever a new file, never following a link, so this cannot be pointed
    // at something that already exists.
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd >= 0) {
        NSData *data = [out dataUsingEncoding:NSUTF8StringEncoding];
        (void)write(fd, data.bytes, data.length);
        close(fd);
    }
    exit(0);
}

#pragma mark - Entry point

__attribute__((constructor)) static void ArcLookStart(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:kHostBundleID]) return;

        // Honoured only for a report inside one of arclook's own trial folders.
        const char *selfTest = getenv("ARCLOOK_SELFTEST");
        if (selfTest && selfTest[0] == '/' &&
            [@(selfTest).stringByDeletingLastPathComponent.lastPathComponent hasPrefix:@"trial."])
            RunSelfTestAndExit(selfTest);

        if ([Settings() boolForKey:@"paused"]) { ALLog(@"paused; tweaks are off"); return; }

        unsigned long count = 0;
        const ALTweak *table = Tweaks(&count);
        BOOL anyOn = NO;
        for (unsigned long i = 0; i < count; i++) anyOn = anyOn || IsSwitchedOn(&table[i]);
        if (!anyOn) { DropStaleLaunchRecord(); return; } // nothing switched on: leave Dia exactly as it is

        if (!CrashGuardAllowsTweaks()) return;

        gInstalled = [NSMutableSet set];
        for (unsigned long i = 0; i < count; i++) {
            const ALTweak *tweak = &table[i];
            if (!IsSwitchedOn(tweak)) continue;
            if (strcmp(tweak->key, "paused") == 0) continue; // reserved settings key
            BOOL duplicate = NO;
            for (unsigned long j = 0; j < i; j++) duplicate = duplicate || strcmp(table[j].key, tweak->key) == 0;
            if (duplicate) { ALLog(@"%s is declared twice; the second is ignored", tweak->key); continue; }
            NSString *unmet = UnmetRequirement(tweak);
            if (unmet) { ALLog(@"%s is off: %@ in this Dia", tweak->key, unmet); continue; }
            BOOL installed = NO;
            @try { installed = tweak->install(); }
            @catch (NSException *exception) { ALLog(@"%s failed to install: %@", tweak->key, exception.reason); }
            if (installed) [gInstalled addObject:@(tweak->key)];
            ALLog(@"%s %@", tweak->key, installed ? @"installed" : @"did not install");
        }
    }
}
