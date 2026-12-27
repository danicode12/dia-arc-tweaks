// Tweaks used only by tests/run.sh. Never part of a normal build.
#import "ArcLook.h"

static void Mark(const char *name) {
    const char *dir = getenv("ARCLOOK_TEST_OUT");
    if (!dir) return;
    [@"installed\n" writeToFile:[@(dir) stringByAppendingPathComponent:@(name)] atomically:YES
                       encoding:NSUTF8StringEncoding error:nil];
}

static const ALRequirement kGoodNeeds[] = {{"NSView", "layout", NULL}};
static BOOL InstallGood(void) { Mark("testGood"); return YES; }
AL_TWEAK(testGood, "Test: good", "Requirements met; installs.", kGoodNeeds, InstallGood)

static const ALRequirement kUnmetNeeds[] = {{"ArcLookNoSuchClass", NULL, NULL}};
static BOOL InstallUnmet(void) { Mark("testUnmet"); return YES; }
AL_TWEAK(testUnmet, "Test: unmet", "Requirement missing; must never install.", kUnmetNeeds, InstallUnmet)

static const ALRequirement kShapeNeeds[] = {{"NSView", "layout", "q16@0:8"}};
static BOOL InstallShape(void) { Mark("testShape"); return YES; }
AL_TWEAK(testShape, "Test: changed shape", "Method has a different signature; must never install.", kShapeNeeds, InstallShape)

static const ALRequirement kThrowNeeds[] = {{"NSView", NULL, NULL}};
static BOOL InstallThrow(void) { [NSException raise:@"ArcLookTest" format:@"boom"]; return YES; }
AL_TWEAK(testThrow, "Test: throws", "Throws while installing; must be contained.", kThrowNeeds, InstallThrow)

static BOOL InstallCrash(void) { Mark("testCrash"); abort(); }
AL_TWEAK(testCrash, "Test: crashes", "Kills Dia at launch; safe mode must stop it.", kThrowNeeds, InstallCrash)
