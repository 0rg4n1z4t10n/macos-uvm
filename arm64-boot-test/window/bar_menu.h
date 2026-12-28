/* The menus of the guest's own menu bar in the whole screen. A program of recovery has its menu bar nowhere on the screen, by its own account, so neither a click nor accessibility opens a
 * menu there. A second copy of this program opens the same entries at the same place, and the program that they belong to does what was chosen. */
#include "keys.h"

static NSArray<NSNumber *> *starts_of(NSArray *items) {
    NSMutableArray *out = [NSMutableArray array];
    double at = 10;
    for (id item in items) {
        CGSize s = CGSizeMake(0, 0);
        id size = ax(item, @"AXSize");
        if (size) AXValueGetValue((__bridge AXValueRef)size, kAXValueTypeCGSize, &s);
        [out addObject:@(at)];
        at += s.width;
    }
    [out addObject:@(at)];
    return out;
}

static int under(NSArray<NSNumber *> *starts, double x) {
    for (int i = 0; i + 1 < (int)starts.count; i++) if (x >= starts[(NSUInteger)i].doubleValue && x < starts[(NSUInteger)i + 1].doubleValue) return i;
    return -1;
}

@interface BarMenu : NSObject
@property (strong) NSString *chosen;
@property (strong) NSArray<NSNumber *> *starts;
@property (strong) NSMenu *open;
@property int shown, next;
@end

@implementation BarMenu
- (void)choose:(NSMenuItem *)item { self.chosen = item.representedObject; }
/* The pointer on another title opens that one's menu, as on any Mac. */
- (void)look {
    NSPoint p = NSEvent.mouseLocation;
    if (NSMaxY(NSScreen.mainScreen.frame) - p.y >= bar_height()) return;
    int now = under(self.starts, p.x);
    if (now < 0 || now == self.shown) return;
    self.next = now;
    [self.open cancelTrackingWithoutAnimation];
}

- (NSMenu *)menu:(NSArray<NSDictionary *> *)all at:(NSString *)place {
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
    m.autoenablesItems = NO;
    for (NSUInteger n = 0; n < all.count; n++) {
        NSDictionary *e = all[n];
        if (!e[@"t"]) {
            if (m.numberOfItems && n + 1 < all.count && ![m itemAtIndex:m.numberOfItems - 1].isSeparatorItem) [m addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSString *here = [NSString stringWithFormat:@"%@ %lu", place, (unsigned long)n];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:e[@"t"] action:@selector(choose:) keyEquivalent:@""];
        unsigned short drawn = shortcut_key([e[@"g"] intValue]);
        item.keyEquivalent = drawn ? [NSString stringWithCharacters:&drawn length:1] : [e[@"k"] lowercaseString] ?: @"";
        item.keyEquivalentModifierMask = shortcut_modifiers([e[@"m"] intValue]);
        item.enabled = !e[@"d"];
        item.state = !e[@"s"] ? NSControlStateValueOff : [e[@"s"] isEqual:@"✓"] ? NSControlStateValueOn : NSControlStateValueMixed;
        item.alternate = e[@"a"] != nil;
        item.target = self;
        item.representedObject = [NSString stringWithFormat:@"%@%@", [e[@"t"] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet], here];
        if (e[@"c"]) item.submenu = [self menu:e[@"c"] at:here];
        [m addItem:item];
    }
    return m;
}

- (void)openFor:(pid_t)pid at:(double)x {
    NSArray *items = ax(ax(application_of(pid), @"AXMenuBar"), @"AXChildren");
    self.starts = starts_of(items);
    self.next = under(self.starts, x);
    self.chosen = nil;
    while (self.next >= 0 && self.next < (int)items.count && !self.chosen) {
        self.shown = self.next, self.next = -1;
        id below = [ax(items[(NSUInteger)self.shown], @"AXChildren") firstObject];
        self.open = [self menu:below ? entries(below, 1) : @[] at:[NSString stringWithFormat:@" %d", self.shown]];
        if (!self.open.numberOfItems) break;
        NSTimer *t = [NSTimer timerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *timer) { (void)timer, [self look]; }];
        [NSRunLoop.currentRunLoop addTimer:t forMode:@"NSEventTrackingRunLoopMode"];
        [self.open popUpMenuPositioningItem:nil atLocation:NSMakePoint(self.starts[(NSUInteger)self.shown].doubleValue, NSMaxY(NSScreen.mainScreen.frame) - bar_height() - 6) inView:nil];
        [t invalidate];
    }
    printf("%s\n", self.chosen.UTF8String ?: "-");
    fflush(stdout);
}
@end

/* Reads "PID X" for each click and answers with the entry that was chosen, or "-". */
static int serve_menus(void) {
    static BarMenu *bar;
    static bool busy;
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyProhibited;
    bar = [BarMenu new];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        char line[64];
        int pid;
        double x;
        while (fgets(line, sizeof line, stdin)) {
            if (sscanf(line, "%d %lf", &pid, &x) != 2) continue;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (busy) return;
                busy = true;
                [bar openFor:pid at:x];
                busy = false;
            });
        }
        exit(0);
    });
    [app run];
    return 0;
}

static const char *own_path;
static FILE *to_menus;
static _Atomic bool menu_open;

static bool start_menus(void) {
    if (to_menus) return true;
    int in[2], out[2];
    posix_spawn_file_actions_t files;
    char *argv[] = {(char *)own_path, "--menus", NULL};
    extern char **environ;
    pid_t child;
    if (pipe(in)) return false;
    if (pipe(out)) return close(in[0]), close(in[1]), false;
    posix_spawn_file_actions_init(&files);
    posix_spawn_file_actions_adddup2(&files, in[0], 0);
    posix_spawn_file_actions_adddup2(&files, out[1], 1);
    for (int i = 0; i < 2; i++) posix_spawn_file_actions_addclose(&files, in[i]), posix_spawn_file_actions_addclose(&files, out[i]);
    int bad = posix_spawn(&child, own_path, &files, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&files);
    close(in[0]), close(out[1]);
    if (bad) return close(in[1]), close(out[0]), fprintf(stderr, "the menus' program didn't start: %d\n", bad), false;
    fcntl(in[1], F_SETFD, FD_CLOEXEC), fcntl(out[0], F_SETFD, FD_CLOEXEC);
    to_menus = fdopen(in[1], "w");
    FILE *from = fdopen(out[0], "r");
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        char *line = NULL;
        size_t room = 0;
        ssize_t n;
        while ((n = getline(&line, &room, from)) > 0) @autoreleasepool {
            line[n - 1] = 0;
            menu_open = false;
            pid_t front = program;
            dispatch_async(menus, ^{ AXUIElementSetAttributeValue((__bridge AXUIElementRef)application_of(front), (__bridge CFStringRef)@"AXFrontmost", kCFBooleanTrue); });
            if (strcmp(line, "-")) choose(front, @(line), false);
        }
        menu_open = false, to_menus = NULL;
        fclose(from);
    });
    return true;
}

/* True if this event opens a menu of the bar and goes no further. */
static bool bar_click(int type, CGPoint p) {
    static bool pressed;
    if (type != kCGEventLeftMouseDown) {
        bool ours = pressed && p.y < bar_height() && (type == kCGEventLeftMouseUp || type == kCGEventLeftMouseDragged);
        if (type == kCGEventLeftMouseUp) pressed = false;
        return ours && type == kCGEventLeftMouseUp;
    }
    pressed = false;
    if (!whole || !bar_shows || p.y >= bar_height() || menu_open || !program || !start_menus()) return false;
    pressed = menu_open = true;
    fprintf(to_menus, "%d %.1f\n", program, p.x);
    fflush(to_menus);
    return true;
}
