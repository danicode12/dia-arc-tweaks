// ArcLook core: decides which tweaks run, and keeps a broken tweak from
// taking Dia down with it.
//
// Order of events when Dia loads this add-on (before Dia's own main):
//   1. Wrong host process, paused, or safe mode  -> do nothing.
//   2. Self-test requested (ARCLOOK_SELFTEST)     -> report and exit.
//   3. Crash-loop bookkeeping.
//   4. For each tweak that is switched on: check its requirements against
//      this Dia; install it only if every one is met.
#import "ArcLook.h"
#import <mach-o/getsect.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <os/log.h>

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
}

Class ALClass(const char *name) {
    return name ? objc_lookUpClass(name) : Nil;
}

BOOL ALHook(Class cls, SEL sel, IMP replacement, IMP *original) {
    if (!cls || !sel || !replacement || !original) return NO;
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NO;
    const char *types = method_getTypeEncoding(method);
    // Add an override if the method is inherited, so the superclass is untouched.
    if (class_addMethod(cls, sel, replacement, types)) {
        *original = method_getImplementation(method);
        return YES;
    }
    Method own = class_getInstanceMethod(cls, sel);
    *original = method_setImplementation(own, replacement);
    return *original != NULL;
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

#pragma mark - Tweak table

static const ALTweak *Tweaks(unsigned long *count) {
    unsigned long size = 0;
    const ALTweak *table = (const ALTweak *)getsectiondata((const struct mach_header_64 *)&__dso_handle, "__DATA", "__arclook", &size);
    *count = table ? size / sizeof(ALTweak) : 0;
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

// Returns YES if tweaks may run. Records this launch as "in progress"; the
// record is cleared once Dia has stayed up for kHealthyAfter seconds or quits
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

    NSString *unfinished = [NSString stringWithContentsOfFile:launchingPath encoding:NSUTF8StringEncoding error:nil];
    if ([unfinished isEqualToString:identity]) strikes++;
    [@{@"identity": identity, @"count": @(strikes)} writeToFile:strikesPath atomically:YES];

    if (strikes >= kStrikeLimit) {
        [fm removeItemAtPath:launchingPath error:nil];
        ALLog(@"safe mode: Dia did not stay up %ld times with this build; tweaks are off. Run `arclook resume` to try again.", (long)strikes);
        return NO;
    }

    if (![identity writeToFile:launchingPath atomically:YES encoding:NSUTF8StringEncoding error:nil]) return NO;

    void (^markHealthy)(void) = ^{
        [fm removeItemAtPath:launchingPath error:nil];
        [fm removeItemAtPath:strikesPath error:nil];
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kHealthyAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), markHealthy);
    // A normal quit before the timer is not a crash.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) { [fm removeItemAtPath:launchingPath error:nil]; }];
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
    [out writeToFile:@(path) atomically:YES encoding:NSUTF8StringEncoding error:nil];
    exit(0);
}

#pragma mark - Entry point

__attribute__((constructor)) static void ArcLookStart(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:kHostBundleID]) return;

        const char *selfTest = getenv("ARCLOOK_SELFTEST");
        if (selfTest && selfTest[0]) RunSelfTestAndExit(selfTest);

        if ([Settings() boolForKey:@"paused"]) { ALLog(@"paused; tweaks are off"); return; }

        unsigned long count = 0;
        const ALTweak *table = Tweaks(&count);
        BOOL anyOn = NO;
        for (unsigned long i = 0; i < count; i++) anyOn = anyOn || IsSwitchedOn(&table[i]);
        if (!anyOn) return; // nothing switched on: leave Dia exactly as it is

        if (!CrashGuardAllowsTweaks()) return;

        for (unsigned long i = 0; i < count; i++) {
            const ALTweak *tweak = &table[i];
            if (!IsSwitchedOn(tweak)) continue;
            NSString *unmet = UnmetRequirement(tweak);
            if (unmet) { ALLog(@"%s is off: %@ in this Dia", tweak->key, unmet); continue; }
            BOOL installed = NO;
            @try { installed = tweak->install(); }
            @catch (NSException *exception) { ALLog(@"%s failed to install: %@", tweak->key, exception.reason); }
            ALLog(@"%s %@", tweak->key, installed ? @"installed" : @"did not install");
        }
    }
}
