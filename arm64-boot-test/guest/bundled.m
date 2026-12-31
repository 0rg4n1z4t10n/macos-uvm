/* uvm-apps list [FOLDER...]        the apps of this system, a line of JSON each
 * uvm-apps test OUT [--again] [--direct] [--also-risky] [NAME...]
 * Opens each app of the system (or those with one of these names or identifiers), looks whether it lives, shows a window, draws, answers and opens a menu, asks it to quit, and writes a line of JSON to OUT/results.jsonl
 * and a picture to OUT/pictures. An app that has a line already is left out, so a run that ended goes on where it was; --again tests it anew. Run it in the session of the user who is logged in.
 * uvm-apps do OUT TASKS [--again] [--direct] [NAME...]
 * Gives each app that TASKS (bundled.txt) names its own small job, with clicks and keys as from a person, and looks at the result: OUT/tasks.jsonl, OUT/pictures/NAME-task.jpg. A job holds only if every "see", "holds" and
 * "title" in it does.
 * uvm-apps looks OUT N NAME        takes N pictures of one app's window in a row and tells from which one on they were empty
 * --direct starts the program itself, where no `open` is, as in recovery. It changes nothing in an app and presses nothing but a menu. */
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <netdb.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
typedef NSMutableDictionary<NSString *, id> Line;

static double now(void) { return CFAbsoluteTimeGetCurrent(); }
static void rest(double s) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, s, false); usleep(1000); }
static NSNumber *ms(double since) { return @((int)((now() - since) * 1000)); }
static NSString *text(id o) { return [o isKindOfClass:[NSString class]] ? o : @""; }
static bool yes(id o) { return ([o isKindOfClass:[NSNumber class]] || [o isKindOfClass:[NSString class]]) && [(NSNumber *)o intValue]; }

/* Where these show no window, that isn't a fault of macOS or ours. */
static NSString *lacking(NSString *name) {
    return @{@"rcd": @"it waits for a remote control and never answers, a part of macOS that has no window",
             @"PIPAgent": @"it shows a window only while another app floats a film",
             @"PeopleMessageService": @"a part of macOS without a window of its own",
             @"BluetoothSetupAssistant": @"the VM has no Bluetooth",
             @"Language Chooser": @"in macOS 11 it waits for the installer's own progress screen, which only runs when macOS is being installed"}[name];
}

/* These end the session, wipe a disk or cover the screen for whatever comes after them. */
static bool risky(NSString *name) {
    return [@[@"Migration Assistant", @"Setup Assistant", @"Erase Assistant", @"ScreenSaverEngine", @"loginwindow", @"Installer Progress", @"Recovery Assistant", @"Rosetta 2 Updater", @"FolderActionsDispatcher"] containsObject:name];
}

static void add_app(NSString *path, NSMutableArray<Line *> *to) {
    bool flat = false;
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if (!info) flat = true, info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
    NSString *program = text(info[@"CFBundleExecutable"]);
    if (!info || !program.length) return;
    Line *a = [Line dictionary];
    a[@"name"] = path.lastPathComponent.stringByDeletingPathExtension, a[@"path"] = path, a[@"id"] = text(info[@"CFBundleIdentifier"]);
    a[@"version"] = text(info[@"CFBundleShortVersionString"]), a[@"build"] = text(info[@"CFBundleVersion"]);
    a[@"program"] = [path stringByAppendingPathComponent:flat ? program : [@"Contents/MacOS" stringByAppendingPathComponent:program]];
    a[@"kind"] = yes(info[@"LSBackgroundOnly"]) ? @"background" : yes(info[@"LSUIElement"]) ? @"agent" : @"app";
    [to addObject:a];
}

static NSArray<Line *> *all_apps(NSArray<NSString *> *folders) {
    NSMutableArray<Line *> *out = [NSMutableArray array];
    NSFileManager *files = [NSFileManager defaultManager];
    for (NSString *f in folders)
        for (NSString *n in [[files contentsOfDirectoryAtPath:f error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *p = [f stringByAppendingPathComponent:n];
            BOOL folder = NO;
            if ([n.pathExtension isEqual:@"app"]) add_app(p, out);
            else if (!n.pathExtension.length && [files fileExistsAtPath:p isDirectory:&folder] && folder && ![f hasSuffix:@"CoreServices"])
                for (NSString *m in [[files contentsOfDirectoryAtPath:p error:NULL] sortedArrayUsingSelector:@selector(compare:)])
                    if ([m.pathExtension isEqual:@"app"]) add_app([p stringByAppendingPathComponent:m], out);
        }
    /* macOS 13 and later show Safari in /Applications as well: one app, and that's the path a person uses. */
    for (NSUInteger i = out.count; i-- > 0; )
        for (NSUInteger k = i; k-- > 0; )
            if (text(out[i][@"id"]).length && [out[i][@"id"] isEqual:out[k][@"id"]] && [out[i][@"name"] isEqual:out[k][@"name"]] && [out[i][@"build"] isEqual:out[k][@"build"]] && [text(out[k][@"path"]) hasPrefix:@"/System/Cryptexes/"]) {
                [out removeObjectAtIndex:k], i--;
                break;
            }
    return out;
}

static NSArray<NSString *> *usual(void) {
    return @[@"/System/Applications", @"/System/Cryptexes/App/System/Applications", @"/Applications", @"/System/Library/CoreServices/Applications", @"/System/Library/CoreServices", @"/System/Installation/CDIS"];
}

/* The part of a path that stays the same behind links: Safari.app/Contents/MacOS/Safari */
static NSString *tail(NSString *app, NSString *program) {
    return [NSString stringWithFormat:@"/%@%s", app.lastPathComponent, program.fileSystemRepresentation + strlen(app.fileSystemRepresentation)];
}

static pid_t running(NSString *end) {
    static pid_t all[8192];
    char path[PROC_PIDPATHINFO_MAXSIZE];
    int n = proc_listallpids(all, sizeof all);
    pid_t found = 0;
    for (int i = 0; i < n && i < 8192; i++)
        if (proc_pidpath(all[i], path, sizeof path) > 0) {
            size_t p = strlen(path), e = strlen(end.fileSystemRepresentation);
            if (p >= e && !strcmp(path + p - e, end.fileSystemRepresentation) && all[i] > found) found = all[i];
        }
    return found;
}

/* Not by its path, which the kernel can fail to tell for a program that runs. */
static int how_it_ended;
static bool alive(pid_t p) { return p > 0 && waitpid(p, &how_it_ended, WNOHANG) != p && (!kill(p, 0) || errno == EPERM); }

/* Programs that end by a fault while an app is tested, whoever started them: in recovery nothing writes crash reports, and launchd keeps no log in macOS 11's. A shader
 * compiler that crashes shows there only as an app without a picture. A program that begins and ends between two looks is missed. */
static NSMutableArray<NSString *> *fallen;
static double fallen_since;

static void *watch_programs(void *unused) {
    (void)unused;
    static pid_t all[8192];
    int queue = kqueue();
    NSMutableDictionary<NSNumber *, NSString *> *names = [NSMutableDictionary dictionary];
    while (queue >= 0) @autoreleasepool {
        int n = proc_listallpids(all, sizeof all);
        for (int i = 0; i < n && i < 8192; i++) {
            char path[PROC_PIDPATHINFO_MAXSIZE] = "";
            if (all[i] <= 0 || all[i] == getpid() || (names[@(all[i])] && ![names[@(all[i])] isEqual:@"xpcproxy"])) continue;
            const bool fresh = !names[@(all[i])];
            proc_pidpath(all[i], path, sizeof path);
            names[@(all[i])] = *path ? @(path).lastPathComponent ?: @"?" : @"?";
            struct kevent one;
            EV_SET(&one, (uintptr_t)all[i], EVFILT_PROC, EV_ADD | EV_CLEAR, NOTE_EXIT | NOTE_EXITSTATUS | NOTE_EXEC, 0, NULL);
            if (fresh) kevent(queue, &one, 1, NULL, 0, NULL);
        }
        struct kevent told[32];
        int got = kevent(queue, NULL, 0, told, 32, &(struct timespec){0, 50000000});
        for (int i = 0; i < got; i++) {
            NSNumber *who = @((pid_t)told[i].ident);
            const int status = (int)told[i].data;
            if (told[i].fflags & NOTE_EXIT) {
                if ((told[i].fflags & NOTE_EXITSTATUS) && WIFSIGNALED(status) && WTERMSIG(status) != SIGKILL && WTERMSIG(status) != SIGTERM && WTERMSIG(status) != SIGPIPE && WTERMSIG(status) != SIGHUP && WTERMSIG(status) != SIGINT)
                    @synchronized (fallen) {
                        [fallen addObject:[NSString stringWithFormat:@"%@ by signal %d after %.1f s", names[who] ?: @"?", WTERMSIG(status), now() - fallen_since]];
                    }
                [names removeObjectForKey:who];
            } else if (told[i].fflags & NOTE_EXEC) names[who] = @"xpcproxy"; /* its name is asked for anew */
        }
    }
    return NULL;
}

static void watch_from_now(void) {
    static bool watches;
    if (!watches) {
        pthread_t t;
        fallen = [NSMutableArray array];
        watches = !pthread_create(&t, NULL, watch_programs, NULL);
    }
    @synchronized (fallen) { [fallen removeObjectsInRange:NSMakeRange(0, fallen.count)], fallen_since = now(); }
}

static void tell_fallen(Line *a) {
    @synchronized (fallen) { if (fallen.count) a[@"fallen"] = [fallen subarrayWithRange:NSMakeRange(0, MIN(6u, fallen.count))]; }
}

static NSArray<NSDictionary *> *on_screen(void) { return CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID)) ?: @[]; }

static CGRect place(NSDictionary *w) {
    CGRect r = CGRectNull;
    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(__bridge NSString *)kCGWindowBounds], &r);
    return r;
}

static NSArray<NSDictionary *> *windows_of(pid_t p, int lowest, int highest) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *w in on_screen()) {
        int layer = [(NSNumber *)w[(__bridge NSString *)kCGWindowLayer] intValue];
        CGRect r = place(w);
        if ([(NSNumber *)w[(__bridge NSString *)kCGWindowOwnerPID] intValue] == p && layer >= lowest && layer <= highest && r.size.width >= 40 && r.size.height >= 40 && [(NSNumber *)w[(__bridge NSString *)kCGWindowAlpha] doubleValue] > 0.05)
            [out addObject:w];
    }
    return out;
}

static NSDictionary *largest(NSArray<NSDictionary *> *of) {
    NSDictionary *best = nil;
    for (NSDictionary *w in of)
        if (!best || place(w).size.width * place(w).size.height > place(best).size.width * place(best).size.height) best = w;
    return best;
}

/* RepairAssistant's window holds nothing itself: what shows there is drawn by others, so its picture is one of the screen. */
static bool of_screen;
static CGImageRef picture(NSDictionary *window) {
    static CGImageRef (*take)(CGRect, uint32_t, uint32_t, uint32_t);
    if (!take) take = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage"); /* not in the headers since macOS 15 */
    if (take && of_screen) return take(place(window), kCGWindowListOptionOnScreenOnly, kCGNullWindowID, 0);
    return take ? take(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)[(NSNumber *)window[(__bridge NSString *)kCGWindowNumber] intValue], kCGWindowImageBoundsIgnoreFraming) : NULL;
}

/* How many colors a picture has, of 4096 kinds, and which share of it is black or clear. */
static int colors(CGImageRef i, int *black, int *clear) {
    int w = (int)CGImageGetWidth(i), h = (int)CGImageGetHeight(i), n = 0, b = 0, c = 0;
    uint32_t *p = calloc((size_t)w * (size_t)h, 4);
    uint8_t seen[4096] = {0};
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef to = p ? CGBitmapContextCreate(p, (size_t)w, (size_t)h, 8, (size_t)w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
    if (to) CGContextDrawImage(to, CGRectMake(0, 0, w, h), i), CGContextRelease(to);
    CFRelease(rgb);
    for (size_t k = 0; p && k < (size_t)w * (size_t)h; k++) {
        uint32_t v = p[k];
        if (v >> 24 < 8) { c++; continue; }
        if (!(v & 0xFFFFFF)) b++;
        uint32_t kind = (v & 0xF0) >> 4 | (v & 0xF000) >> 8 | (v & 0xF00000) >> 12;
        if (!seen[kind]) seen[kind] = 1, n++;
    }
    free(p);
    *black = w * h ? (int)(100.0 * b / w / h) : 0, *clear = w * h ? (int)(100.0 * c / w / h) : 0;
    return n;
}

static id ask(id of, NSString *what, AXError *bad) {
    CFTypeRef v = NULL;
    AXError e = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)of, (__bridge CFStringRef)what, &v);
    if (bad) *bad = e;
    return e ? nil : CFBridgingRelease(v);
}

/* A question that has to be answered first, as a window of its own: an app doesn't quit then, on any Mac. */
static bool asks_something(pid_t p) {
    id app = CFBridgingRelease(AXUIElementCreateApplication(p));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 1);
    NSArray *all = ask(app, @"AXWindows", NULL);
    if ([all isKindOfClass:[NSArray class]])
        for (id w in all) if (yes(ask(w, @"AXModal", NULL)) || [text(ask(w, @"AXSubrole", NULL)) isEqual:@"AXDialog"]) return true;
    return false;
}

/* A first page of the app, as a sheet or as the whole window. */
static bool is_welcome(NSArray<NSString *> *words) {
    for (NSString *w in words)
        for (NSString *b in @[@"Welcome to", @"What\u2019s New in", @"What's New in"]) if ([w hasPrefix:b]) return true;
    return false;
}

/* What the window says and holds, by the names that it gives to screen readers. */
static int read_window(id window, NSMutableArray<NSString *> *words, NSCountedSet *kinds) {
    NSMutableArray *todo = [NSMutableArray array];
    [todo addObject:window];
    int seen = 0;
    double start = now();
    for (NSUInteger at = 0; at < todo.count && seen < 600 && now() - start < 2; at++, seen++) {
        id e = todo[at];
        NSString *role = text(ask(e, @"AXRole", NULL));
        [kinds addObject:role.length ? role : @"?"];
        for (NSString *k in @[@"AXTitle", @"AXValue", @"AXDescription"]) {
            NSString *t = text(ask(e, k, NULL));
            if (t.length && t.length < 200 && words.count < 24 && ![words containsObject:t]) [words addObject:t];
        }
        NSArray *inside = ask(e, @"AXChildren", NULL);
        if ([inside isKindOfClass:[NSArray class]])
            for (id c in inside)
                if (todo.count < 600) [todo addObject:c];
    }
    return seen;
}

static void press(CGKeyCode key) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, key, down);
        if (e) CGEventPost(kCGHIDEventTap, e), CFRelease(e);
        usleep(20000);
    }
}

static NSArray<NSString *> *report_folders(void) {
    const char *home = getenv("HOME");
    return @[[NSString stringWithFormat:@"%s/Library/Logs/DiagnosticReports", home ?: "/var/root"], @"/Library/Logs/DiagnosticReports"];
}

static NSMutableSet<NSString *> *reports(void) {
    NSMutableSet *out = [NSMutableSet set];
    for (NSString *f in report_folders())
        for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:f error:NULL])
            if (![n hasPrefix:@"."] && ([n hasSuffix:@".ips"] || [n hasSuffix:@".crash"] || [n hasSuffix:@".hang"] || [n hasSuffix:@".spin"])) [out addObject:[f stringByAppendingPathComponent:n]];
    return out;
}

/* A report in one line: who, by which signal, and what the system says of it. */
static NSString *told(NSString *report) {
    NSString *all = [NSString stringWithContentsOfFile:report encoding:4 error:NULL];
    NSUInteger end = all ? [all rangeOfString:@"\n"].location : 0;
    if (!all || end >= all.length) return report.lastPathComponent;
    const char *body = all.UTF8String, *line = strchr(body, '\n');
    NSDictionary *d = line ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line + 1 length:strlen(line + 1)] options:0 error:NULL] : nil;
    if (![d isKindOfClass:[NSDictionary class]]) return report.lastPathComponent;
    NSDictionary *x = [d[@"exception"] isKindOfClass:[NSDictionary class]] ? d[@"exception"] : @{}, *t = [d[@"termination"] isKindOfClass:[NSDictionary class]] ? d[@"termination"] : @{};
    return [NSString stringWithFormat:@"%@: %@ %@ %@", text(d[@"procName"]), text(x[@"type"]), text(x[@"signal"]), text(t[@"indicator"])];
}

static int start_program(NSString *app, NSString *program, bool direct, NSString *with, NSString *log, pid_t *pid) {
    posix_spawn_file_actions_t to;
    posix_spawnattr_t how;
    posix_spawn_file_actions_init(&to), posix_spawnattr_init(&how);
    posix_spawn_file_actions_addopen(&to, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&to, 1, log.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    posix_spawn_file_actions_adddup2(&to, 1, 2);
    posix_spawnattr_setflags(&how, POSIX_SPAWN_SETSID);
    char *file = with ? (char *)with.fileSystemRepresentation : NULL;
    char *by_name[] = {"/usr/bin/open", "-F", "-a", (char *)app.fileSystemRepresentation, file, NULL};
    /* UVM_APPS_WATCH=/path/uvm-why: who starts the app instead and says where it falls. */
    char *watch = getenv("UVM_APPS_WATCH"), *watched[] = {watch, "60", (char *)program.fileSystemRepresentation, file, NULL}, **itself = watched + (watch ? 0 : 2);
    int bad = posix_spawn(pid, direct ? itself[0] : by_name[0], &to, &how, direct ? itself : by_name, environ);
    posix_spawn_file_actions_destroy(&to), posix_spawnattr_destroy(&how);
    return bad;
}

/* The app's process, or 0 with a verdict in the line. */
static pid_t opened_app(Line *a, NSString *out, bool direct, NSString *with, double start) {
    NSString *end = tail(a[@"path"], a[@"program"]), *log = [out stringByAppendingPathComponent:@"open.txt"];
    pid_t child = 0, p = 0;
    int status = 0, bad = start_program(a[@"path"], a[@"program"], direct, with, log, &child);
    bool opened = false, gone = false;
    while (!bad && now() - start < 20 && !(p = running(end)) && !gone) {
        if (!opened && waitpid(child, &status, WNOHANG) == child) {
            opened = true;
            if (direct || status) gone = true;
        }
        rest(0.01);
    }
    if (child && !direct && !opened) {
        for (double t = now(); now() - t < 5 && waitpid(child, &status, WNOHANG) != child; ) rest(0.02);
    }
    if (p) a[@"ms to process"] = ms(start);
    else {
        NSString *said = [NSString stringWithContentsOfFile:log encoding:4 error:NULL];
        a[@"verdict"] = @"doesn't start", a[@"note"] = bad ? [NSString stringWithFormat:@"%s", strerror(bad)] : [NSString stringWithFormat:@"status %d: %@", status, said.length > 300 ? [said substringToIndex:300] : said ?: @""];
    }
    return p;
}

/* A sandboxed app may only read a file that somebody hands to it. `open` does that. Without a login there is no `open`, and an Apple event carries the right as well. */
static NSString *hand_over(pid_t p, NSString *file) {
    NSAppleEventDescriptor *e = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEOpenDocuments targetDescriptor:[NSAppleEventDescriptor descriptorWithProcessIdentifier:p]
                                                                        returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    [e setParamDescriptor:[NSAppleEventDescriptor descriptorWithFileURL:[NSURL fileURLWithPath:file]] forKeyword:keyDirectObject];
    NSError *bad = nil;
    [e sendEventWithOptions:NSAppleEventSendWaitForReply timeout:8 error:&bad];
    return bad ? [NSString stringWithFormat:@"the file wasn't taken: %@", bad.localizedDescription] : nil;
}

static void quit_app(Line *a, pid_t p, int patience) {
    double asked = now();
    a[@"asked to quit"] = @([[NSRunningApplication runningApplicationWithProcessIdentifier:p] terminate]);
    while (now() - asked < patience && alive(p)) rest(0.02), waitpid(p, NULL, WNOHANG);
    if (alive(p)) {
        /* As a person would. */
        [[NSRunningApplication runningApplicationWithProcessIdentifier:p] activateWithOptions:3], rest(0.3);
        for (int down = 1; down >= 0; down--) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, 12, down);
            if (e) CGEventSetFlags(e, kCGEventFlagMaskCommand), CGEventPost(kCGHIDEventTap, e), CFRelease(e);
            usleep(30000);
        }
        double pressed = now();
        while (now() - pressed < patience && alive(p)) rest(0.02), waitpid(p, NULL, WNOHANG);
        if (!alive(p)) a[@"note"] = @"quits with Cmd+Q, not when it's asked by another program";
    }
    if (alive(p)) {
        a[@"quits"] = @NO, kill(p, SIGKILL);
        for (double t = now(); now() - t < 2 && alive(p); ) rest(0.02), waitpid(p, NULL, WNOHANG);
    } else a[@"quits"] = @YES, a[@"ms to quit"] = ms(asked);
}

static void tell_reports(Line *a, NSMutableSet<NSString *> *before) {
    NSMutableArray *crashes = [NSMutableArray array];
    for (NSString *r in reports())
        if (![before containsObject:r]) {
            NSString *line = told(r);
            [crashes addObject:line];
            if ([line hasPrefix:[NSString stringWithFormat:@"%@:", text(a[@"program"]).lastPathComponent]]) a[@"verdict"] = @"crashes";
        }
    if (crashes.count) a[@"reports"] = crashes;
}

static void keep_picture(NSDictionary *w, NSString *file) {
    CGImageRef i = w ? picture(w) : NULL;
    NSData *jpeg = i ? [[[NSBitmapImageRep alloc] initWithCGImage:i] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.6}] : nil;
    if (i) CGImageRelease(i);
    [jpeg writeToFile:file atomically:NO];
}

/* A window of a few words on one plain color has few colors, and is drawn all the same. */
static bool shows_text(Line *a) { return [(NSDictionary *)a[@"kinds"] objectForKeyedSubscript:@"AXStaticText"] != nil && [(NSArray *)a[@"words"] count] > 1 && ([(NSNumber *)a[@"black"] intValue] < 50 || [(NSNumber *)a[@"colors"] intValue] > 8); }

#define STILL(what) if (!alive(p) && !a[@"gone after"]) a[@"gone after"] = @what
static void test(Line *a, NSString *out, bool direct) {
    NSString *name = a[@"name"];
    NSMutableSet *before = reports(), *owners = [NSMutableSet set];
    for (NSDictionary *w in on_screen()) [owners addObject:w[(__bridge NSString *)kCGWindowNumber] ?: @0];
    pid_t was = running(tail(a[@"path"], a[@"program"]));
    a[@"was running"] = @(was > 0);
    double start = now();
    pid_t p = opened_app(a, out, direct, nil, start);
    if (p) {
        NSDictionary *w = nil;
        double limit = [a[@"kind"] isEqual:@"app"] ? 12 : 4;
        while (now() - start < limit && alive(p) && !(w = largest(windows_of(p, -20, 24)))) rest(0.02);
        int n = 0, black = 0, clear = 0, looks = 0, last = 0;
        double taken = 0;
        of_screen = false;
        if (w) {
            a[@"ms to window"] = ms(start);
            double seen = now();
            bool drawn = false;
            /* Sizes and contents settle for a moment, so the last look counts, not the first. macOS 11 lets each picture's memory go 5 s later, so 200 MB of them a second are enough. */
            while (now() - seen < 10 && alive(p)) {
                w = largest(windows_of(p, -20, 24)) ?: w;
                CGImageRef i = picture(w);
                double size = i ? (double)CGImageGetWidth(i) * (double)CGImageGetHeight(i) * 4 / 1e6 : 0;
                if (i) n = colors(i, &black, &clear), looks++, taken += size, CGImageRelease(i);
                if (n >= 16) last = looks;
                /* A program started by hand isn't in front, and some draw only then. */
                if (clear > 99 && !a[@"brought to front"] && now() - seen > 1) a[@"brought to front"] = @([[NSRunningApplication runningApplicationWithProcessIdentifier:p] activateWithOptions:3]);
                if (clear > 99 && !of_screen && now() - seen > 5) of_screen = true, a[@"picture"] = @"of the screen";
                if (n >= 16 && !drawn) drawn = true, a[@"ms to picture"] = ms(start);
                if (drawn && now() - seen > 2.5) break;
                rest(fmax(drawn ? 0.25 : 0.05, size / 200));
            }
            w = largest(windows_of(p, -20, 24)) ?: w;
            CGImageRef i = picture(w);
            if (i) n = colors(i, &black, &clear), CGImageRelease(i);
            keep_picture(w, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"pictures/%@.jpg", name]]);
            /* Whether it drew first and its picture was empty later. */
            if (n < 16) a[@"looks"] = [NSString stringWithFormat:@"%d pictures of %.0f MB in all, the last one with something in it was number %d", looks, taken, last];
            a[@"size"] = [NSString stringWithFormat:@"%dx%d", (int)place(w).size.width, (int)place(w).size.height];
            a[@"colors"] = @(n), a[@"black"] = @(black), a[@"clear"] = @(clear), a[@"windows"] = @(windows_of(p, -20, 24).count);
        }

        id app = CFBridgingRelease(AXUIElementCreateApplication(p));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 3);
        AXError e = 0;
        ask(app, @"AXRole", &e);
        if (e == kAXErrorCannotComplete && alive(p)) rest(1), ask(app, @"AXRole", &e);
        a[@"answers"] = @(e);
        STILL("asked");
        bool hangs = e == kAXErrorCannotComplete && alive(p);
        NSArray *front = hangs ? nil : ask(app, @"AXWindows", NULL);
        if ([front isKindOfClass:[NSArray class]] && front.count) {
            NSMutableArray *words = [NSMutableArray array];
            NSCountedSet *kinds = [[NSCountedSet alloc] init];
            a[@"title"] = text(ask(front.firstObject, @"AXTitle", NULL));
            a[@"parts"] = @(read_window(front.firstObject, words, kinds)), a[@"words"] = words;
            NSMutableDictionary *how = [NSMutableDictionary dictionary];
            for (NSString *k in kinds) how[k] = @([kinds countForObject:k]);
            a[@"kinds"] = how;
        }
        STILL("read");
        id bar = hangs ? nil : ask(app, @"AXMenuBar", NULL);
        STILL("bar");
        NSArray *menus = bar ? ask(bar, @"AXChildren", NULL) : nil;
        /* Mail, Notes and Photos quit when their welcome sheet is refused, so no key and no menu then. */
        bool welcome = [(NSDictionary *)a[@"kinds"] objectForKeyedSubscript:@"AXSheet"] != nil || is_welcome(a[@"words"]);
        if ([menus isKindOfClass:[NSArray class]] && menus.count) a[@"menus"] = @(menus.count);
        if (a[@"menus"] && !welcome) {
            [[NSRunningApplication runningApplicationWithProcessIdentifier:p] activateWithOptions:3];
            rest(0.3);
            STILL("activated");
            /* The third is File in most apps and Edit in those without files. One menu that comes late or not at all is a note, none of three a fault. */
            NSUInteger first = menus.count > 2 ? 2 : menus.count - 1;
            for (NSUInteger m = first; m < menus.count && m < first + (direct ? 1 : 3) && !yes(a[@"menu opens"]) && alive(p); m++) {
                AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)menus[m], 0.4f); /* the press answers only once the menu is closed */
                double pressed = now();
                AXUIElementPerformAction((__bridge AXUIElementRef)menus[m], (__bridge CFStringRef)@"AXPress");
                bool shown = false;
                while (now() - pressed < (m == first ? 5 : 3) && !(shown = windows_of(p, kCGPopUpMenuWindowLevel, kCGPopUpMenuWindowLevel).count > 0)) rest(0.03);
                a[@"menu opens"] = @(shown);
                if (shown) a[@"ms to menu"] = ms(pressed);
                else a[@"note"] = [NSString stringWithFormat:@"%@its %@ menu doesn't open", text(a[@"note"]).length ? [a[@"note"] stringByAppendingString:@", "] : @"", text(ask(menus[m], @"AXTitle", NULL))];
                STILL("menu");
                press(53);
                STILL("escape");
                for (double t = now(); now() - t < 1 && windows_of(p, kCGPopUpMenuWindowLevel, kCGPopUpMenuWindowLevel).count; ) rest(0.05);
            }
        }

        /* In recovery the Mac's own menu bar shows the entries and presses them, so there they have to be readable, and none has to open in the VM. */
        if (direct && a[@"menu opens"] && !yes(a[@"menu opens"])) {
            NSUInteger entries = 0;
            for (id m in menus) {
                NSArray *inside = ask(m, @"AXChildren", NULL);
                if ([inside isKindOfClass:[NSArray class]] && inside.count) inside = ask(inside.firstObject, @"AXChildren", NULL);
                if ([inside isKindOfClass:[NSArray class]]) entries += inside.count;
            }
            a[@"menu entries"] = @(entries);
            if (entries > 1) a[@"menu opens"] = nil;
        }

        NSMutableArray *others = [NSMutableArray array];
        for (NSDictionary *o in on_screen())
            if (![owners containsObject:o[(__bridge NSString *)kCGWindowNumber] ?: @0] && [(NSNumber *)o[(__bridge NSString *)kCGWindowOwnerPID] intValue] != p && place(o).size.width >= 40 && place(o).size.height >= 40) {
                NSString *who = text(o[(__bridge NSString *)kCGWindowOwnerName]);
                if (![others containsObject:who]) [others addObject:who];
            }
        if (others.count) a[@"windows of others"] = others;

        bool ended = !alive(p);
        if (ended) {
            rest(0.3);
            NSString *said = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:[out stringByAppendingPathComponent:@"open.txt"]] ?: [NSData data] encoding:NSISOLatin1StringEncoding];
            NSMutableString *kept = [NSMutableString string];
            for (NSString *l in [said componentsSeparatedByString:@"\n"])
                if (![l containsString:@"Keyboard Layouts"] && kept.length < 9000) [kept appendFormat:@"%@\n", l];
            a[@"said"] = kept, a[@"status"] = @(how_it_ended);
        }
        if (!ended && asks_something(p)) a[@"question open"] = @YES;
        if (!ended && !was) quit_app(a, p, 6);
        bool sheet = welcome || yes(a[@"question open"]);
        a[@"verdict"] = ended ? @"ended by itself" : hangs ? @"hangs" : !w ? @"no window" : n < 16 && !(n > 5 && shows_text(a)) ? @"draws nothing" : a[@"quits"] && !yes(a[@"quits"]) ? (sheet ? @"runs, sheet open" : @"doesn't quit") : a[@"menu opens"] && !yes(a[@"menu opens"]) ? (sheet ? @"runs, sheet open" : @"no menu") : @"runs";
    }
    if (lacking(name) && [@[@"no window", @"hangs"] containsObject:a[@"verdict"]]) a[@"verdict"] = @"not testable", a[@"note"] = lacking(name);
    rest(0.7);
    tell_reports(a, before), tell_fallen(a);
    a[@"seconds"] = @((int)(now() - start));
}

/* A person's keys: text as it is, and shortcuts such as cmd+shift+s, return, escape, tab. */
static void type_text(NSString *t) {
    for (NSUInteger i = 0; i < t.length; i++) {
        unichar c = [t characterAtIndex:i];
        for (int down = 1; down >= 0; down--) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, down);
            if (!e) return;
            CGEventKeyboardSetUnicodeString(e, 1, &c), CGEventSetFlags(e, 0), CGEventPost(kCGHIDEventTap, e), CFRelease(e);
            usleep(12000);
        }
    }
}

static bool shortcut(NSString *t) {
    static const struct { const char *name; int code; } keys[] = {{"a", 0}, {"s", 1}, {"d", 2}, {"f", 3}, {"h", 4}, {"g", 5}, {"z", 6}, {"x", 7}, {"c", 8}, {"v", 9}, {"b", 11}, {"q", 12}, {"w", 13}, {"e", 14}, {"r", 15}, {"y", 16},
        {"t", 17}, {"1", 18}, {"2", 19}, {"3", 20}, {"4", 21}, {"6", 22}, {"5", 23}, {"9", 25}, {"7", 26}, {"8", 28}, {"0", 29}, {"o", 31}, {"u", 32}, {"i", 34}, {"p", 35}, {"return", 36}, {"l", 37}, {"j", 38}, {"k", 40}, {"n", 45},
        {"m", 46}, {"tab", 48}, {"space", 49}, {"delete", 51}, {"escape", 53}, {"left", 123}, {"right", 124}, {"down", 125}, {"up", 126}, {"comma", 43}, {"slash", 44}};
    CGEventFlags flags = 0;
    int code = -1;
    for (NSString *k in [t componentsSeparatedByString:@"+"]) {
        if ([k isEqual:@"cmd"]) flags |= kCGEventFlagMaskCommand;
        else if ([k isEqual:@"shift"]) flags |= kCGEventFlagMaskShift;
        else if ([k isEqual:@"option"]) flags |= kCGEventFlagMaskAlternate;
        else if ([k isEqual:@"ctrl"]) flags |= kCGEventFlagMaskControl;
        else for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) if (!strcmp(keys[i].name, k.UTF8String)) code = keys[i].code;
    }
    if (code < 0) return false;
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)code, down);
        if (e) CGEventSetFlags(e, flags), CGEventPost(kCGHIDEventTap, e), CFRelease(e);
        usleep(30000);
    }
    return true;
}

static bool has(id e, NSString *what, bool whole) {
    for (NSString *k in @[@"AXTitle", @"AXDescription", @"AXValue", @"AXIdentifier", @"AXHelp", @"AXPlaceholderValue"]) {
        id v = ask(e, k, NULL);
        NSString *t = [v isKindOfClass:[NSNumber class]] ? [NSString stringWithFormat:@"%@", v] : text(v);
        if (whole ? [t isEqual:what] : [t rangeOfString:what options:NSCaseInsensitiveSearch].location != NSNotFound) return true; /* macOS begins a line with a capital letter by itself */
    }
    return false;
}

/* The first part of the app's windows that has this name or text. */
static id part_with(id app, NSString *what, bool whole, double limit) {
    double start = now();
    do {
        NSMutableArray *todo = [NSMutableArray array];
        id all = ask(app, @"AXWindows", NULL);
        if ([all isKindOfClass:[NSArray class]]) [todo addObjectsFromArray:all];
        for (NSUInteger at = 0; at < todo.count && at < 9000 && now() - start < limit + 3; at++) {
            if (has(todo[at], what, whole)) return todo[at];
            id inside = ask(todo[at], @"AXChildren", NULL);
            if ([inside isKindOfClass:[NSArray class]]) [todo addObjectsFromArray:inside];
        }
        rest(0.1);
    } while (now() - start < limit);
    return nil;
}

static bool click(id e, int times) {
    CFTypeRef at = NULL, size = NULL;
    CGPoint p = {0, 0};
    CGSize s = {0, 0};
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)@"AXPosition", &at);
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)@"AXSize", &size);
    bool good = at && size && AXValueGetValue(at, kAXValueTypeCGPoint, &p) && AXValueGetValue(size, kAXValueTypeCGSize, &s) && s.width > 0 && s.height > 0;
    if (at) CFRelease(at);
    if (size) CFRelease(size);
    p.x += s.width / 2, p.y += s.height / 2;
    for (int k = 0; good && k < 1 + 2 * times; k++) {
        CGEventRef m = CGEventCreateMouseEvent(NULL, k == 0 ? kCGEventMouseMoved : k % 2 ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, p, 0);
        if (m) CGEventSetIntegerValueField(m, kCGMouseEventClickState, (k + 1) / 2), CGEventPost(kCGHIDEventTap, m), CFRelease(m);
        usleep(50000);
    }
    return good;
}

static bool choose(id app, NSArray<NSString *> *names) {
    id at = ask(app, @"AXMenuBar", NULL);
    for (NSUInteger i = 0; i < names.count && at; i++) {
        id found = nil, inside = ask(at, @"AXChildren", NULL);
        if ([inside isKindOfClass:[NSArray class]] && [(NSArray *)inside count] == 1 && [text(ask([(NSArray *)inside firstObject], @"AXRole", NULL)) isEqual:@"AXMenu"]) inside = ask([(NSArray *)inside firstObject], @"AXChildren", NULL);
        if ([inside isKindOfClass:[NSArray class]])
            for (id c in inside) if (!found && [text(ask(c, @"AXTitle", NULL)) isEqual:names[i]]) found = c;
        at = found;
    }
    if (at) AXUIElementPerformAction((__bridge AXUIElementRef)at, (__bridge CFStringRef)@"AXPress");
    return at != nil;
}

static bool holds(NSString *file, NSString *what, double limit) {
    double start = now();
    do {
        NSData *d = [NSData dataWithContentsOfFile:file];
        if (d && (!what.length || memmem(d.bytes, d.length, what.UTF8String, strlen(what.UTF8String)))) return true;
        rest(0.1);
    } while (now() - start < limit);
    return false;
}

static id sheet_of(id app) {
    NSArray *all = ask(app, @"AXWindows", NULL);
    if ([all isKindOfClass:[NSArray class]])
        for (id w in all) {
            NSArray *inside = ask(w, @"AXChildren", NULL);
            if ([inside isKindOfClass:[NSArray class]])
                for (id c in inside) if ([text(ask(c, @"AXRole", NULL)) isEqual:@"AXSheet"]) return c;
        }
    return nil;
}

static id button_in(id of, NSString *name) {
    NSMutableArray *todo = [NSMutableArray array];
    [todo addObject:of];
    for (NSUInteger at = 0; at < todo.count && at < 600; at++) {
        if ([text(ask(todo[at], @"AXRole", NULL)) isEqual:@"AXButton"] && has(todo[at], name, true)) return todo[at];
        id inside = ask(todo[at], @"AXChildren", NULL);
        if ([inside isKindOfClass:[NSArray class]]) [todo addObjectsFromArray:inside];
    }
    return nil;
}

static id welcome_of(id app) {
    NSArray *all = ask(app, @"AXWindows", NULL);
    if ([all isKindOfClass:[NSArray class]])
        for (id w in all) {
            NSMutableArray *words = [NSMutableArray array];
            read_window(w, words, [[NSCountedSet alloc] init]);
            if (is_welcome(words)) return w;
        }
    return nil;
}

/* Welcomes and offers to sign in, each answered as somebody would who only wants to go on. */
static void close_sheets(id app) {
    double start = now(), last = now();
    while (now() - start < 15 && now() - last < 2.5) {
        id s = sheet_of(app) ?: welcome_of(app), b = nil;
        for (NSString *n in s ? @[@"Not Now", @"Set Up Later", @"Skip", @"Later", @"Don\u2019t Allow", @"Continue", @"Get Started", @"Done", @"OK", @"Close", @"Cancel"] : @[]) if (!b) b = button_in(s, n);
        if (b) AXUIElementPerformAction((__bridge AXUIElementRef)b, (__bridge CFStringRef)@"AXPress"), last = now(), rest(1);
        else rest(0.2);
    }
}

/* Another program may have taken the keys, such as a question of the system. */
static void to_front(id app) {
    id v = ask(app, @"AXFrontmost", NULL);
    if ([v isKindOfClass:[NSNumber class]] && [(NSNumber *)v intValue]) return;
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, (__bridge CFStringRef)@"AXFrontmost", kCFBooleanTrue);
    rest(0.5);
}

static bool network(void) {
    struct addrinfo want = {.ai_socktype = SOCK_STREAM}, *all = NULL;
    if (getaddrinfo("www.apple.com", "443", &want, &all)) return false;
    bool good = false;
    for (struct addrinfo *a = all; a && !good; a = a->ai_next) {
        int s = socket(a->ai_family, a->ai_socktype, 0), bad = 0;
        socklen_t n = sizeof bad;
        if (s < 0) continue;
        fcntl(s, F_SETFL, O_NONBLOCK);
        struct pollfd p = {s, POLLOUT, 0};
        good = !connect(s, a->ai_addr, a->ai_addrlen) || (errno == EINPROGRESS && poll(&p, 1, 3000) == 1 && !getsockopt(s, SOL_SOCKET, SO_ERROR, &bad, &n) && !bad);
        close(s);
    }
    freeaddrinfo(all);
    return good;
}

/* A button that opens a sheet answers only once the sheet is closed. */
static bool pressed(id e) {
    AXError how = AXUIElementPerformAction((__bridge AXUIElementRef)e, (__bridge CFStringRef)@"AXPress");
    return !how || how == kAXErrorCannotComplete;
}

/* As a click on it in the Dock: most apps then open the window that they lack. */
static bool open_again(pid_t p) {
    NSString *path = [NSRunningApplication runningApplicationWithProcessIdentifier:p].bundleURL.path;
    const char *words[] = {"/usr/bin/open", path.fileSystemRepresentation, NULL};
    pid_t child;
    int status = -1;
    if (path && !posix_spawn(&child, words[0], NULL, NULL, (char **)words, environ)) waitpid(child, &status, 0);
    return !status;
}

/* One line of an app's job. nil when it went well. */
static NSString *step(NSString *line, id app, pid_t p, bool *checked) {
    NSUInteger gap = [line rangeOfString:@" "].location;
    NSString *verb = gap == NSNotFound ? line : [line substringToIndex:gap], *what = gap == NSNotFound ? @"" : [line substringFromIndex:gap + 1];
    NSArray<NSString *> *two = [what componentsSeparatedByString:@" | "];
    bool good = false, looks = false;
    if ([verb isEqual:@"key"]) to_front(app), good = shortcut(what), rest(0.4);
    else if ([verb isEqual:@"type"]) to_front(app), type_text(what), good = true, rest(0.4);
    else if ([verb isEqual:@"sheets"]) close_sheets(app), good = true;
    else if ([verb isEqual:@"again"]) good = open_again(p), rest(1);
    else if ([verb isEqual:@"wait"]) rest(what.doubleValue), good = true;
    else if ([verb isEqual:@"menu"]) good = choose(app, two), rest(0.5);
    else if ([verb isEqual:@"click"] || [verb isEqual:@"double"] || [verb isEqual:@"press"]) {
        to_front(app);
        id e = part_with(app, what, true, 4) ?: part_with(app, what, false, 0);
        good = e && (![verb isEqual:@"press"] ? click(e, [verb isEqual:@"double"] ? 2 : 1) : pressed(e)), rest(0.5);
    } else if ([verb isEqual:@"maybe"]) { /* a welcome sheet that shows only the first time */
        id e = part_with(app, what, true, 1.5);
        if (e) AXUIElementPerformAction((__bridge AXUIElementRef)e, (__bridge CFStringRef)@"AXPress"), rest(0.8);
        good = true;
    } else if ([verb isEqual:@"see"]) { /* one of these: names differ between versions */
        looks = true;
        double start = now();
        do for (NSString *t in two) if (!good) good = part_with(app, t, false, two.count > 1 ? 0 : 12) != nil; while (!good && now() - start < 12);
    }
    else if ([verb isEqual:@"holds"]) looks = true, good = holds(two[0], two.count > 1 ? two[1] : @"", 8);
    else return [@"not a step: " stringByAppendingString:line];
    if (looks) *checked = true;
    return good ? nil : [NSString stringWithFormat:@"%@%@", alive(p) ? @"" : @"(ended) ", line];
}

/* TASKS: "app NAME", then "file PATH | TEXT" (made before, \\n for a new line), "with PATH" (opened with it) and steps; "network" where the job needs one, "run COMMAND" to make what it opens, "can't REASON" where no program in a test VM can tell. */
static NSDictionary<NSString *, NSArray<NSString *> *> *jobs(NSString *file) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSMutableArray *of = nil;
    for (NSString *l in [[NSString stringWithContentsOfFile:file encoding:4 error:NULL] componentsSeparatedByString:@"\n"]) {
        if (!l.length || [l hasPrefix:@"#"]) continue;
        if ([l hasPrefix:@"app "]) out[[l substringFromIndex:4]] = of = [NSMutableArray array];
        else [of addObject:l];
    }
    return out;
}

static void job(Line *a, NSArray<NSString *> *steps, NSString *out, bool direct) {
    NSMutableSet *before = reports();
    NSString *with = nil, *failed = nil;
    NSMutableArray *todo = [NSMutableArray array];
    for (NSString *l in steps) {
        if ([l hasPrefix:@"can't "]) { a[@"verdict"] = @"not testable", a[@"note"] = [l substringFromIndex:6]; return; }
        if ([l isEqual:@"network"]) {
            if (!network()) { a[@"verdict"] = @"no network"; return; }
        } else if ([l hasPrefix:@"with "]) with = [l substringFromIndex:5];
        else if ([l hasPrefix:@"run "]) {
            pid_t child;
            int status = -1;
            const char *shell[] = {"/bin/sh", "-c", [l substringFromIndex:4].UTF8String, NULL};
            if (!posix_spawn(&child, shell[0], NULL, NULL, (char **)shell, environ)) waitpid(child, &status, 0);
            if (status) { a[@"verdict"] = @"doesn't do its job", a[@"note"] = l; return; }
        } else if ([l hasPrefix:@"file "]) {
            NSArray<NSString *> *two = [[l substringFromIndex:5] componentsSeparatedByString:@" | "];
            const char *t = two.count > 1 ? [[two[1] componentsSeparatedByString:@"\\n"] componentsJoinedByString:@"\n"].UTF8String : "";
            [[NSData dataWithBytes:t length:strlen(t)] writeToFile:two[0] atomically:NO];
        } else [todo addObject:l];
    }
    double start = now();
    pid_t was = running(tail(a[@"path"], a[@"program"])), p = opened_app(a, out, direct, direct ? nil : with, start);
    if (p) {
        bool checked = false;
        if (direct && with) {
            rest(2);
            NSString *bad = hand_over(p, with);
            if (bad) a[@"file"] = bad;
        }
        while (now() - start < 12 && alive(p) && !windows_of(p, -20, 24).count) rest(0.05);
        id app = CFBridgingRelease(AXUIElementCreateApplication(p));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 3);
        [[NSRunningApplication runningApplicationWithProcessIdentifier:p] activateWithOptions:3];
        rest(1);
        for (NSString *l in todo) if ((failed = step(l, app, p, &checked))) break;
        keep_picture(largest(windows_of(p, -20, 24)), [out stringByAppendingPathComponent:[NSString stringWithFormat:@"pictures/%@-task.jpg", a[@"name"]]]);
        a[@"verdict"] = !alive(p) && (failed || !checked) ? @"ended by itself" : failed ? @"doesn't do its job" : checked ? @"does its job" : @"not checked";
        if (failed && alive(p)) {
            /* What was there instead, so that the next version of the job can be right. */
            NSMutableArray *words = [NSMutableArray array], *titles = [NSMutableArray array];
            NSArray *all = ask(app, @"AXWindows", NULL);
            if ([all isKindOfClass:[NSArray class]])
                for (id w in all) [titles addObject:[NSString stringWithFormat:@"%@ \"%@\"", text(ask(w, @"AXSubrole", NULL)), text(ask(w, @"AXTitle", NULL))]];
            id s = sheet_of(app), w = s ?: ([all isKindOfClass:[NSArray class]] ? all.firstObject : nil);
            if (w) read_window(w, words, [[NSCountedSet alloc] init]);
            a[@"windows"] = titles, a[@"words"] = words, a[@"sheet open"] = @(s != nil);
        }
        if (failed) a[@"note"] = failed;
        if (alive(p) && !was) quit_app(a, p, 3);
    }
    rest(0.7);
    tell_reports(a, before), tell_fallen(a);
    for (NSString *x in (NSArray *)a[@"reports"]) if ([x hasPrefix:[a[@"name"] stringByAppendingString:@":"]]) a[@"verdict"] = @"crashes";
    a[@"seconds"] = @((int)(now() - start));
}

static void write_line(FILE *to, NSDictionary *d) {
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:2 error:NULL]; /* keys in order */
    fwrite(j.bytes, 1, j.length, to), fputc('\n', to), fflush(to);
}

/* As uvm-window does it (window/guest.m): without a login the window server shows nothing until it's told to begin, and recovery has the drawings of the dark look only. */
static void begin(void) {
    int (*me)(void) = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSMainConnectionID");
    void (*set)(int) = dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeLegacy");
    int (*show)(void) = dlsym(RTLD_DEFAULT, "SLSInitialEnableOfDisplayUpdates");
    if (me && set && show) me(), set(1), show();
}

/* Takes pictures of one app's window as fast as it can, and counts from which one on they are empty: with macOS 11's graphics drivers a window can look empty after some time. */
static int look_on(NSString *out, int most, NSString *name) {
    for (Line *a in all_apps(usual())) @autoreleasepool {
        if (![a[@"name"] isEqual:name] || ![a[@"kind"] isEqual:@"app"]) continue;
        const double start = now();
        pid_t p = opened_app(a, out, true, nil, start);
        NSDictionary *w = nil;
        while (p && now() - start < 12 && alive(p) && !(w = largest(windows_of(p, -20, 24)))) rest(0.02);
        if (!w) return printf("no window\n"), 1;
        rest(1);
        int first = 0, empty = 0, taken = 0, black = 0, clear = 0, last = 0;
        double mb = 0, until_empty = 0;
        for (; taken < most && alive(p) && now() - start < 40; ) @autoreleasepool {
            CGImageRef i = picture(largest(windows_of(p, -20, 24)) ?: w);
            if (!i) { rest(0.02); continue; }
            const int n = colors(i, &black, &clear);
            taken++, mb += (double)CGImageGetWidth(i) * (double)CGImageGetHeight(i) * 4 / 1e6;
            CGImageRelease(i);
            if (n >= 6) last = taken;
            else if (empty++, !first) first = taken, until_empty = mb;
            rest(0.01);
        }
        rest(3);
        CGImageRef i = picture(largest(windows_of(p, -20, 24)) ?: w);
        const int n = i ? colors(i, &black, &clear) : 0;
        if (i) CGImageRelease(i);
        if (first) printf("%d of %d pictures empty, the first one was number %d after %.0f MB, the last with something in it number %d, %s 3 s later\n", empty, taken, first, until_empty, last, n < 6 ? "still empty" : "drawn again");
        else printf("none of %d pictures empty, %.0f MB\n", taken, mb);
        quit_app(a, p, 3);
        return 0;
    }
    return printf("no such app\n"), 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSMutableArray<NSString *> *named = [NSMutableArray array];
        bool again = false, direct = access("/usr/bin/open", X_OK) != 0, also_risky = false;
        for (int i = 2; i < argc; i++)
            if (!strcmp(argv[i], "--again")) again = true;
            else if (!strcmp(argv[i], "--direct")) direct = true;
            else if (!strcmp(argv[i], "--also-risky")) also_risky = true;
            else [named addObject:[NSString stringWithUTF8String:argv[i]]];
        if (argc > 1 && !strcmp(argv[1], "list")) {
            for (Line *a in all_apps(named.count ? named : usual())) write_line(stdout, a);
            return 0;
        }
        if (argc == 5 && !strcmp(argv[1], "looks")) return mkdir(argv[2], 0755), begin(), look_on([NSString stringWithUTF8String:argv[2]], atoi(argv[3]), [NSString stringWithUTF8String:argv[4]]);
        bool work = argc > 1 && !strcmp(argv[1], "do");
        if (argc < 3 || (!work && strcmp(argv[1], "test")) || named.count < (work ? 2u : 1u)) {
            fprintf(stderr, "uvm-apps list [FOLDER...] | uvm-apps test OUT [--again] [--direct] [--also-risky] [NAME...] | uvm-apps do OUT TASKS [--again] [--direct] [NAME...]\n");
            return 2;
        }
        if (direct) begin();
        NSString *out = named.firstObject, *file = [out stringByAppendingPathComponent:work ? @"tasks.jsonl" : @"results.jsonl"];
        NSDictionary<NSString *, NSArray<NSString *> *> *tasks = work ? jobs(named[1]) : nil;
        [named removeObjectsInRange:NSMakeRange(0, work ? 2 : 1)];
        mkdir(out.fileSystemRepresentation, 0755), mkdir([out stringByAppendingPathComponent:@"pictures"].fileSystemRepresentation, 0755);
        NSMutableSet *done = [NSMutableSet set];
        for (NSString *l in again ? @[] : [[NSString stringWithContentsOfFile:file encoding:4 error:NULL] componentsSeparatedByString:@"\n"] ?: @[]) {
            NSDictionary *d = l.length ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:l.UTF8String length:strlen(l.UTF8String)] options:0 error:NULL] : nil;
            if ([d isKindOfClass:[NSDictionary class]]) [done addObject:text(d[@"path"])];
        }
        FILE *to = fopen(file.fileSystemRepresentation, "a");
        if (!to) return perror(file.fileSystemRepresentation), 1;
        for (Line *a in all_apps(usual())) @autoreleasepool {
            bool wanted = named.count ? [named containsObject:text(a[@"path"])] || [named containsObject:text(a[@"name"])] || [named containsObject:text(a[@"id"])] : work || [a[@"kind"] isEqual:@"app"];
            NSArray<NSString *> *steps = tasks[text(a[@"name"])];
            if (!wanted || (work && !steps) || [done containsObject:text(a[@"path"])]) continue;
            if (!work && risky(a[@"name"]) && !also_risky) a[@"verdict"] = @"left out", a[@"note"] = @"it can end the session or cover the screen: --also-risky, last";
            else {
                printf("%s ... ", text(a[@"name"]).UTF8String), fflush(stdout);
                /* The line says first that the test began: if it takes the system down, the next run goes on after it. */
                a[@"verdict"] = @"the test didn't come back", write_line(to, a);
                watch_from_now();
                if (work) job(a, steps, out, direct);
                else test(a, out, direct);
                printf("%s\n", text(a[@"verdict"]).UTF8String), fflush(stdout);
            }
            write_line(to, a);
        }
        fclose(to);
        return 0;
    }
}
