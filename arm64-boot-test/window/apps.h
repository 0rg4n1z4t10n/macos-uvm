#pragma once
/* The Mac's Dock has an entry for each program, not for each window, and its name, menu and windows are those of that program. So each app of the guest gets a program of its own on
 * the Mac: this one runs the VM and shows the first app, and starts itself once more, out of a small app folder with the right name, for every other app that has a Dock icon. That
 * one hears the guest's lines from here, answers here, and gets each picture of the screen through a Mach port, so nothing is copied. */
#include "name.h"
#include <mach/mach.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/wait.h>

int posix_spawnattr_set_registered_ports_np(posix_spawnattr_t *__restrict, mach_port_t[], uint32_t); /* not in every SDK's header for C */

NSString *(*windows_folder)(NSString *name);

@interface Beside : NSObject { @public pid_t app, program; int fd; mach_port_t frames; bool active, behind; NSMutableString *waiting; } @end
@implementation Beside @end
static NSMutableDictionary<NSNumber *, Beside *> *besides; /* by the app's number in the guest, only on the main thread */
static pid_t own_app, front_app; /* the guest's app that this program shows, and the one in front there */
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

static void gone_beside(Beside *b) {
    if (besides[@(b->app)] != b) return;
    note([NSString stringWithFormat:@"the program for app %d ended", b->app]);
    [besides removeObjectForKey:@(b->app)];
    if (b->frames) mach_port_deallocate(mach_task_self(), b->frames), b->frames = 0;
    if (b->fd >= 0) dispatch_async(sender, ^{ close(b->fd); });
    if (last_list) take_list(last_list, points); /* what is left of its windows shows here */
}

/* What the program of another app asks of this one, else it's for the guest. */
static void from_beside(Beside *b, NSString *line) {
    int w, h;
    if (![line hasPrefix:@"mac "]) return say_to_guest([line stringByAppendingString:@"\n"]);
    if ([line isEqual:@"mac whole"]) return set_whole(true);
    if ([line hasPrefix:@"mac active "]) return (void)(b->active = [line hasSuffix:@"1"]);
    if (sscanf(line.UTF8String, "mac resize %d %d", &w, &h) == 2 && windows_resize) windows_resize(w, h);
}

static void start_beside(Beside *b, NSString *name) {
    NSString *program = windows_folder ? windows_folder(name) : nil;
    int s[2] = {-1, -1}, bad = -1, fd;
    mach_port_t hello = 0;
    if (program && !socketpair(AF_UNIX, SOCK_STREAM, 0, s) && !mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &hello) &&
        !mach_port_insert_right(mach_task_self(), hello, hello, MACH_MSG_TYPE_MAKE_SEND)) {
        extern char **environ;
        NSString *number = [NSString stringWithFormat:@"%d", b->app];
        const char *argv[] = {program.fileSystemRepresentation, "--app", number.UTF8String, name.UTF8String, NULL};
        posix_spawnattr_t a;
        posix_spawn_file_actions_t f;
        posix_spawnattr_init(&a);
        posix_spawnattr_setflags(&a, POSIX_SPAWN_CLOEXEC_DEFAULT);
        posix_spawnattr_set_registered_ports_np(&a, &hello, 1);
        posix_spawn_file_actions_init(&f);
        for (int i = 0; i < 3; i++) posix_spawn_file_actions_adddup2(&f, i, i);
        posix_spawn_file_actions_adddup2(&f, s[1], 3);
        bad = posix_spawn(&b->program, argv[0], &f, &a, (char **)(uintptr_t)argv, environ);
        posix_spawnattr_destroy(&a);
        posix_spawn_file_actions_destroy(&f);
    }
    if (s[1] >= 0) close(s[1]);
    mach_port_t frames = bad ? 0 : next_port(hello, 5000);
    if (hello) mach_port_deallocate(mach_task_self(), hello), mach_port_mod_refs(mach_task_self(), hello, MACH_PORT_RIGHT_RECEIVE, -1);
    if (!frames) {
        printf("%s gets no program of its own on this Mac: %d\n", name.UTF8String, bad);
        if (!bad) kill(b->program, SIGKILL), waitpid(b->program, NULL, 0);
        if (s[0] >= 0) close(s[0]);
        return dispatch_async(dispatch_get_main_queue(), ^{ gone_beside(b); });
    }
    int one = 1;
    fd = s[0];
    setsockopt(s[0], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    dispatch_async(dispatch_get_main_queue(), ^{
        b->fd = fd, b->frames = frames;
        tell_one(b, b->waiting);
        b->waiting = nil;
        if (front_app == b->app && NSApp.isActive) yield_to(b->program);
        frame_to(b);
    });
    FILE *in = fdopen(dup(s[0]), "r");
    char *line = NULL;
    size_t room = 0;
    while (in && getline(&line, &room, in) > 0) @autoreleasepool {
        NSString *l = [@(line) ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
        dispatch_async(dispatch_get_main_queue(), ^{ from_beside(b, l); });
    }
    if (in) fclose(in);
    free(line);
    waitpid(b->program, NULL, 0);
    dispatch_async(dispatch_get_main_queue(), ^{ gone_beside(b); });
}

static void new_beside(pid_t app, NSString *name) {
    Beside *b = besides[@(app)] = [Beside new];
    b->app = app, b->fd = -1;
    b->waiting = [NSMutableString string];
    note([NSString stringWithFormat:@"%@, app %d, gets a program of its own", name, app]);
    if (NSApp.isActive) front_app = 0; /* it comes to the front with its first window */
    for (NSString *l in standing.allValues) tell_one(b, l);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ start_beside(b, name); });
}

/* Whether another program shows what LINE is about, which then has got it. OWNER is the app that the line belongs to, 0 for none; SHOWN is false for one that has no Dock icon on a Mac. */
static bool is_for_another(NSString *line, pid_t owner, bool shown) {
    static const char *const every[] = {"pointer ", "bar ", "mask ", "full ", "away ", "back "};
    if (mine) return false;
    besides = besides ?: [NSMutableDictionary dictionary];
    for (int i = 0; i < 6; i++) {
        if (![line hasPrefix:@(every[i])]) continue;
        standing = standing ?: [NSMutableDictionary dictionary];
        NSString *all = [line stringByAppendingString:@"\n"];
        if (i < 2) standing[[line isEqual:@"bar shows"] ? line : @(every[i])] = all;
        tell_all(all);
        return false;
    }
    Beside *b = besides[@([line hasPrefix:@"clip "] ? front_app : owner)];
    bool icon = [line hasPrefix:@"icon "], ends = [line hasPrefix:@"icon - "];
    if (b && ends) return tell_one(b, @"mac end\n"), true;
    if (!b && owner && icon && !ends) {
        if (!own_app || no_app) own_app = owner;
        else if (owner != own_app && !shown) return true;
        else if (owner != own_app && windows_folder && besides.count < 16) {
            NSString *name = [line componentsSeparatedByString:@" "][1].stringByRemovingPercentEncoding;
            new_beside(owner, plain_name(name.UTF8String) ? name : @"App");
            b = besides[@(owner)];
        }
    }
    if (!b) return owner && own_app && owner != own_app;
    return tell_one(b, [line stringByAppendingString:@"\n"]), true;
}

/* From here on: the program for one app. */
static mach_port_t my_frames;

static void *frames_come(void *arg) {
    for (;;) @autoreleasepool {
        mach_port_t p = next_port(my_frames, 0);
        IOSurfaceRef s = p ? IOSurfaceLookupFromMachPort(p) : NULL;
        if (p) mach_port_deallocate(mach_task_self(), p);
        if (s) windows_frame(s), CFRelease(s);
    }
    return arg;
}

static void ask_resize(int w, int h) { say([NSString stringWithFormat:@"mac resize %d %d\n", w, h]); }

static void from_first(NSString *line) {
    if ([line hasPrefix:@"mac yield "]) return yield_to([line substringFromIndex:10].intValue);
    if ([line isEqual:@"mac end"]) windows_end(), _exit(0);
    if ([line isEqual:@"mac front"]) return [NSApp activateIgnoringOtherApps:YES];
    if (![line hasPrefix:@"mac whole "]) return;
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

int windows_for_app(int app) {
    mach_port_array_t given = NULL;
    mach_msg_type_number_t n = 0;
    mach_port_limits_t limit = {8};
    if (mach_ports_lookup(mach_task_self(), &given, &n) || !n || !given[0] || mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &my_frames)) return 1;
    mach_port_set_attributes(mach_task_self(), my_frames, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limit, MACH_PORT_LIMITS_INFO_COUNT);
    if (!send_port(given[0], my_frames, MACH_MSG_TYPE_MAKE_SEND)) return 1;
    mine = app, parent = 3;
    fcntl(parent, F_SETFD, FD_CLOEXEC);
    windows_resize = ask_resize;
    set_up();
    for (NSNotificationName n in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { (void)x, say(NSApp.isActive ? @"mac active 1\n" : @"mac active 0\n"); }];
    pthread_t t;
    pthread_create(&t, NULL, frames_come, NULL);
    pthread_create(&t, NULL, lines_come, NULL);
    [NSApp run];
    return 0;
}
