#pragma once
/* The Mac's Dock has an entry for each program, not for each window, and its name, menu and windows are those of that program. So each app of the guest gets a program of its own on
 * the Mac: this one runs the VM, and starts itself once more, out of a small app folder with the right name, for every app that has a Dock icon. That one hears the guest's lines from
 * here, answers here, and gets each picture of the screen through a Mach port, so nothing is copied. macOS itself starts it, as from a click in the Dock, so it bounces there until it
 * says that it has started, which it does with its first window. */
#include "name.h"
#include <mach/mach.h>
#include <poll.h>
#include <servers/bootstrap.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>

NSString *(*windows_folder)(NSString *name);
bool windows_apart;
const char *windows_first;
#define WHOLE -2 /* in place of an app's number: the program that shows the whole screen */

@interface Beside : NSObject { @public pid_t app, program; int fd; mach_port_t frames; bool active, behind, ended; double since; NSString *name, *icon, *menus; NSMutableString *waiting; } @end
@implementation Beside @end
static NSMutableDictionary<NSNumber *, Beside *> *besides; /* by the app's number in the guest, only on the main thread */
static Beside *first; /* started before the VM, and waits for its app */
static pid_t front_app; /* the one in front in the guest */
static NSMutableDictionary<NSNumber *, NSNumber *> *has_place; /* by app: whether it has a Dock icon there */
static NSMutableDictionary<NSString *, NSString *> *standing; /* the last lines that a program that starts later has to know */
static NSArray<NSString *> *last_list;

typedef struct { mach_msg_header_t h; mach_msg_body_t b; mach_msg_port_descriptor_t port; } port_message;

static void tell_one(Beside *b, NSString *line) {
    if (b->fd < 0) return [b->waiting appendString:line];
    dispatch_async(sender, ^{
        const char *s = line.UTF8String;
        for (size_t left = strlen(s); left;) {
            ssize_t n = write(b->fd, s, left);
            if (n <= 0) return;
            s += n, left -= (size_t)n;
        }
    });
}
static void tell_all(NSString *line) { for (Beside *b in besides.allValues) tell_one(b, line); }

static bool send_port(mach_port_t to, mach_port_t what, mach_msg_type_name_t how) {
    port_message m = {{MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, MACH_MSGH_BITS_COMPLEX), sizeof m, to, 0, 0, 1}, {1}, {what, 0, 0, how, MACH_MSG_PORT_DESCRIPTOR}};
    return !mach_msg(&m.h, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof m, 0, 0, 0, 0);
}

/* A program that is busy gets no more than a few pictures ahead, but always the newest one in the end. */
static void frame_to(Beside *b) {
    if (!screen || !b->frames) return;
    mach_port_t p = IOSurfaceCreateMachPort(screen);
    if (!p || send_port(b->frames, p, MACH_MSG_TYPE_MOVE_SEND)) return;
    mach_port_deallocate(mach_task_self(), p);
    if (b->behind) return;
    b->behind = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30000000), dispatch_get_main_queue(), ^{ b->behind = false; frame_to(b); });
}
static void frame_to_all(void) { for (Beside *b in besides.allValues) frame_to(b); }

static mach_port_t next_port(mach_port_t from, mach_msg_timeout_t ms) {
    struct { port_message m; mach_msg_trailer_t t; char room[64]; } in;
    if (mach_msg(&in.m.h, MACH_RCV_MSG | (ms ? MACH_RCV_TIMEOUT : 0), 0, sizeof in, from, ms, 0)) return 0;
    return in.m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX ? in.m.port.name : 0;
}

/* The Mac gives the front to another program only if the one that has it agrees. */
static void yield_to(pid_t program) {
    id app = [NSRunningApplication runningApplicationWithProcessIdentifier:program];
    if (app && [NSApp respondsToSelector:@selector(yieldActivationToApplication:)]) [NSApp yieldActivationToApplication:app];
}

/* When another app comes to the front in the guest and one of ours is in front on the Mac, that app's program follows. */
static void follow_front(pid_t app) {
    if (app == front_app) return;
    Beside *now = besides[@(app)], *before = nil;
    for (Beside *b in besides.allValues) if (b->active) before = b;
    front_app = app;
    if (whole_on || (!before && !NSApp.isActive) || (now ? now->active : NSApp.isActive)) return;
    note([NSString stringWithFormat:@"app %d is in front in the guest", app]);
    pid_t to = now ? now->program : getpid();
    if (before) tell_one(before, [NSString stringWithFormat:@"mac yield %d\n", to]);
    else yield_to(to);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60000000), dispatch_get_main_queue(), ^{
        if (front_app != app) return;
        if (now) tell_one(now, @"mac front\n");
        else [NSApp activateIgnoringOtherApps:YES];
    });
}

static void new_beside(pid_t app, NSString *name);

/* Without a program of its own an app's windows show here, as well as they can. */
static void gone_beside(Beside *b) {
    if (first == b) first = nil;
    if (besides[@(b->app)] != b) return;
    bool never = b->fd < 0;
    note([NSString stringWithFormat:@"the program for app %d %s", b->app, never ? "didn't start" : "ended"]);
    [besides removeObjectForKey:@(b->app)];
    if (b->frames) mach_port_deallocate(mach_task_self(), b->frames), b->frames = 0;
    if (!never) dispatch_async(sender, ^{ close(b->fd); });
    if (b->app == WHOLE) {
        if (whole_on) return set_whole(false);
        if (!never) return;
        whole_apart = false, windows_apart = false;
        NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
        set_whole(true);
        windows_apart = true;
        return;
    }
    if (!b->ended && !never && CFAbsoluteTimeGetCurrent() - b->since > 5) {
        new_beside(b->app, b->name);
        for (NSString *l in @[b->icon ?: @"", b->menus ?: @""]) if (l.length) tell_one(besides[@(b->app)], l);
        return;
    }
    if (b->ended) return;
    if (own_app < 0) {
        own_app = b->app;
        for (NSString *l in @[b->icon ?: @"", b->menus ?: @""]) if (l.length) take_line([l substringToIndex:l.length - 1], b->app, true);
    }
    has_place[@(b->app)] = @NO;
    if (last_list) take_list(last_list, points);
}

static bool shown_elsewhere(pid_t app) {
    if (besides[@(app)]) return true;
    return windows_apart && app != own_app && (!has_place[@(app)] || has_place[@(app)].boolValue);
}

/* What the program of another app asks of this one, else it's for the guest. */
static void from_beside(Beside *b, NSString *line) {
    int w, h;
    if ([line hasPrefix:@"clip "] && clip_never()) return;
    if (![line hasPrefix:@"mac "]) return say_to_guest([line stringByAppendingString:@"\n"]);
    if ([line isEqual:@"mac whole"]) return set_whole(true);
    if ([line isEqual:@"mac whole 0"]) return set_whole(false);
    if ([line isEqual:@"mac whole 1"]) return whole_apart = true, set_whole(true);
    double at;
    int picture, used = 0;
    if (sscanf(line.UTF8String, "mac said %lf %d %n", &at, &picture, &used) == 2 && used) {
        if (windows_said) windows_said(at, line.UTF8String + used, picture);
        return;
    }
    if ([line isEqual:@"mac kill"]) return (void)kill(getpid(), SIGTERM);
    if ([line hasPrefix:@"mac active "]) return (void)(b->active = [line hasSuffix:@"1"]);
    if (sscanf(line.UTF8String, "mac resize %d %d", &w, &h) != 2 || !windows_resize) return;
    int dots = home_screen().backingScaleFactor > 1 ? 2 : 1;
    fitted = CGSizeMake(w / dots, h / dots);
    windows_resize(w, h);
}

static bool socket_at(NSString *path, struct sockaddr_un *a) {
    const char *p = path.fileSystemRepresentation;
    *a = (struct sockaddr_un){.sun_family = AF_UNIX};
    return strlen(p) < sizeof a->sun_path && strcpy(a->sun_path, p);
}

/* As from a click in the Dock, or without macOS's help and then without the bouncing. */
static bool launch(NSString *program, NSString *path, bool by_macos, bool behind, pid_t *pid) {
    extern char **environ;
    NSString *folder = program.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent, *us = [NSString stringWithFormat:@"%d", getpid()];
    if (by_macos && ![folder.pathExtension isEqual:@"app"]) return false;
    const char *opened[] = {"/usr/bin/open", behind ? "-gn" : "-n", folder.fileSystemRepresentation, "--args", "--app", path.fileSystemRepresentation, us.UTF8String, NULL};
    const char *direct[] = {program.fileSystemRepresentation, "--app", path.fileSystemRepresentation, us.UTF8String, NULL}, **argv = by_macos ? opened : direct;
    posix_spawnattr_t a;
    posix_spawn_file_actions_t f;
    posix_spawnattr_init(&a);
    posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawn_file_actions_init(&f);
    for (int i = 0; i < 3; i++) posix_spawn_file_actions_adddup2(&f, i, i);
    pid_t new = 0;
    int bad = posix_spawn(&new, argv[0], &f, &a, (char **)(uintptr_t)argv, environ), status = 0;
    posix_spawnattr_destroy(&a);
    posix_spawn_file_actions_destroy(&f);
    if (bad) return false;
    if (!by_macos) return *pid = new, true;
    waitpid(new, &status, 0);
    return !status;
}

static int accepted(int listener, int ms) {
    struct pollfd p = {.fd = listener, .events = POLLIN};
    return poll(&p, 1, ms) == 1 ? accept(listener, NULL, NULL) : -1;
}

/* PATH is that of a program that was started already, or NULL. */
static void start_beside(Beside *b, NSString *path, bool behind) {
    static _Atomic int count;
    pid_t child = 0;
    mach_port_t hello = 0, frames = 0;
    struct sockaddr_un at;
    int listener = -1, fd = -1;
    bool there = path != nil;
    NSString *program = !there && windows_folder ? windows_folder(b->name) : nil;
    path = path ?: [NSTemporaryDirectory() stringByAppendingFormat:@"uvm-%d-%d", getpid(), ++count];
    if ((there || program) && socket_at(path, &at) && !bootstrap_check_in(bootstrap_port, path.lastPathComponent.UTF8String, &hello) && (listener = socket(AF_UNIX, SOCK_STREAM, 0)) >= 0) {
        fcntl(listener, F_SETFD, FD_CLOEXEC);
        unlink(at.sun_path);
        if (!bind(listener, (struct sockaddr *)&at, sizeof at) && !chmod(at.sun_path, 0600) && !listen(listener, 1)) {
            if (there || launch(program, path, true, behind, NULL)) fd = accepted(listener, 10000);
            if (fd < 0 && !there && launch(program, path, false, false, &child)) fd = accepted(listener, 5000);
        }
        unlink(at.sun_path);
    }
    if (listener >= 0) close(listener);
    if (fd >= 0) frames = next_port(hello, 5000);
    if (hello) mach_port_mod_refs(mach_task_self(), hello, MACH_PORT_RIGHT_RECEIVE, -1);
    if (!frames) {
        printf("%s gets no program of its own on this Mac%s\n", b->name.UTF8String, fd < 0 ? "" : ", since no pictures reach it");
        if (child) kill(child, SIGKILL), waitpid(child, NULL, 0);
        if (fd >= 0) close(fd);
        return dispatch_async(dispatch_get_main_queue(), ^{ gone_beside(b); });
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    socklen_t size = sizeof b->program;
    getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &b->program, &size);
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    dispatch_async(dispatch_get_main_queue(), ^{
        b->fd = fd, b->frames = frames;
        tell_one(b, b->waiting);
        b->waiting = nil;
        if (!b->since) b->since = CFAbsoluteTimeGetCurrent(), show_switch();
        if (front_app == b->app && NSApp.isActive) yield_to(b->program);
        frame_to(b);
    });
    FILE *in = fdopen(dup(fd), "r");
    char *line = NULL;
    size_t room = 0;
    while (in && getline(&line, &room, in) > 0) @autoreleasepool {
        NSString *l = [@(line) ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
        dispatch_async(dispatch_get_main_queue(), ^{ from_beside(b, l); });
    }
    if (in) fclose(in);
    free(line);
    if (child) waitpid(child, NULL, 0);
    dispatch_async(dispatch_get_main_queue(), ^{ gone_beside(b); });
}

static NSString *list_again(void) {
    return !last_list ? @"" : [NSString stringWithFormat:@"windows %lu %.0f %.0f\n%@%s", (unsigned long)last_list.count, points.width, points.height, [last_list componentsJoinedByString:@"\n"], last_list.count ? "\n" : ""];
}

/* What a program of ours has to know to begin with. */
static void give_app(Beside *b, pid_t app) {
    besides[@(b->app = app)] = b;
    if (!clip_never()) tell_one(b, @"mac clip\n");
    if (app == WHOLE) tell_one(b, list_again());
    tell_one(b, [NSString stringWithFormat:@"mac app %d %d\n", app, b == first]);
    for (NSString *l in standing.allValues) tell_one(b, l);
    if (app != WHOLE) tell_one(b, list_again());
}

static void new_beside(pid_t app, NSString *name) {
    Beside *b = [Beside new];
    bool behind = !NSApp.isActive && app != WHOLE;
    for (Beside *o in besides.allValues) if (o->active) behind = false;
    b->fd = -1, b->name = name;
    b->waiting = [NSMutableString string];
    note([NSString stringWithFormat:@"%@, app %d, gets a program of its own", name, app]);
    if (NSApp.isActive) front_app = 0; /* it comes to the front with its first window */
    give_app(b, app);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ start_beside(b, nil, behind); });
}

static void first_beside(NSString *path) {
    Beside *b = first = [Beside new];
    besides = besides ?: [NSMutableDictionary dictionary];
    b->fd = -1, b->name = @"The first app";
    b->waiting = [NSMutableString string];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ start_beside(b, path, false); });
}

static bool ask_whole(void) {
    if (!windows_apart) return false;
    besides = besides ?: [NSMutableDictionary dictionary];
    if (!besides[@WHOLE]) new_beside(WHOLE, @"macOS VM");
    return true;
}
static void end_whole(void) {
    whole_apart = false;
    Beside *b = besides[@WHOLE];
    if (b) b->ended = true, tell_one(b, @"mac end\n");
    if (besides[@(front_app)]) tell_one(besides[@(front_app)], @"mac front\n");
}

/* Whether another program shows what LINE is about, which then has got it. OWNER is the app that the line belongs to, 0 for none; SHOWN is false for one that has no Dock icon on a Mac. */
static bool is_for_another(NSString *line, pid_t owner, bool shown) {
    static const char *const every[] = {"pointer ", "bar ", "mask ", "full ", "away ", "back "};
    if (nobody_looks) return true;
    if (mine) return false;
    besides = besides ?: [NSMutableDictionary dictionary];
    has_place = has_place ?: [NSMutableDictionary dictionary];
    for (int i = 0; i < 6; i++) {
        if (![line hasPrefix:@(every[i])]) continue;
        standing = standing ?: [NSMutableDictionary dictionary];
        NSString *all = [line stringByAppendingString:@"\n"];
        if (i < 2) standing[[line isEqual:@"bar shows"] ? line : @(every[i])] = all;
        tell_all(all);
        return false;
    }
    if ([line hasPrefix:@"clip "] && clip_never()) return true;
    Beside *b = besides[@([line hasPrefix:@"clip "] ? front_app : owner)];
    bool icon = [line hasPrefix:@"icon "], ends = [line hasPrefix:@"icon - "];
    if (icon && owner && ends) [has_place removeObjectForKey:@(owner)];
    else if (icon && owner && !b && owner != own_app) has_place[@(owner)] = @(shown);
    if (b && ends) return b->ended = true, tell_one(b, @"mac end\n"), true;
    if (!b && owner && icon && !ends) {
        if (own_app >= 0 && (!own_app || no_app)) own_app = owner;
        else if (owner != own_app && !shown) {
            if (last_list) take_list(last_list, points);
            return true;
        }
        else if (owner != own_app && windows_folder && besides.count < 16) {
            NSString *name = [line componentsSeparatedByString:@" "][1].stringByRemovingPercentEncoding;
            if (first) first->name = name, give_app(first, owner), first = nil;
            else new_beside(owner, plain_name(name.UTF8String) ? name : @"App");
            b = besides[@(owner)];
        }
    }
    if (!b) return owner && own_app && owner != own_app && !([line hasPrefix:@"pane "] && !shown_elsewhere(owner));
    if (icon) b->icon = [line stringByAppendingString:@"\n"];
    if ([line hasPrefix:@"menus "]) b->menus = [line stringByAppendingString:@"\n"];
    return tell_one(b, [line stringByAppendingString:@"\n"]), true;
}

/* From here on: the program for one app. */
static mach_port_t my_frames;

static void *frames_come(void *arg) {
    quick_thread();
    for (;;) @autoreleasepool {
        mach_port_t p = next_port(my_frames, 0);
        IOSurfaceRef s = p ? IOSurfaceLookupFromMachPort(p) : NULL;
        if (p) mach_port_deallocate(mach_task_self(), p);
        if (s) windows_frame(s), CFRelease(s);
    }
    return arg;
}

static void ask_resize(int w, int h) { say([NSString stringWithFormat:@"mac resize %d %d\n", w, h]); }

static int ask_shown(int from, NSString *folder) {
    int asked = 0;
    for (Beside *b in besides.allValues) if (b->fd >= 0) tell_one(b, [NSString stringWithFormat:@"mac shown %d %@\n", from + asked++ * SHOWN_MOST / 4, folder]);
    return asked;
}

static bool started; /* as far as the Dock is concerned */

static void become(pid_t app, bool before) {
    mine = app, first_of_all = before;
    if (app != WHOLE) return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{ started = true; });
    whole_on = started = true;
    whole = new_whole();
    app_name = whole.title;
    NSApp.mainMenu = menu_now();
    [(WholeView *)whole.contentView show];
    [whole makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    say(@"mac whole 1\n");
    fit_screen();
}

static void from_first(NSString *line) {
    if ([line hasPrefix:@"mac yield "]) return yield_to([line substringFromIndex:10].intValue);
    if ([line isEqual:@"mac end"]) windows_end(), _exit(0);
    if ([line isEqual:@"mac front"]) return [NSApp activateIgnoringOtherApps:YES];
    if ([line isEqual:@"mac clip"]) return clip_given = true, clip_watch();
    int app, before, number;
    if (sscanf(line.UTF8String, "mac shown %d", &number) == 1) return shown_from(number, [line substringFromIndex:[line rangeOfString:@"/"].location]);
    if (sscanf(line.UTF8String, "mac app %d %d", &app, &before) == 2) return become(app, before);
    if (![line hasPrefix:@"mac whole "] || mine == WHOLE) return;
    whole_on = [line hasSuffix:@"1"];
    if (whole_on) {
        for (NSWindow *w in windows.allValues) if (!w.isMiniaturized) [w orderOut:nil];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        return;
    }
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    wear_icon();
    windows_again();
}

static void *lines_come(void *arg) {
    quick_thread();
    static char data[1 << 16];
    NSMutableData *rest = [NSMutableData data];
    NSMutableString *text = [NSMutableString string];
    for (ssize_t n; (n = read(parent, data, sizeof data)) > 0;) @autoreleasepool {
        [rest appendBytes:data length:(NSUInteger)n];
        const char *b = rest.bytes;
        NSUInteger end = rest.length;
        while (end && b[end - 1] != '\n') end--;
        if (!end) continue;
        [text appendString:[[NSString alloc] initWithBytes:b length:end encoding:NSUTF8StringEncoding] ?: @""];
        [rest replaceBytesInRange:NSMakeRange(0, end) withBytes:NULL length:0];
        take_text(text);
    }
    windows_end();
    _exit(0);
    return arg;
}

int windows_for_app(const char *path, pid_t starter) {
    mach_port_limits_t limit = {8};
    mach_port_t to = 0;
    double begun = wall_ms();
    struct sockaddr_un at;
    if (!socket_at(@(path), &at)) return 1;
    if (!windows_possible()) return printf("this program may not open windows on this Mac, so it ends\n"), 1;
    /* The Dock lets this program bounce as long as it hasn't said that it has started, so nothing of AppKit runs before there's something to show. */
    for (;;) {
        parent = socket(AF_UNIX, SOCK_STREAM, 0);
        fcntl(parent, F_SETFD, FD_CLOEXEC);
        if (!connect(parent, (struct sockaddr *)&at, sizeof at)) break;
        close(parent);
        if (starter > 1 && kill(starter, 0)) return 1;
        usleep(20000);
    }
    if (bootstrap_look_up(bootstrap_port, @(path).lastPathComponent.UTF8String, &to) || mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &my_frames)) return 1;
    mach_port_set_attributes(mach_task_self(), my_frames, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limit, MACH_PORT_LIMITS_INFO_COUNT);
    if (!send_port(to, my_frames, MACH_MSG_TYPE_MAKE_SEND)) return 1;
    mine = -1;
    windows_resize = ask_resize;
    double met = wall_ms();
    set_up([NSBundle.mainBundle.bundlePath.pathExtension isEqual:@"app"]);
    for (NSNotificationName n in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { (void)x, say(NSApp.isActive ? @"mac active 1\n" : @"mac active 0\n"); }];
    said_at(born_ms(), false, @"macOS made the program for an app's windows");
    said_at(begun, false, @"its first line runs");
    said_at(met, false, @"it has met the program that runs the VM");
    pthread_t t;
    pthread_create(&t, NULL, frames_come, NULL);
    pthread_create(&t, NULL, lines_come, NULL);
    warm_up();
    while (!started && !presented_any) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
    if (NSApp.isActive) say(@"mac active 1\n");
    [NSApp run];
    return 0;
}
