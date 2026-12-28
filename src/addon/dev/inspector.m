// Dev inspector. Compiled ONLY into development builds (scripts/dev.sh), never
// into a release build. It lets us look at Dia's native views without a
// debugger or screen-recording permission.
//
// It is inert unless ARCLOOK_DEV_DIR is set. When set, it polls
// $ARCLOOK_DEV_DIR/cmd twice a second and runs one command per line:
//   dump               write the view tree of every window to tree.txt
//   snap               write win-<n>.png for every visible window
//   action <selector>  send an action down the responder chain
//   menu               write the main menu with each item's action selector to menu.txt
//   classes <text>     list loaded Objective-C classes whose name contains text
//   methods <class>    list a class's instance methods and ivars
//   item <title>       trigger the main-menu item with this title
//   call <class> <sel> call a one-argument (nil) or no-argument method on the first view of that class
//   click <x> <y> [n]  send a left click (n clicks) at window coordinates of the main window
//   key <chars> [mods] send a key press to the key window; mods is any of c(md) s(hift) o(ption) t(ctrl)
//   activate           bring the dev copy to the front
//   open <url>         hand a URL to the app, as clicking a link in another app would
// After each batch it writes the batch number to ack.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *gDir;
static NSInteger gBatch;

static NSString *ColorString(CGColorRef c) {
    if (!c) return @"-";
    NSColor *n = [[NSColor colorWithCGColor:c] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!n) return @"?";
    return [NSString stringWithFormat:@"#%02X%02X%02X/%.2f", (int)lround(n.redComponent * 255),
            (int)lround(n.greenComponent * 255), (int)lround(n.blueComponent * 255), n.alphaComponent];
}

static void DumpView(NSView *v, int depth, NSMutableString *out) {
    NSRect f = [v convertRect:v.bounds toView:nil];
    [out appendFormat:@"%*s%@ [%.0f,%.0f %.0fx%.0f]", depth * 2, "", NSStringFromClass(v.class),
     f.origin.x, f.origin.y, f.size.width, f.size.height];
    if (v.hidden) [out appendString:@" HIDDEN"];
    if (v.alphaValue < 1) [out appendFormat:@" alpha=%.2f", v.alphaValue];
    CALayer *l = v.layer;
    if (l) {
        if (l.backgroundColor) [out appendFormat:@" bg=%@", ColorString(l.backgroundColor)];
        if (l.cornerRadius > 0) [out appendFormat:@" r=%.1f", l.cornerRadius];
        if (l.borderWidth > 0) [out appendFormat:@" border=%.1f %@", l.borderWidth, ColorString(l.borderColor)];
    }
    if (v.identifier.length) [out appendFormat:@" id=%@", v.identifier];
    if ([v isKindOfClass:NSTextField.class]) {
        NSTextField *t = (NSTextField *)v;
        NSString *s = t.stringValue;
        if (s.length > 60) s = [[s substringToIndex:60] stringByAppendingString:@"…"];
        [out appendFormat:@" text=\"%@\" font=%@ %.1f color=%@", s, t.font.fontName, t.font.pointSize,
         ColorString(t.textColor.CGColor)];
    }
    if ([v isKindOfClass:NSImageView.class]) {
        NSImage *img = ((NSImageView *)v).image;
        if (img.name) [out appendFormat:@" image=%@", img.name];
    }
    NSString *label = v.accessibilityLabel;
    if (label.length && label.length < 60) [out appendFormat:@" ax=\"%@\"", label];
    if (v.gestureRecognizers.count) {
        [out appendString:@" gestures="];
        for (NSGestureRecognizer *g in v.gestureRecognizers) [out appendFormat:@"%@,", NSStringFromClass(g.class)];
    }
    [out appendString:@"\n"];
    for (NSView *s in v.subviews) DumpView(s, depth + 1, out);
}

static void Dump(void) {
    NSMutableString *out = [NSMutableString string];
    for (NSWindow *w in NSApp.windows) {
        [out appendFormat:@"WINDOW %@ title=\"%@\" frame=%@ visible=%d level=%ld style=%lx id=%ld\n",
         NSStringFromClass(w.class), w.title, NSStringFromRect(w.frame), w.visible, (long)w.level,
         (unsigned long)w.styleMask, (long)w.windowNumber];
        NSView *root = w.contentView.superview ?: w.contentView;
        if (root) DumpView(root, 1, out);
    }
    [out writeToFile:[gDir stringByAppendingPathComponent:@"tree.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:nil];
}

static void Snap(void) {
    int n = 0;
    for (NSWindow *w in NSApp.windows) {
        if (!w.visible) continue;
        NSView *root = w.contentView.superview ?: w.contentView;
        if (!root || root.bounds.size.width < 1) continue;
        NSBitmapImageRep *rep = [root bitmapImageRepForCachingDisplayInRect:root.bounds];
        if (!rep) continue;
        [root cacheDisplayInRect:root.bounds toBitmapImageRep:rep];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        [png writeToFile:[gDir stringByAppendingPathComponent:[NSString stringWithFormat:@"win-%d.png", n++]]
              atomically:YES];
    }
}

static void Classes(NSString *needle) {
    NSMutableArray *names = [NSMutableArray array];
    unsigned int count = 0;
    Class *list = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) {
        NSString *name = NSStringFromClass(list[i]);
        if ([name localizedCaseInsensitiveContainsString:needle]) {
            Class sup = class_getSuperclass(list[i]);
            [names addObject:[NSString stringWithFormat:@"%@ : %@", name, sup ? NSStringFromClass(sup) : @"-"]];
        }
    }
    free(list);
    [names sortUsingSelector:@selector(compare:)];
    [[names componentsJoinedByString:@"\n"] writeToFile:[gDir stringByAppendingPathComponent:@"classes.txt"]
                                             atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void Methods(NSString *className) {
    Class c = NSClassFromString(className);
    NSMutableString *out = [NSMutableString string];
    if (!c) { [out appendString:@"no such class\n"]; }
    for (Class k = c; k && k != NSObject.class && k != NSView.class && k != NSViewController.class &&
         k != NSWindow.class && k != NSResponder.class; k = class_getSuperclass(k)) {
        [out appendFormat:@"== %@\n", NSStringFromClass(k)];
        unsigned int n = 0;
        Method *ms = class_copyMethodList(k, &n);
        for (unsigned int i = 0; i < n; i++)
            [out appendFormat:@"  - %s  %s\n", sel_getName(method_getName(ms[i])), method_getTypeEncoding(ms[i]) ?: ""];
        free(ms);
        Ivar *iv = class_copyIvarList(k, &n);
        for (unsigned int i = 0; i < n; i++)
            [out appendFormat:@"  ivar %s  %s\n", ivar_getName(iv[i]), ivar_getTypeEncoding(iv[i]) ?: ""];
        free(iv);
    }
    [out writeToFile:[gDir stringByAppendingPathComponent:@"methods.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:nil];
}

static void DumpMenu(NSMenu *menu, int depth, NSMutableString *out) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isSeparatorItem) continue;
        [out appendFormat:@"%*s%@  action=%@ target=%@ key=%@ mods=%lx%@\n", depth * 2, "", item.title,
         item.action ? NSStringFromSelector(item.action) : @"-",
         item.target ? NSStringFromClass([item.target class]) : @"nil", item.keyEquivalent,
         (unsigned long)item.keyEquivalentModifierMask, item.hidden ? @" HIDDEN" : @""];
        if (item.submenu) DumpMenu(item.submenu, depth + 1, out);
    }
}

static void Menu(void) {
    NSMutableString *out = [NSMutableString string];
    DumpMenu(NSApp.mainMenu, 0, out);
    [out writeToFile:[gDir stringByAppendingPathComponent:@"menu.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:nil];
}

static NSMenuItem *FindMenuItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.title isEqualToString:title] && item.action) return item;
        if (item.submenu) { NSMenuItem *f = FindMenuItem(item.submenu, title); if (f) return f; }
    }
    return nil;
}

static NSView *FindView(NSView *root, Class cls) {
    if ([root isKindOfClass:cls]) return root;
    for (NSView *s in root.subviews) { NSView *f = FindView(s, cls); if (f) return f; }
    return nil;
}

static IMP gMainWindow; // set by quiet mode, which replaces -[NSApplication mainWindow]

static NSWindow *MainBrowserWindow(void) {
    for (NSWindow *w in NSApp.windows)
        if (w.visible && [NSStringFromClass(w.class) isEqualToString:@"Window.PlatformWindow"]) return w;
    // AppKit's own answer, never quiet mode's replacement (which calls back here).
    return gMainWindow ? ((NSWindow *(*)(id, SEL))gMainWindow)(NSApp, @selector(mainWindow)) : NSApp.mainWindow;
}

static void Note(NSString *text) {
    [text writeToFile:[gDir stringByAppendingPathComponent:@"note.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSString *ColorText(CGColorRef c) {
    if (!c) return @"-";
    NSColor *n = [[NSColor colorWithCGColor:c] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!n) return @"?";
    return [NSString stringWithFormat:@"#%02X%02X%02X/%.2f", (int)lround(n.redComponent * 255),
            (int)lround(n.greenComponent * 255), (int)lround(n.blueComponent * 255), n.alphaComponent];
}

static void DumpLayer(CALayer *l, int depth, NSMutableString *out) {
    if (depth > 9) return;
    [out appendFormat:@"%*s%@ [%.0f,%.0f %.1fx%.1f] bg=%@ op=%.2f r=%.1f border=%.1f %@ shadow=%.2f rad=%.0f off=%.0f,%.0f %@%@%@%@%@\n",
     depth * 2, "", NSStringFromClass(l.class), l.frame.origin.x, l.frame.origin.y, l.frame.size.width,
     l.frame.size.height, ColorText(l.backgroundColor), l.opacity, l.cornerRadius, l.borderWidth,
     ColorText(l.borderColor), l.shadowOpacity, l.shadowRadius, l.shadowOffset.width, l.shadowOffset.height,
     l.hidden ? @" HIDDEN" : @"", l.masksToBounds ? @" clips" : @"", l.contents ? @" contents" : @"",
     l.filters.count ? [NSString stringWithFormat:@" filters=%@", l.filters] : @"",
     l.delegate ? [NSString stringWithFormat:@" view=%@", NSStringFromClass([(id)l.delegate class])] : @""];
    if (l.shadowOpacity > 0) [out appendFormat:@"%*s  shadowColor %@ path=%d\n", depth * 2, "", ColorText(l.shadowColor), l.shadowPath != NULL];
    if ([l isKindOfClass:CAGradientLayer.class])
        for (id c in ((CAGradientLayer *)l).colors) [out appendFormat:@"%*s  stop %@\n", depth * 2, "", ColorText((__bridge CGColorRef)c)];
    if ([l isKindOfClass:CAShapeLayer.class])
        [out appendFormat:@"%*s  fill %@ stroke %@\n", depth * 2, "", ColorText(((CAShapeLayer *)l).fillColor), ColorText(((CAShapeLayer *)l).strokeColor)];
    for (CALayer *s in l.sublayers) DumpLayer(s, depth + 1, out);
}

static void Layers(NSString *className) {
    Class cls = NSClassFromString(className);
    NSMutableString *out = [NSMutableString string];
    for (NSWindow *w in NSApp.windows) {
        NSView *root = w.contentView.superview ?: w.contentView;
        NSView *v = cls && root ? FindView(root, cls) : nil;
        if (v.layer) { DumpLayer(v.layer, 0, out); break; }
    }
    if (!out.length) [out appendString:@"no such view\n"];
    [out writeToFile:[gDir stringByAppendingPathComponent:@"layers.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void Call(NSString *arg) {
    NSArray *parts = [arg componentsSeparatedByString:@" "];
    if (parts.count != 2) return;
    Class cls = NSClassFromString(parts[0]);
    SEL sel = NSSelectorFromString(parts[1]);
    NSView *target = nil;
    for (NSWindow *w in NSApp.windows) {
        NSView *root = w.contentView.superview ?: w.contentView;
        if (cls && root && (target = FindView(root, cls))) break;
    }
    if (!target || ![target respondsToSelector:sel]) { Note(@"call: no target\n"); return; }
    if ([parts[1] hasSuffix:@":"]) ((void (*)(id, SEL, id))objc_msgSend)(target, sel, nil);
    else ((void (*)(id, SEL))objc_msgSend)(target, sel);
    Note(@"call: sent\n");
}

static void Click(NSString *arg) {
    NSArray *parts = [arg componentsSeparatedByString:@" "];
    if (parts.count < 2) return;
    NSWindow *w = MainBrowserWindow();
    BOOL queued = NO; // other windows may track the mouse in their own loop, so their events go through the queue
    // "click q x y": through the event queue in the browser window too (for controls that track the mouse themselves).
    if ([parts[0] isEqualToString:@"q"]) { queued = YES; parts = [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)]; if (parts.count < 2) return; }
    // "click @Preferences x y": the first visible window whose class name contains the text.
    if ([parts[0] hasPrefix:@"@"]) {
        for (NSWindow *other in NSApp.windows)
            if (other.visible && [NSStringFromClass(other.class) containsString:[parts[0] substringFromIndex:1]]) { w = other; queued = YES; break; }
        parts = [parts subarrayWithRange:NSMakeRange(1, parts.count - 1)];
        if (parts.count < 2) return;
    }
    NSPoint p = NSMakePoint([parts[0] doubleValue], [parts[1] doubleValue]);
    NSInteger clicks = parts.count > 2 ? [parts[2] integerValue] : 1;
    for (NSInteger i = 1; i <= clicks; i++) {
        for (int up = 0; up < 2; up++) {
            NSEvent *e = [NSEvent mouseEventWithType:up ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
                                            location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                        windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:i pressure:up ? 0 : 1];
            if (queued) [NSApp postEvent:e atStart:NO]; else [NSApp sendEvent:e];
        }
    }
}

static void Key(NSString *arg) {
    NSArray *parts = [arg componentsSeparatedByString:@" "];
    NSString *chars = parts[0];
    if ([chars isEqualToString:@"esc"]) chars = @"\x1b";
    if ([chars isEqualToString:@"return"]) chars = @"\r";
    NSEventModifierFlags mods = 0;
    if (parts.count > 1) {
        NSString *m = parts[1];
        if ([m containsString:@"c"]) mods |= NSEventModifierFlagCommand;
        if ([m containsString:@"s"]) mods |= NSEventModifierFlagShift;
        if ([m containsString:@"o"]) mods |= NSEventModifierFlagOption;
        if ([m containsString:@"t"]) mods |= NSEventModifierFlagControl;
    }
    NSWindow *w = NSApp.keyWindow ?: MainBrowserWindow();
    for (int up = 0; up < 2; up++) {
        NSEvent *e = [NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown location:NSZeroPoint
                                 modifierFlags:mods timestamp:NSProcessInfo.processInfo.systemUptime
                                  windowNumber:w.windowNumber context:nil characters:chars
                   charactersIgnoringModifiers:chars isARepeat:NO keyCode:0];
        [NSApp sendEvent:e];
    }
}

static void ConstraintsOf(NSView *v, NSMutableString *out) {
    [out appendFormat:@"== %@ frame=%@ translates=%d superview=%@\n", NSStringFromClass(v.class), NSStringFromRect(v.frame),
     v.translatesAutoresizingMaskIntoConstraints, NSStringFromClass(v.superview.class)];
    for (NSView *holder = v; holder; holder = holder.superview) {
        for (NSLayoutConstraint *c in holder.constraints) {
            if (c.firstItem != v && c.secondItem != v) continue;
            [out appendFormat:@"  [on %@] %@.%ld %ld %@.%ld *%.2f + %.1f prio=%.0f active=%d\n", NSStringFromClass(holder.class),
             NSStringFromClass([c.firstItem class]), (long)c.firstAttribute, (long)c.relation,
             c.secondItem ? NSStringFromClass([c.secondItem class]) : @"-", (long)c.secondAttribute, c.multiplier, c.constant,
             c.priority, c.active];
        }
        if (holder != v && holder != v.superview) break;
    }
}

static void CollectViews(NSView *root, Class cls, NSMutableArray *into) {
    if ([root isKindOfClass:cls]) [into addObject:root];
    for (NSView *s in root.subviews) CollectViews(s, cls, into);
}

// constraints <class>: constraints touching each view of that class, its direct subviews, and its superview
static void Constraints(NSString *className) {
    NSMutableString *out = [NSMutableString string];
    Class cls = NSClassFromString(className);
    NSMutableArray *views = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows) {
        NSView *root = w.contentView.superview ?: w.contentView;
        if (cls && root) CollectViews(root, cls, views);
    }
    for (NSView *v in views) {
        ConstraintsOf(v, out);
        for (NSView *s in v.subviews) ConstraintsOf(s, out);
        [out appendString:@"----\n"];
    }
    [out writeToFile:[gDir stringByAppendingPathComponent:@"constraints.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// "quiet": lets the dev copy be driven while it stays behind other apps, so
// tests do not take over the screen. Dia asks the app for its key and main
// window; while the dev copy is not the active app those are nil, so the
// browser window is reported in their place. Dev builds only.
static IMP gKeyWindow;
static NSWindow *QuietKeyWindow(id self, SEL _cmd) {
    return ((NSWindow *(*)(id, SEL))gKeyWindow)(self, _cmd) ?: MainBrowserWindow();
}
static NSWindow *QuietMainWindow(id self, SEL _cmd) {
    return ((NSWindow *(*)(id, SEL))gMainWindow)(self, _cmd) ?: MainBrowserWindow();
}
static BOOL QuietYes(id self, SEL _cmd) { return YES; }
static void Quiet(void) {
    if (!gKeyWindow) {
        // Windows also say they are key, so a first click is not swallowed as an activation click.
        class_addMethod(NSClassFromString(@"Preferences.PlatformPreferencesWindow"), @selector(isKeyWindow), (IMP)QuietYes, "c@:");
        class_addMethod(NSClassFromString(@"Preferences.PlatformPreferencesWindow"), @selector(isMainWindow), (IMP)QuietYes, "c@:");
        class_addMethod(NSClassFromString(@"Window.PlatformWindow"), @selector(isKeyWindow), (IMP)QuietYes, "c@:");
        class_addMethod(NSClassFromString(@"Window.PlatformWindow"), @selector(isMainWindow), (IMP)QuietYes, "c@:");
        Method key = class_getInstanceMethod(NSApplication.class, @selector(keyWindow));
        Method main = class_getInstanceMethod(NSApplication.class, @selector(mainWindow));
        gKeyWindow = method_getImplementation(key);
        gMainWindow = method_getImplementation(main);
        method_setImplementation(key, (IMP)QuietKeyWindow);
        method_setImplementation(main, (IMP)QuietMainWindow);
    }
    for (NSWindow *w in NSApp.windows) if (w.visible) [w orderBack:nil];
}

// "ctxmenu <class>": the context menu the first view of that class would show, written to ctxmenu.txt.
// "ctxmenu <class> | <item title>" performs that item instead; "ctxmenu <class>#<n>" takes the n-th view (from 0).
static __weak NSWindow *gFocusedWindow; // window of the view last given focus by the "focus" command

static void ContextMenu(NSString *arg) {
    NSString *pick = nil;
    NSRange bar = [arg rangeOfString:@" | "];
    if (bar.location != NSNotFound) { pick = [arg substringFromIndex:NSMaxRange(bar)]; arg = [arg substringToIndex:bar.location]; }
    NSInteger index = 0;
    NSRange hash = [arg rangeOfString:@"#"];
    if (hash.location != NSNotFound) { index = [[arg substringFromIndex:hash.location + 1] integerValue]; arg = [arg substringToIndex:hash.location]; }
    // "<class>@<title>": the first view of that class whose accessibility title is exactly the text.
    NSString *wanted = nil;
    NSRange at = [arg rangeOfString:@"@"];
    if (at.location != NSNotFound) { wanted = [arg substringFromIndex:at.location + 1]; arg = [arg substringToIndex:at.location]; }
    NSString *className = arg;
    NSWindow *w = MainBrowserWindow();
    NSMutableArray *all = [NSMutableArray array];
    CollectViews(w.contentView.superview ?: w.contentView, NSClassFromString(className), all);
    NSView *v = index < (NSInteger)all.count ? all[index] : nil;
    if (wanted) {
        v = nil;
        for (NSView *each in all) if ([[each accessibilityTitle] isEqualToString:wanted]) { v = each; break; }
    }
    NSMutableString *out = [NSMutableString string];
    if (v) {
        NSPoint p = [v convertPoint:NSMakePoint(NSMidX(v.bounds), NSMidY(v.bounds)) toView:nil];
        NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:p modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber
                                         context:nil eventNumber:0 clickCount:1 pressure:1];
        NSMenu *menu = [v menuForEvent:e];
        [menu update];
        if (menu && pick) {
            NSMenuItem *item = FindMenuItem(menu, pick);
            if (item) { [NSApp sendAction:item.action to:item.target from:item]; [out appendString:@"performed\n"]; }
            else [out appendString:@"no such item\n"];
        } else if (menu) DumpMenu(menu, 0, out); else [out appendString:@"no menu\n"];
    } else [out appendString:@"no such view\n"];
    [out writeToFile:[gDir stringByAppendingPathComponent:@"ctxmenu.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void Poll(void) {
    NSString *path = [gDir stringByAppendingPathComponent:@"cmd"];
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text) return;
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!line.length) continue;
        NSRange sp = [line rangeOfString:@" "];
        NSString *verb = sp.location == NSNotFound ? line : [line substringToIndex:sp.location];
        NSString *arg = sp.location == NSNotFound ? @"" : [line substringFromIndex:sp.location + 1];
        @try {
            if ([verb isEqualToString:@"dump"]) Dump();
            else if ([verb isEqualToString:@"snap"]) Snap();
            else if ([verb isEqualToString:@"action"]) [NSApp sendAction:NSSelectorFromString(arg) to:nil from:nil];
            else if ([verb isEqualToString:@"menu"]) Menu();
            else if ([verb isEqualToString:@"classes"]) Classes(arg);
            else if ([verb isEqualToString:@"methods"]) Methods(arg);
            else if ([verb isEqualToString:@"item"]) {
                NSMenuItem *it = FindMenuItem(NSApp.mainMenu, arg);
                BOOL sent = it && [NSApp sendAction:it.action to:it.target from:it];
                Note([NSString stringWithFormat:@"item %@: found=%d enabled=%d sent=%d\n", arg, it != nil, it.enabled, sent]);
            }
            else if ([verb isEqualToString:@"call"]) Call(arg);
            else if ([verb isEqualToString:@"constraints"]) Constraints(arg);
            else if ([verb isEqualToString:@"layers"]) Layers(arg);
            else if ([verb isEqualToString:@"quiet"]) Quiet();
            else if ([verb isEqualToString:@"press"]) { // "press <class>@<title>": accessibility press on the first such view with that title
                NSRange at = [arg rangeOfString:@"@"];
                if (at.location != NSNotFound) {
                    NSMutableArray *all = [NSMutableArray array]; // every window, so dialogs are reached too
                    for (NSWindow *w in NSApp.windows)
                        CollectViews(w.contentView.superview ?: w.contentView, NSClassFromString([arg substringToIndex:at.location]), all);
                    for (NSView *each in all)
                        if ([[each accessibilityTitle] isEqualToString:[arg substringFromIndex:at.location + 1]]) { [each accessibilityPerformPress]; break; }
                }
            }
            else if ([verb isEqualToString:@"closewin"]) { // "closewin <window id>": close that window, as its close button would
                for (NSWindow *w in NSApp.windows) if (w.windowNumber == arg.integerValue) { [w performClose:nil]; break; }
            }
            else if ([verb isEqualToString:@"ax"]) { // "ax <class>": the accessibility children of the first view of that class
                NSWindow *w = MainBrowserWindow();
                NSView *v = FindView(w.contentView.superview ?: w.contentView, NSClassFromString(arg));
                NSMutableString *out = [NSMutableString string];
                for (id child in [v accessibilityChildren]) {
                    [out appendFormat:@"%@ role=%@ title=%@ label=%@ press=%d selected=%@ value=%@\n", NSStringFromClass([child class]),
                     [child respondsToSelector:@selector(accessibilityRole)] ? [child accessibilityRole] : @"-",
                     [child respondsToSelector:@selector(accessibilityTitle)] ? [child accessibilityTitle] : @"-",
                     [child respondsToSelector:@selector(accessibilityLabel)] ? [child accessibilityLabel] : @"-",
                     [child respondsToSelector:@selector(accessibilityPerformPress)],
                     [child respondsToSelector:@selector(isAccessibilitySelected)] ? @([child isAccessibilitySelected]) : @"-",
                     [child respondsToSelector:@selector(accessibilityValue)] ? [child accessibilityValue] : @"-"];
                }
                Note(out.length ? out : @"none\n");
            }
            else if ([verb isEqualToString:@"hit"]) { // "hit x y": which view a click at that window point would reach
                NSArray *xy = [arg componentsSeparatedByString:@" "];
                NSWindow *w = MainBrowserWindow();
                NSView *root = w.contentView.superview ?: w.contentView;
                NSView *v = xy.count == 2 ? [root hitTest:NSMakePoint([xy[0] doubleValue], [xy[1] doubleValue])] : nil;
                NSMutableString *out = [NSMutableString string];
                for (; v; v = v.superview) [out appendFormat:@"%@ %@\n", NSStringFromClass(v.class), NSStringFromRect(v.frame)];
                Note(out.length ? out : @"nothing\n");
            }
            else if ([verb isEqualToString:@"ctxmenu"]) ContextMenu(arg);
            else if ([verb isEqualToString:@"focus"]) { // "focus <class>": make the first view of that class the first responder (browser window first, then any other window)
                NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
                for (NSWindow *w in NSApp.windows) // an open dialog comes first
                    if (w.visible && [NSStringFromClass([w class]) containsString:@"Dialog"]) [windows addObject:w];
                if (MainBrowserWindow()) [windows addObject:MainBrowserWindow()];
                [windows addObjectsFromArray:NSApp.windows];
                for (NSWindow *w in windows) {
                    NSView *v = FindView(w.contentView.superview ?: w.contentView, NSClassFromString(arg));
                    if (v) { [w makeFirstResponder:v]; gFocusedWindow = w; break; }
                }
            }
            else if ([verb isEqualToString:@"type"]) { // "type <text>": insert text into the first responder of the window last used by "focus"
                id r = (gFocusedWindow ?: MainBrowserWindow()).firstResponder;
                if ([r respondsToSelector:@selector(insertText:replacementRange:)]) [r insertText:arg replacementRange:NSMakeRange(NSNotFound, 0)];
                else if ([r isKindOfClass:[NSTextField class]]) { // a field that would not start editing: set it and report the change as typing would
                    [(NSTextField *)r setStringValue:arg];
                    [[NSNotificationCenter defaultCenter] postNotificationName:NSControlTextDidChangeNotification object:r];
                }
                Note([NSString stringWithFormat:@"type: into %@\n", [r class]]);
            }
            else if ([verb isEqualToString:@"makekey"]) [MainBrowserWindow() makeKeyWindow]; // key inside Dia, without bringing Dia in front of other apps
            else if ([verb isEqualToString:@"activate"]) { [NSApp activateIgnoringOtherApps:YES]; [MainBrowserWindow() makeKeyAndOrderFront:nil]; }
            else if ([verb isEqualToString:@"open"]) {
                id d = NSApp.delegate; NSURL *u = [NSURL URLWithString:arg];
                BOOL can = u && [d respondsToSelector:@selector(application:openURLs:)];
                if (can) [d application:NSApp openURLs:@[u]];
                Note([NSString stringWithFormat:@"open: delegate=%@ sent=%d\n", NSStringFromClass([d class]), can]);
            }
            else if ([verb isEqualToString:@"click"]) Click(arg);
            else if ([verb isEqualToString:@"key"]) Key(arg);
        } @catch (NSException *e) {
            [[NSString stringWithFormat:@"%@: %@\n", line, e] writeToFile:[gDir stringByAppendingPathComponent:@"error.txt"]
                                                               atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    }
    gBatch++;
    [[NSString stringWithFormat:@"%ld\n", (long)gBatch] writeToFile:[gDir stringByAppendingPathComponent:@"ack"]
                                                         atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// Dev probe: logs what Dia passes to and gets back from its page-load call.
static IMP gLoadOrig;
static id ProbeLoad(id self, SEL _cmd, id url, id origin, long long transition, BOOL fromBar, BOOL typedHttp) {
    BOOL popover = NO;
    for (NSWindow *w in NSApp.windows) {
        NSView *root = w.contentView.superview;
        for (NSView *s in root.subviews) if ([NSStringFromClass(s.class) containsString:@"DynamicPopover"]) popover = YES;
        for (NSView *s in w.contentView.subviews) if ([NSStringFromClass(s.class) containsString:@"DynamicPopover"]) popover = YES;
    }
    id r = ((id (*)(id, SEL, id, id, long long, BOOL, BOOL))gLoadOrig)(self, _cmd, url, origin, transition, fromBar, typedHttp);
    NSString *line = [NSString stringWithFormat:@"load url=%@ (%@) origin=%@ transition=%lld fromBar=%d typedHttp=%d -> %@ (%@) popoverMounted=%d\n",
                      url, NSStringFromClass([url class]), origin, transition, fromBar, typedHttp, r, NSStringFromClass([r class]), popover];
    NSString *path = [gDir stringByAppendingPathComponent:@"load.log"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!h) { [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
    else { [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile]; }
    return r;
}

__attribute__((constructor)) static void arclook_dev_inspector(void) {
    const char *dir = getenv("ARCLOOK_DEV_DIR");
    if (!dir) return;
    gDir = [NSString stringWithUTF8String:dir];
    if (getenv("ARCLOOK_DEV_PROBE_LOAD")) {
        Class c = NSClassFromString(@"ArcWebContentsNavigationController");
        Method m = class_getInstanceMethod(c, NSSelectorFromString(@"load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:"));
        if (m) gLoadOrig = method_setImplementation(m, (IMP)ProbeLoad);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) { Poll(); }];
    });
}
