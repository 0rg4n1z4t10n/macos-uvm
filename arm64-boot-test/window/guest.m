/* Runs in the guest beside a program with windows, started through the agent. Its output lists the windows after each change:
 *   windows N WIDTH HEIGHT (of the screen), then N lines "ID PID LAYER X Y WIDTH HEIGHT TITLE", front to back, in points from the top left corner of the screen.
 * and a line "icon NAME DATA" when another program comes to the front: its name and its .icns file in base64. "icon - -" once it has ended.
 * "of PID SHOWN" before a line "icon" or "menus": the program that it's about, and 1 if that one has an icon in the Dock of a Mac.
 * "pointer WIDTH HEIGHT X Y DATA" after each change of the pointer's look: its size and hot spot in points and a PNG of twice that size in base64. The Mac's own pointer
 * takes that look, and the guest's isn't drawn.
 * "bar HEIGHT" once: how much of the screen's top programs keep free for a menu bar.
 * "full WINDOW" when somebody presses the green button. Recovery has no Spaces to put such a window into, so the program doesn't hear of it and the Mac shows the window in one of its own.
 * "mask WINDOW DATA" after the list: the shape of a menu, a popover or a dialog, as the alpha of a PNG in base64.
 * And "away WINDOW" just before a window goes into the Dock, "back WINDOW" if it didn't after all.
 * It stands in for the Dock (dock.h), which recovery doesn't have.
 * Its input is what the host's windows get, one line each. "for PID " before menus, choose, dockdo, reopen or quit names a program that needn't be the front one.
 *   size WIDTH HEIGHT DOTS   the screen shall have that many points, each of DOTS x DOTS pixels
 *   whole 1|0                the Mac shows the whole screen, or the windows
 *   menus                    answered by a line "menus JSON", the front program's menu bar and its windows in the Dock
 *   choose TITLE PLACE...    the entry of that name at that place of the menu bar
 *   raise WINDOW             that window in front of the program's others, also out of the Dock
 *   dockdo COMMAND TAG       that entry of the program's own Dock menu
 *   dock X Y WIDTH HEIGHT SIDE   where the Mac's Dock is, so that zoomed windows stop there; SIDE is 2 for the bottom, 3 left, 4 right
 *   fill WINDOW WIDTH HEIGHT   that window takes this much of the screen, from below the menu bar, or its old place again with 0 0
 *   clip ...                 see clip.h
 *   heir WINDOW OLD          a tab in front of another, whose window filled the screen: it gets that one's old place in the end
 *   leave                    the Mac shows another program now: an open menu closes
 *   reopen     quit     (what the Dock sends to a program: open a window if there is none, and end)
 *   mouse TYPE BUTTON CLICKS X Y FLAGS     scroll X Y DX DY PHASE MOMENTUM (as in NSEvent)     key CODE DOWN FLAGS (DOWN is 2 for a repeat)     (types, codes and flags as in CGEventTypes.h)
 * uvm-window --parents           each window and the one it hangs on
 * uvm-window --shapes            what is drawn of each window, and how strongly
 * uvm-window --ready             status 0 if the window server takes connections, else 75. It runs for a while before it does, and a program that starts then has no windows
 * uvm-window --dock              waits up to 2 s for the Dock's stand-in, since a program looks for the Dock only when it starts
 * uvm-window --wait SECONDS      ends with status 0 once a program shows a window, else with 1
 * uvm-window --picture FILE      a small JPEG of the screen as the window server sees it, in base64, and facts about the display */
#import <AppKit/AppKit.h>
#include <errno.h>
#include <execinfo.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <dlfcn.h>
#include <libproc.h>
#include <servers/bootstrap.h>
#include <pthread.h>
#include "hand.h"
#include "dock.h"
#include "place.h"
#include "clip.h"
#include "mirror.h"
#include "two.h"

/* The windows that hang on another one, such as a sheet with a question, each with that one's number. Not in the headers. */
static NSDictionary *parents(NSArray *numbers) {
    static int (*me)(void);
    static CFTypeRef (*query)(int, CFArrayRef, int), (*result)(CFTypeRef);
    static bool (*next)(CFTypeRef);
    static uint32_t (*number)(CFTypeRef), (*parent)(CFTypeRef);
    if (!parent) {
        me = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), query = dlsym(RTLD_DEFAULT, "SLSWindowQueryWindows"), result = dlsym(RTLD_DEFAULT, "SLSWindowQueryResultCopyWindows");
        next = dlsym(RTLD_DEFAULT, "SLSWindowIteratorAdvance"), number = dlsym(RTLD_DEFAULT, "SLSWindowIteratorGetWindowID"), parent = dlsym(RTLD_DEFAULT, "SLSWindowIteratorGetParentID");
    }
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    if (numbers.count < 2 || !me || !query || !result || !next || !number || !parent) return all;
    /* A sheet hangs on an invisible window, and that one on the one it's for. */
    for (int up = 0; up < 3 && numbers.count; up++) {
        id asked = CFBridgingRelease(query(me(), (__bridge CFArrayRef)numbers, (int)numbers.count)), found = asked ? CFBridgingRelease(result((__bridge CFTypeRef)asked)) : nil;
        NSMutableArray *above = [NSMutableArray array];
        while (found && next((__bridge CFTypeRef)found)) {
            uint32_t of = parent((__bridge CFTypeRef)found);
            if (!of) continue;
            all[@(number((__bridge CFTypeRef)found))] = @(of);
            if (![numbers containsObject:@(of)]) [above addObject:@(of)];
        }
        numbers = above;
    }
    return all;
}

/* The window of a menu, a popover or a dialog is larger than what one sees, for its shadow and its arrow, and clear there. The guest's screen shows black or another window in those
 * places. So the Mac's window gets only the part that is drawn, and its shape. Looked at a few times, since a menu grows while it opens. An empty rectangle until something is drawn. */
@interface Shape : NSObject { @public CGRect window, drawn; double since; int looks, most; NSData *mask; } @end
@implementation Shape @end
static NSMutableDictionary<NSNumber *, Shape *> *shapes;
static NSMutableString *masks; /* lines not told yet */

static void look_at(Shape *s, NSNumber *window) {
    static CGImageRef (*take)(CGRect, uint32_t, uint32_t, uint32_t);
    if (!take) take = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage"); /* not in the headers since macOS 15 */
    CGImageRef i = take ? take(CGRectNull, kCGWindowListOptionIncludingWindow, (uint32_t)window.intValue, kCGWindowImageBoundsIgnoreFraming) : NULL;
    if (!i) return;
    int w = (int)CGImageGetWidth(i), h = (int)CGImageGetHeight(i), left = w, right = -1, top = h, bottom = -1, most = 0;
    uint8_t *p = calloc((size_t)w * (size_t)h, 1);
    CGContextRef c = p ? CGBitmapContextCreate(p, (size_t)w, (size_t)h, 8, (size_t)w, NULL, (CGBitmapInfo)kCGImageAlphaOnly) : NULL;
    if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), i), CGContextRelease(c);
    CGImageRelease(i);
    for (int k = 0; p && k < w * h; k++) most = p[k] > most ? p[k] : most;
    s->most = most;
    /* What has less than about half of the strongest cover is shadow. */
    for (int y = 0; most > 40 && y < h; y++)
        for (int x = 0; x < w; x++) {
            double a = ((double)p[y * w + x] / most - 0.55) / 0.4;
            p[y * w + x] = (uint8_t)(255 * (a < 0 ? 0 : a > 1 ? 1 : a));
            if (a > 0) left = x < left ? x : left, right = x > right ? x : right, top = y < top ? y : top, bottom = y;
        }
    if (right >= left) {
        /* Whole points, as the Mac places windows. */
        int k = (int)lround(w / s->window.size.width);
        k = k < 1 ? 1 : k;
        left -= left % k, top -= top % k, right += k - 1 - right % k, bottom += k - 1 - bottom % k;
        right = right < w ? right : w - 1, bottom = bottom < h ? bottom : h - 1;
        s->drawn = CGRectMake(s->window.origin.x + left / k, s->window.origin.y + top / k, (right - left + 1) / k, (bottom - top + 1) / k);
        CGContextRef to = CGBitmapContextCreate(NULL, (size_t)(right - left + 1), (size_t)(bottom - top + 1), 8, 0, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
        uint8_t *q = to ? CGBitmapContextGetData(to) : NULL;
        size_t row = to ? CGBitmapContextGetBytesPerRow(to) : 0;
        for (int y = top; q && y <= bottom; y++) memcpy(q + (size_t)(y - top) * row, p + y * w + left, (size_t)(right - left + 1));
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        CGContextRef out = CGBitmapContextCreate(NULL, (size_t)(right - left + 1), (size_t)(bottom - top + 1), 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGImageRef cut = to ? CGBitmapContextCreateImage(to) : NULL, whole = NULL;
        if (out && cut) CGContextDrawImage(out, CGRectMake(0, 0, right - left + 1, bottom - top + 1), cut), whole = CGBitmapContextCreateImage(out);
        NSData *png = whole ? [[[NSBitmapImageRep alloc] initWithCGImage:whole] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] : nil;
        CGColorSpaceRelease(rgb);
        CGImageRelease(cut), CGImageRelease(whole);
        CGContextRelease(to), CGContextRelease(out);
        if (png && ![png isEqual:s->mask]) {
            s->mask = png;
            if (!masks) masks = [NSMutableString string];
            [masks appendFormat:@"mask %@ %@\n", window, [png base64EncodedStringWithOptions:0]];
        }
    }
    free(p);
}

static Shape *shape_of(NSNumber *window, CGRect r) {
    static const double when[] = {0, 0.05, 0.15, 0.4, 1};
    if (!shapes) shapes = [NSMutableDictionary dictionary];
    Shape *s = shapes[window];
    double now = CFAbsoluteTimeGetCurrent();
    if (!s || !CGSizeEqualToSize(s->window.size, r.size)) {
        shapes[window] = s = [Shape new];
        s->since = now;
    } else if (s->drawn.size.width) {
        s->drawn = CGRectOffset(s->drawn, r.origin.x - s->window.origin.x, r.origin.y - s->window.origin.y);
    }
    s->window = r;
    while (s->looks < 5 && now - s->since >= when[s->looks]) {
        look_at(s, window);
        while (s->looks < 5 && now - s->since >= when[s->looks]) s->looks++;
    }
    return s;
}

static NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *sheets; /* by the window that they hang on */
static bool bar_shows; /* the guest's own menu bar was there at some time */

/* Windows of programs, without the menu bar's strips, the pointer and the desktop. Ends when the window server can't be reached. */
static NSString *listing(void) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    if (!all) fputs("the window server gives no list\n", stderr), exit(75);
    NSMutableString *s = [NSMutableString string];
    NSMutableSet *seen = [NSMutableSet set];
    CGSize screen = CGDisplayBounds(CGMainDisplayID()).size;
    int n = 0;
    NSMutableArray *numbers = [NSMutableArray array];
    NSMutableDictionary *places = [NSMutableDictionary dictionary];
    for (NSDictionary *w in all)
        if (![w[(id)kCGWindowLayer] intValue] && [w[(id)kCGWindowAlpha] doubleValue]) [numbers addObject:w[(id)kCGWindowNumber]], places[w[(id)kCGWindowNumber]] = w[(id)kCGWindowBounds];
    NSDictionary *hangs = parents(numbers);
    sheets = [NSMutableDictionary dictionary];
    for (NSDictionary *w in all) {
        CGRect r;
        if ([w[(id)kCGWindowAlpha] doubleValue] == 0 || !CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &r)) continue;
        int layer = [w[(id)kCGWindowLayer] intValue];
        if (layer == kCGMainMenuWindowLevel && r.origin.y >= 0 && r.size.width >= screen.width) bar_shows = true;
        if (layer < 0 || layer == kCGMainMenuWindowLevel || layer == kCGStatusWindowLevel || layer >= 1000) continue;
        if (r.origin.y <= 0 && r.origin.x <= 0 && r.size.width >= screen.width && r.size.height <= 40) continue;
        /* A sheet is larger than it looks, for its shadow, and shows what's behind it there. It's part of the picture of the window it hangs on, which also gets the clicks. */
        CGRect on;
        NSNumber *parent = hangs[w[(id)kCGWindowNumber]];
        for (int up = 0; up < 3 && parent && !places[parent]; up++) parent = hangs[parent];
        if (!layer && parent && places[parent] && CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)places[parent], &on)) {
            CGRect both = CGRectIntersection(on, r);
            if (both.size.width * both.size.height >= r.size.width * r.size.height * 0.8) {
                [sheets[parent] ?: (sheets[parent] = [NSMutableArray array]) addObject:w[(id)kCGWindowNumber]];
                continue;
            }
        }
        if (layer || hangs[w[(id)kCGWindowNumber]]) {
            Shape *shape = shape_of(w[(id)kCGWindowNumber], r);
            [seen addObject:w[(id)kCGWindowNumber]];
            if (shape->drawn.size.width) r = shape->drawn;
            else if (shape->looks < 5) continue;
        }
        NSString *title = [w[(id)kCGWindowName] ?: w[(id)kCGWindowOwnerName] ?: @"" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet] ?: @"";
        [s appendFormat:@"%@ %@ %@ %.0f %.0f %.0f %.0f %@\n", w[(id)kCGWindowNumber], w[(id)kCGWindowOwnerPID], w[(id)kCGWindowLayer], r.origin.x, r.origin.y,
                        r.size.width, r.size.height, title];
        n++;
    }
    for (NSNumber *old in shapes.allKeys) if (![seen containsObject:old]) [shapes removeObjectForKey:old];
    return [NSString stringWithFormat:@"windows %d %.0f %.0f\n%@", n, screen.width, screen.height, s];
}

/* Where fingers on a trackpad are in a gesture. NSEvent and CGEvent number that differently: begun, still, moved, ended, called off, resting. */
static int64_t finger_phase(unsigned phase) {
    static const uint8_t in_events[] = {1, 2, 2, 4, 8, 128};
    return phase ? in_events[__builtin_ctz(phase) % 6] : 0;
}

/* A trackpad sends this beside each step of a scroll, and programs follow a swipe between pages by it. From macrdp (server/gestures.m), also by Pedro. */
static CGEventRef swipe_step(CGEventSourceRef source, double dx, double dy, int64_t phase) {
    CGEventRef e = CGEventCreate(source);
    if (!e) return NULL;
    CGEventSetType(e, (CGEventType)29); /* a gesture */
    CGEventSetIntegerValueField(e, (CGEventField)110, 6); /* a scroll, among IOHIDEvent's types */
    CGEventSetIntegerValueField(e, (CGEventField)132, phase);
    CGEventSetDoubleValueField(e, (CGEventField)118, dx);
    CGEventSetDoubleValueField(e, (CGEventField)119, dy);
    return e;
}

static void post(CGEventRef e, uint64_t flags) {
    if (!e) return;
    CGEventSetFlags(e, (CGEventFlags)flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

/* In pieces, since the way to the host takes no more than 64 KB at once, and an icon can be larger. */
static void tell(NSString *line) {
    const char *s = line.UTF8String;
    flockfile(stdout);
    for (size_t left = strlen(s), n; left; left -= n, s += n) {
        n = left < 16384 ? left : 16384;
        fwrite(s, 1, n, stdout);
        fflush(stdout);
    }
    funlockfile(stdout);
}

#include "clip_guest.h"

static pid_t program; /* the one whose window was in front last, 0 once it has ended with no other one there */

/* As the Dock does it. Where such events don't arrive, the program's usual shortcut has to do. */
static void ask_program(pid_t program, AEEventID what, CGKeyCode key) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSAppleEventDescriptor *to = [NSAppleEventDescriptor descriptorWithProcessIdentifier:program];
        NSAppleEventDescriptor *e = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:what targetDescriptor:to returnID:kAutoGenerateReturnID
                                                                       transactionID:kAnyTransactionID];
        NSError *bad = nil;
        [e sendEventWithOptions:NSAppleEventSendWaitForReply timeout:3 error:&bad];
        fprintf(stderr, "the program was asked to %s: %s\n", what == kAEQuitApplication ? "end" : "open a window", bad ? bad.description.UTF8String : "done");
        if (!bad || bad.code == errAETimeout || bad.code == userCanceledErr) return;
        for (int down = 1; down >= 0; down--) post(CGEventCreateKeyboardEvent(NULL, key, down), kCGEventFlagMaskCommand);
    });
}

/* The program's menus and windows, as accessibility tells them. Allowed by the entitlement com.apple.private.tcc.allow. */
static dispatch_queue_t menus;
static id ax(id of, NSString *what) {
    CFTypeRef v = NULL;
    return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)of, (__bridge CFStringRef)what, &v) ? nil : CFBridgingRelease(v);
}

static id application_of(pid_t pid) {
    id a = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)a, 2);
    return a;
}
static id application(void) { return application_of(program); }

/* An entry as {t: title, i: its action, d: disabled, k g m: its shortcut, s: its mark, a: shown with Option in place of the one before, c: its own entries}. */
static NSArray *entries(id menu, int depth) {
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger n = 0;
    NSArray *names = @[@"AXTitle", @"AXEnabled", @"AXIdentifier", @"AXMenuItemCmdChar", @"AXMenuItemCmdGlyph", @"AXMenuItemCmdModifiers", @"AXMenuItemMarkChar", @"AXMenuItemPrimaryUIElement",
                       @"AXChildren"];
    for (id item in ax(menu, @"AXChildren")) {
        CFArrayRef got = NULL;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        [out addObject:d];
        if (!depth && !n++) continue; /* The Apple menu, which the Mac has itself. Reading it has the app ask about disks and more. */
        if (AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)item, (__bridge CFArrayRef)names, 0, &got)) continue;
        NSArray *v = CFBridgingRelease(got);
        id (^text)(int) = ^id(int i) { return [v[(NSUInteger)i] isKindOfClass:NSString.class] && [v[(NSUInteger)i] length] ? v[(NSUInteger)i] : nil; };
        id (^number)(int) = ^id(int i) { return [v[(NSUInteger)i] isKindOfClass:NSNumber.class] ? v[(NSUInteger)i] : nil; };
        d[@"t"] = text(0);
        d[@"i"] = text(2);
        d[@"k"] = text(3);
        d[@"s"] = text(6);
        if (number(1) && ![number(1) boolValue]) d[@"d"] = @1;
        if ([number(4) intValue]) d[@"g"] = number(4);
        if ([number(5) intValue]) d[@"m"] = number(5);
        if (CFGetTypeID((__bridge CFTypeRef)v[7]) == AXUIElementGetTypeID()) d[@"a"] = @1;
        id below = [v[8] isKindOfClass:NSArray.class] ? [v[8] firstObject] : nil;
        if (below && depth < 5 && [ax(below, @"AXRole") isEqual:@"AXMenu"]) d[@"c"] = entries(below, depth + 1);
    }
    return out;
}

static CGWindowID number_of(id window) {
    static AXError (*get)(AXUIElementRef, CGWindowID *); /* not in the headers */
    if (!get) get = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    CGWindowID n = 0;
    return get && !get((__bridge AXUIElementRef)window, &n) ? n : 0;
}


/* Each program sends its port when it starts. */
static struct { pid_t pid; mach_port_t port; } clients[64];
static pthread_mutex_t clients_lock = PTHREAD_MUTEX_INITIALIZER;

static void remember(pid_t pid, mach_port_t port) {
    pthread_mutex_lock(&clients_lock);
    int at = 0;
    for (int i = 0; i < 64; i++) if (clients[i].pid == pid || !clients[i].pid || kill(clients[i].pid, 0)) { at = i; break; }
    if (clients[at].port) mach_port_deallocate(mach_task_self(), clients[at].port);
    clients[at].pid = pid, clients[at].port = port;
    pthread_mutex_unlock(&clients_lock);
}

static mach_port_t port_of(pid_t pid) {
    mach_port_t port = 0;
    pthread_mutex_lock(&clients_lock);
    for (int i = 0; i < 64; i++) if (clients[i].pid == pid) port = clients[i].port;
    pthread_mutex_unlock(&clients_lock);
    return port;
}

typedef struct { mach_msg_header_t h; NDR_record_t kind; uint32_t words[250]; } dock_message;

/* Sends the Dock's message ID with COUNT words and waits for the answer, which stays in M. */
static kern_return_t to_program(mach_port_t port, int id, const uint32_t *words, unsigned count, dock_message *m, int ms) {
    *m = (dock_message){0};
    unsigned size = id == PROGRAM_MENU ? sizeof m->h : (unsigned)(sizeof m->h + sizeof m->kind + count * 4);
    mach_port_t answer = 0;
    if (!port) return KERN_INVALID_NAME;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &answer)) return KERN_RESOURCE_SHORTAGE;
    m->h = (mach_msg_header_t){.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE), .msgh_size = size, .msgh_remote_port = port, .msgh_local_port = answer, .msgh_id = id};
    m->kind = NDR_record;
    if (count) memcpy(m->words, words, count * 4);
    kern_return_t bad = mach_msg(&m->h, MACH_SEND_MSG | MACH_RCV_MSG | MACH_SEND_TIMEOUT | MACH_RCV_TIMEOUT, size, sizeof *m, answer, (mach_msg_timeout_t)ms, MACH_PORT_NULL);
    mach_port_mod_refs(mach_task_self(), answer, MACH_PORT_RIGHT_RECEIVE, -1);
    if (!bad && !(m->h.msgh_bits & MACH_MSGH_BITS_COMPLEX)) bad = (kern_return_t)m->words[0];
    return bad;
}

/* TURN is the number that the program gave its request, or 0 where it made none. */
static kern_return_t finished(pid_t pid, uint32_t window, uint32_t turn, bool gone) {
    dock_message m;
    return to_program(port_of(pid), PROGRAM_FINISHED, (uint32_t[]){window, turn, gone}, 3, &m, 3000);
}

/* Programs ask the Dock for more than this knows. They get the same "no" that they'd get without a Dock, and don't wait for it. */
static void *as_dock(void *arg) {
    mach_port_t port = (mach_port_t)(uintptr_t)arg;
    for (;;) {
        union { mach_msg_header_t h; uint8_t bytes[65536]; } m;
        if (mach_msg(&m.h, MACH_RCV_MSG | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) | MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT), 0, sizeof m, port, 0, MACH_PORT_NULL)) continue;
        const mach_msg_audit_trailer_t *from = (const void *)(m.bytes + round_msg(m.h.msgh_size));
        pid_t pid = (pid_t)from->msgh_audit.val[5];
        if (m.h.msgh_id == DOCK_HELLO && (m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX) && m.h.msgh_size >= 40) {
            remember(pid, *(mach_port_t *)(m.bytes + 28));
            *(mach_port_t *)(m.bytes + 28) = MACH_PORT_NULL;
        } else if (m.h.msgh_id == DOCK_RESTORE && m.h.msgh_size >= 56) {
            uint32_t window = *(uint32_t *)(m.bytes + 40), turn = *(uint32_t *)(m.bytes + 52);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{
                kern_return_t bad = finished(pid, window, turn, false);
                if (bad) fprintf(stderr, "window %u came out of the Dock without the program's word: %#x\n", window, bad);
            });
        }
        if (m.h.msgh_remote_port) {
            struct { mach_msg_header_t h; NDR_record_t kind; kern_return_t no; } answer = {{0}, NDR_record, MIG_BAD_ID};
            answer.h.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(m.h.msgh_bits), 0);
            answer.h.msgh_remote_port = m.h.msgh_remote_port;
            answer.h.msgh_size = sizeof answer;
            answer.h.msgh_id = m.h.msgh_id + 100;
            if (!mach_msg(&answer.h, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof answer, 0, MACH_PORT_NULL, 100, MACH_PORT_NULL)) m.h.msgh_remote_port = MACH_PORT_NULL, m.h.msgh_bits &= ~(mach_msg_bits_t)MACH_MSGH_BITS_REMOTE_MASK;
        }
        mach_msg_destroy(&m.h);
    }
    return NULL;
}

static void become_dock(void) {
    mach_port_t port = 0;
    kern_return_t (*name)(mach_port_t, const char *, mach_port_t) = dlsym(RTLD_DEFAULT, "bootstrap_register");
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port) || mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND)) return;
    kern_return_t bad = name ? name(bootstrap_port, "com.apple.dock.server", port) : -1;
    if (bad) return (void)fprintf(stderr, "programs can't reach the Dock's stand-in: %d\n", bad);
    pthread_t t;
    pthread_create(&t, NULL, as_dock, (void *)(uintptr_t)port);
}

static NSArray *dock_entries_of(pid_t pid) {
    dock_message m;
    if (to_program(port_of(pid), PROGRAM_MENU, NULL, 0, &m, 2000) || m.h.msgh_size < 44) return nil;
    const uint8_t *b = (const uint8_t *)&m;
    mach_vm_address_t at;
    uint32_t size;
    memcpy(&at, b + 28, 8);
    memcpy(&size, b + 40, 4);
    NSArray *list = at && size ? dock_menu((const void *)at, size) : nil;
    mach_msg_destroy(&m.h);
    return list;
}

/* A program that still starts doesn't answer yet, so it's asked again for a while. */
static void tell_menus(pid_t program, int tries) {
    dispatch_async(menus, ^{
        id a = application_of(program), bar = ax(a, @"AXMenuBar");
        if (!bar && tries > 1) return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), menus, ^{ tell_menus(program, tries - 1); });
        if (!bar) return (void)fputs("the program's menus can't be read\n", stderr);
        NSMutableArray *list = [NSMutableArray array];
        for (id w in ax(a, @"AXWindows")) if ([ax(w, @"AXMinimized") boolValue]) [list addObject:@{@"t": ax(w, @"AXTitle") ?: @"", @"n": @(number_of(w))}];
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"bar": entries(bar, 0), @"away": list, @"dock": dock_entries_of(program) ?: @[]} options:0 error:nil];
        NSString *all = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        /* Only ASCII, since the host may get it in pieces. */
        NSMutableString *line = [NSMutableString stringWithFormat:@"of %d 1\nmenus ", program];
        for (NSUInteger i = 0; i < all.length; i++) {
            unichar c = [all characterAtIndex:i];
            [line appendFormat:c < 128 ? @"%c" : @"\\u%04x", c];
        }
        [line appendString:@"\n"];
        tell(line);
    });
}

/* "TITLE PLACE...": what is at that place, if it still has that name. */
static id at_place(id from, NSString *line) {
    NSArray<NSString *> *part = [line componentsSeparatedByString:@" "];
    for (NSUInteger i = 1; i < part.count; i++) {
        if (i > 1) from = [ax(from, @"AXChildren") firstObject];
        NSArray *all = ax(from, @"AXChildren");
        NSUInteger n = (NSUInteger)part[i].integerValue;
        if (n >= all.count) return nil;
        from = all[n];
    }
    return [ax(from, @"AXTitle") ?: @"" isEqual:part[0].stringByRemovingPercentEncoding] ? from : nil;
}

/* A program sends a window into the Dock by way of a service of macOS that recovery doesn't have, WindowManager, and so nothing would come of it.
 * This does the rest of the way as the Dock does. OPTION: all of its windows, as on any Mac. Runs on the queue of the menus. */
static void minimize(pid_t program, id window, bool option) {
    for (id w in option ? ax(application_of(program), @"AXWindows") : window ? @[window] : @[]) {
        id button = ax(w, @"AXMinimizeButton");
        if (!button || ![ax(button, @"AXEnabled") boolValue] || [ax(w, @"AXMinimized") boolValue]) continue;
        CGWindowID n = number_of(w);
        tell([NSString stringWithFormat:@"away %u\n", n]);
        kern_return_t bad = finished(program, n, 0, true);
        if (!bad) continue;
        fprintf(stderr, "window %u didn't go into the Dock: %#x\n", n, bad);
        tell([NSString stringWithFormat:@"back %u\n", n]);
    }
    tell_menus(program, 1);
}

static void bring_back(pid_t program, CGWindowID window) {
    dock_message m;
    kern_return_t bad = to_program(port_of(program), PROGRAM_SELECT, &window, 1, &m, 2000);
    if (bad && bad != MACH_RCV_TIMED_OUT) fprintf(stderr, "window %u didn't come out of the Dock: %#x\n", window, bad);
    tell_menus(program, 1);
}

static bool near_buttons(CGPoint p);
static id button_at(CGPoint p) {
    AXUIElementRef e = NULL;
    id a = application();
    return AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)a, (float)p.x, (float)p.y, &e) || !e ? nil : CFBridgingRelease(e);
}

static id window_with(CGWindowID number) {
    for (id w in ax(application(), @"AXWindows")) if (number_of(w) == number) return w;
    return nil;
}

static void set_place(id window, CGRect r) {
    AXUIElementRef w = (__bridge AXUIElementRef)window;
    AXValueRef at = AXValueCreate(kAXValueTypeCGPoint, &r.origin), size = AXValueCreate(kAXValueTypeCGSize, &r.size);
    AXError bad = AXUIElementSetAttributeValue(w, (__bridge CFStringRef)@"AXPosition", at), worse = AXUIElementSetAttributeValue(w, (__bridge CFStringRef)@"AXSize", size);
    AXUIElementSetAttributeValue(w, (__bridge CFStringRef)@"AXPosition", at); /* a large window can't go everywhere before it's small */
    if (bad || worse) fprintf(stderr, "the window didn't take its size: %d %d\n", bad, worse);
    CFRelease(at);
    CFRelease(size);
}

static double bar_height(void) {
    NSScreen *s = NSScreen.screens.firstObject;
    return s ? NSMaxY(s.frame) - NSMaxY(s.visibleFrame) : 0;
}

static NSMutableDictionary<NSNumber *, NSData *> *before; /* where the windows were that fill the screen */
static void fill(CGWindowID number, CGSize size) {
    if (!before) before = [NSMutableDictionary dictionary];
    id w = window_with(number);
    NSData *old = before[@(number)];
    if (!w) return;
    if (size.width > 0) {
        CGRect r = CGRectMake(0, 0, 0, 0);
        id at = ax(w, @"AXPosition"), now = ax(w, @"AXSize");
        if (at) AXValueGetValue((__bridge AXValueRef)at, kAXValueTypeCGPoint, &r.origin);
        if (now) AXValueGetValue((__bridge AXValueRef)now, kAXValueTypeCGSize, &r.size);
        if (!old && r.size.width > 0) before[@(number)] = [NSData dataWithBytes:&r length:sizeof r];
        set_place(w, CGRectMake(0, bar_height(), size.width, size.height));
    } else if (old) {
        CGRect r;
        memcpy(&r, old.bytes, sizeof r);
        set_place(w, r);
        [before removeObjectForKey:@(number)];
    }
}

/* The green button. True if this event belongs to a click on it, which then doesn't go to the program. */
static bool full_screen_click(int type, CGPoint p) {
    static id pressed;
    if (type == kCGEventLeftMouseDown) {
        pressed = nil;
        if (!near_buttons(p)) return false;
        id b = button_at(p);
        if ([ax(b, @"AXSubrole") isEqual:@"AXFullScreenButton"] && [ax(b, @"AXEnabled") boolValue]) pressed = b;
        return pressed != nil;
    }
    if (!pressed || (type != kCGEventLeftMouseUp && type != kCGEventLeftMouseDragged)) return false;
    if (type == kCGEventLeftMouseDragged) return true;
    id b = button_at(p), w = ax(pressed, @"AXWindow") ?: ax(pressed, @"AXParent");
    if (b && CFEqual((__bridge CFTypeRef)b, (__bridge CFTypeRef)pressed) && w) tell([NSString stringWithFormat:@"full %u\n", number_of(w)]);
    pressed = nil;
    return true;
}

/* A click on the button that minimizes: pressed and let go there. The place is looked up only near a window's top left corner, since that asks the program. */
static pthread_mutex_t newest_lock = PTHREAD_MUTEX_INITIALIZER;
static NSString *newest;
static bool near_buttons(CGPoint p) {
    pthread_mutex_lock(&newest_lock);
    NSString *list = newest;
    pthread_mutex_unlock(&newest_lock);
    int id, pid, layer;
    double x, y, w, h;
    for (NSString *l in [list componentsSeparatedByString:@"\n"])
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &x, &y, &w, &h) == 7 && p.x >= x && p.y >= y && p.x < x + w && p.y < y + h)
            return !layer && p.x < x + 100 && p.y < y + 60;
    return false;
}

static pid_t owner_of(int window) {
    pthread_mutex_lock(&newest_lock);
    NSString *list = newest;
    pthread_mutex_unlock(&newest_lock);
    int id = 0, pid = 0;
    for (NSString *l in [list componentsSeparatedByString:@"\n"]) if (sscanf(l.UTF8String, "%d %d ", &id, &pid) == 2 && id == window) return pid;
    return 0;
}

static _Atomic bool whole;
static void choose(pid_t of, NSString *line, bool window);
#include "bar_menu.h"
#include "panes.h"

static void after_click(CGPoint down, CGPoint up, bool option) {
    if (!near_buttons(down) || !near_buttons(up)) return;
    dispatch_async(menus, ^{
        pid_t front = program;
        id a = application_of(front), found[2] = {nil, nil};
        for (int i = 0; i < 2; i++) {
            AXUIElementRef e = NULL;
            CGPoint p = i ? up : down;
            if (AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)a, (float)p.x, (float)p.y, &e) || !e) return;
            found[i] = CFBridgingRelease(e);
            if (![ax(found[i], @"AXSubrole") isEqual:@"AXMinimizeButton"]) return;
        }
        if (CFEqual((__bridge CFTypeRef)found[0], (__bridge CFTypeRef)found[1])) minimize(front, ax(found[0], @"AXWindow") ?: ax(found[0], @"AXParent"), option);
    });
}

static bool is_minimize(id item) {
    return [ax(item, @"AXMenuItemCmdChar") isEqual:@"M"] && ([ax(item, @"AXMenuItemCmdModifiers") intValue] & ~2) == 0;
}

static void choose(pid_t of, NSString *line, bool window) {
    dispatch_async(menus, ^{
        pid_t owner = (window ? owner_of(line.intValue) : 0) ?: of;
        bool other = owner != program;
        id a = application_of(owner), item = nil;
        if (!window) item = at_place(ax(a, @"AXMenuBar"), line);
        else for (id w in ax(a, @"AXWindows")) if ((int)number_of(w) == line.intValue) item = w;
        if (!item) return (void)fprintf(stderr, "no longer there: %s\n", line.UTF8String);
        if (window && [ax(item, @"AXMinimized") boolValue]) return bring_back(owner, (CGWindowID)line.intValue);
        if (!window && [ax(item, @"AXMenuItemMarkChar") isEqual:@"\u25c6"])
            for (id w in ax(a, @"AXWindows"))
                if ([ax(w, @"AXMinimized") boolValue] && [ax(w, @"AXTitle") ?: @"" isEqual:ax(item, @"AXTitle")]) return bring_back(owner, number_of(w));
        bool away = !window && is_minimize(item), all = away && [ax(item, @"AXMenuItemCmdModifiers") intValue];
        if (window) {
            if (other) AXUIElementSetAttributeValue((__bridge AXUIElementRef)a, (__bridge CFStringRef)@"AXFrontmost", kCFBooleanTrue);
            AXUIElementSetAttributeValue((__bridge AXUIElementRef)item, (__bridge CFStringRef)@"AXMain", kCFBooleanTrue);
        }
        AXError bad = AXUIElementPerformAction((__bridge AXUIElementRef)item, window ? (__bridge CFStringRef)@"AXRaise" : (__bridge CFStringRef)@"AXPress");
        if (bad) fprintf(stderr, "%s: accessibility's error %d\n", line.UTF8String, bad);
        else if (away) minimize(owner, ax(a, @"AXFocusedWindow"), all);
    });
}

static void put_dock(const char *place) {
    double x, y, w, h;
    int side;
    int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), (*set)(int, CGRect, int, int) = dlsym(RTLD_DEFAULT, "SLSSetDockRectWithReason");
    int why = 1;
    if (me && set && sscanf(place, "%lf %lf %lf %lf %d %d", &x, &y, &w, &h, &side, &why) >= 5) set(me(), CGRectMake(x, y, w, h), side, why);
}

/* In recovery the menu bar has a program of its own. An app asks for it only once, when it starts, so launchd has to know the job before that. guest/bar.c is a library
 * for that program: its window waits for the window server to show it, which doesn't happen there. A user's session (guest/session.m) has Apple's own job. */
static void offer_menu_bar(const char *me) {
    NSString *library = [[@(me) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"uvm-bar.dylib"], *file = @"/private/tmp/uvm-menu-bar.plist";
    NSString *program = @"/System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent";
    if (getenv("UVM_SESSION_USER") || access(library.fileSystemRepresentation, R_OK) || access(program.fileSystemRepresentation, X_OK)) return;
    NSDictionary *job = @{@"Label": @"com.apple.MenuBarAgent", @"ProgramArguments": @[program], @"ProcessType": @"Interactive", @"RunAtLoad": @YES,
                          @"EnvironmentVariables": @{@"HOME": @"/var/root", @"DYLD_INSERT_LIBRARIES": library},
                          @"MachServices": @{@"com.apple.MenuBarAgent": @YES, @"com.apple.MenuBarAgent.systemservices": @YES, @"com.apple.MenuBarAgent.services": @YES}};
    [[NSPropertyListSerialization dataWithPropertyList:job format:NSPropertyListXMLFormat_v1_0 options:0 error:nil] writeToFile:file atomically:YES];
    char *argv[] = {"/bin/launchctl", "bootstrap", "system", (char *)file.fileSystemRepresentation, NULL};
    extern char **environ;
    pid_t pid;
    int bad = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ), ended = 0;
    if (!bad) waitpid(pid, &ended, 0);
    if (bad || ended) fprintf(stderr, "no menu bar: %d %d\n", bad, ended);
}

/* The card offers a new size as a single mode, and macOS takes it by itself, but not always with two pixels for each point. */
static void take_size(int width, int height, int dots) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (int tries = 0; tries < 40; tries++, usleep(50000)) {
            NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(CGMainDisplayID(), (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
            for (id m in modes) {
                CGDisplayModeRef mode = (__bridge CGDisplayModeRef)m;
                if ((int)CGDisplayModeGetWidth(mode) != width || (int)CGDisplayModeGetHeight(mode) != height || (int)CGDisplayModeGetPixelWidth(mode) != width * dots) continue;
                int bad = CGDisplaySetDisplayMode(CGMainDisplayID(), mode, NULL);
                return (void)fprintf(stderr, "the screen is %d x %d now: %d\n", width, height, bad);
            }
        }
        fprintf(stderr, "the screen didn't take %d x %d\n", width, height);
    });
}

/* From the first click, key or choice on, what the apps write may be a person's. Then nothing of it is kept for later VMs. */
static void touched(const char *line) {
    static bool told;
    if (!told && by_hand(line)) told = true, close(open("/private/tmp/uvm-touched", O_WRONLY | O_CREAT, 0644));
}

static void hand(const char *line);
static void input(const char *line) {
    int of = 0, past = 0;
    if (sscanf(line, "for %d %n", &of, &past) == 1 && past) line += past;
    touched(line);
    pid_t to = of ?: program;
    int width, height, dots;
    if (sscanf(line, "size %d %d %d", &width, &height, &dots) == 3) return take_size(width, height, dots);
    if (!strncmp(line, "whole", 5)) return (void)(whole = line[6] == '1', whole && start_menus());
    if (!strncmp(line, "menus", 5)) return tell_menus(to, 1);
    if (!strncmp(line, "dock ", 5)) return put_dock(line + 5);
    uint32_t command, tag;
    if (sscanf(line, "dockdo %u %u", &command, &tag) == 2)
        return dispatch_async(menus, ^{
            dock_message m;
            kern_return_t bad = to_program(port_of(to), PROGRAM_CHOOSE, (uint32_t[]){command, tag, 0, 0, 0, 0}, 6, &m, 3000);
            if (bad) fprintf(stderr, "the Dock's entry %u %u: %#x\n", command, tag, bad);
        });
    if (!strncmp(line, "choose ", 7) || !strncmp(line, "raise ", 6)) {
        bool window = *line == 'r';
        return choose(to, [@(line + (window ? 6 : 7)) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet], window);
    }
    unsigned number;
    double wide, high;
    unsigned older;
    if (sscanf(line, "heir %u %u", &number, &older) == 2) return dispatch_async(menus, ^{ if (before[@(older)]) before[@(number)] = before[@(older)]; });
    if (sscanf(line, "fill %u %lf %lf", &number, &wide, &high) == 3) return dispatch_async(menus, ^{ fill(number, CGSizeMake(wide, high)); });
    if (!strncmp(line, "clip ", 5)) return clip_line(line + 5);
    if (!strncmp(line, "leave", 5)) {
        for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
            if ([w[(id)kCGWindowLayer] intValue] != kCGPopUpMenuWindowLevel) continue;
            for (int down = 1; down >= 0; down--) post(CGEventCreateKeyboardEvent(NULL, 53, down), 0); /* Escape */
            break;
        }
        return;
    }
    if (!strncmp(line, "reopen", 6)) return ask_program(to, kAEReopenApplication, 45);
    if (!strncmp(line, "quit", 4)) return ask_program(to, kAEQuitApplication, 12);
    hand(line);
}

/* A mouse, a trackpad or a key. */
static void hand(const char *line) {
    static CGEventSourceRef source;
    if (!source) source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    int type, button, clicks, code, down;
    unsigned phase, momentum;
    double x, y, dx, dy;
    unsigned long long flags;
    if (sscanf(line, "mouse %d %d %d %lf %lf %llu", &type, &button, &clicks, &x, &y, &flags) == 6) {
        if (full_screen_click(type, CGPointMake(x, y)) || bar_click(type, CGPointMake(x, y))) return;
        CGEventRef e = CGEventCreateMouseEvent(source, (CGEventType)type, CGPointMake(x, y), (CGMouseButton)button);
        if (e) CGEventSetIntegerValueField(e, kCGMouseEventClickState, clicks);
        post(e, flags);
        static CGPoint pressed;
        if (type == kCGEventLeftMouseDown) pressed = CGPointMake(x, y);
        if (type == kCGEventLeftMouseUp) after_click(pressed, CGPointMake(x, y), flags & kCGEventFlagMaskAlternate);
    } else if (sscanf(line, "scroll %lf %lf %lf %lf %u %u", &x, &y, &dx, &dy, &phase, &momentum) == 6) {
        static double left_x, left_y;
        left_x += dx, left_y += dy;
        int32_t by_x = (int32_t)left_x, by_y = (int32_t)left_y;
        left_x -= by_x, left_y -= by_y;
        if (!by_x && !by_y && !phase && !momentum) return;
        CGEventRef e = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 2, by_y, by_x);
        if (!e) return;
        CGEventSetLocation(e, CGPointMake(x, y));
        if (phase || momentum) {
            CGEventSetIntegerValueField(e, kCGScrollWheelEventIsContinuous, 1);
            CGEventSetIntegerValueField(e, kCGScrollWheelEventScrollPhase, finger_phase(phase));
            CGEventSetIntegerValueField(e, kCGScrollWheelEventMomentumPhase, momentum & 1 ? 1 : momentum & 6 ? 2 : momentum ? 3 : 0);
        }
        post(e, 0);
        if (phase && (e = swipe_step(source, dx, dy, finger_phase(phase)))) CGEventSetLocation(e, CGPointMake(x, y)), post(e, 0);
    } else if (sscanf(line, "key %d %d %llu", &code, &down, &flags) == 3) {
        CGEventRef e = CGEventCreateKeyboardEvent(source, (CGKeyCode)code, down != 0);
        if (e && down == 2) CGEventSetIntegerValueField(e, kCGKeyboardEventAutorepeat, 1);
        post(e, flags);
        const uint64_t held = flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskShift | kCGEventFlagMaskAlternate | kCGEventFlagMaskControl);
        if (code == 46 && down == 1 && (held & ~(uint64_t)kCGEventFlagMaskAlternate) == kCGEventFlagMaskCommand)
            dispatch_async(menus, ^{ minimize(program, ax(application(), @"AXFocusedWindow"), held & kCGEventFlagMaskAlternate); });
    }
}

/* Some programs have only a description of their icon, such as a symbol on gray. macOS draws those, and may need a moment for it. */
static void draw_icon(pid_t of, bool shown, NSString *bundle, NSString *name) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSImage *i = [NSWorkspace.sharedWorkspace iconForFile:bundle];
        NSRect r = NSMakeRect(0, 0, 512, 512);
        CGImageRef c = [i CGImageForProposedRect:&r context:nil hints:nil];
        NSData *png = c ? [[[NSBitmapImageRep alloc] initWithCGImage:c] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] : nil;
        if (!png) return (void)fputs("macOS drew no icon\n", stderr);
        tell([NSString stringWithFormat:@"of %d %d\nicon %@ %@\n", of, shown, name, [png base64EncodedStringWithOptions:0]]);
    });
}

/* Whose window is in front. */
static pid_t front_of(NSString *list) {
    int id, pid, layer;
    for (NSString *l in [list componentsSeparatedByString:@"\n"]) if (sscanf(l.UTF8String, "%d %d %d ", &id, &pid, &layer) == 3 && !layer) return pid;
    return 0;
}

static pid_t told[64]; /* whose icons the host has got */
static int told_count;

/* "icon NAME DATA", once, for the first program with a window: its name and its .icns file in base64, read from its own folder. */
static NSString *icon(NSString *list) {
    int id, pid, layer;
    double x, y, w, h;
    char file[PROC_PIDPATHINFO_MAXSIZE];
    for (NSString *l in [list componentsSeparatedByString:@"\n"]) {
        if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &x, &y, &w, &h) != 7 || layer || proc_pidpath(pid, file, sizeof file) <= 0) continue;
        program = pid;
        for (int i = 0; i < told_count; i++) if (told[i] == pid) return nil;
        if (told_count < 64) told[told_count++] = pid;
        NSString *contents = [[@(file) stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[contents stringByAppendingPathComponent:@"Info.plist"]];
        NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: [@(file) lastPathComponent], *from = info[@"CFBundleIconFile"] ?: @"AppIcon";
        if (!from.pathExtension.length) from = [from stringByAppendingPathExtension:@"icns"];
        NSData *data = [NSData dataWithContentsOfFile:[[contents stringByAppendingPathComponent:@"Resources"] stringByAppendingPathComponent:from]];
        name = [name stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
        bool shown = ![info[@"LSUIElement"] boolValue] && ![info[@"LSBackgroundOnly"] boolValue];
        if (!data) draw_icon(pid, shown, [contents stringByDeletingLastPathComponent], name);
        return [NSString stringWithFormat:@"of %d %d\nicon %@ %@\n", pid, shown, name, [data base64EncodedStringWithOptions:0] ?: @"-"];
    }
    return nil;
}

/* What the window server needs from its first program, as nobody logs in here. It keeps both for all programs that start later.
 * It shows nothing until loginwindow tells it to begin, or for 30 s. And recovery has the drawings of the dark look only (SystemAppearance.bundle): in the light
 * one, the default, windows get no backgrounds, title bars no color, and a tab bar ends its app. */
static void begin(void) {
    int (*me)(void) = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSMainConnectionID");
    void (*set)(int) = dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeLegacy");
    int (*show)(void) = dlsym(RTLD_DEFAULT, "SLSInitialEnableOfDisplayUpdates");
    if (!me || !set || !show) return (void)fputs("the window server can't be told to begin\n", stderr);
    me();
    set(1);
    show();
}

static int wait_for_window(int seconds) {
    for (int i = 0; i < seconds * 50; i++, usleep(20000)) {
        @autoreleasepool {
            for (NSString *l in [listing() componentsSeparatedByString:@"\n"]) {
                int id, pid, layer;
                double x, y, w, h;
                if (sscanf(l.UTF8String, "%d %d %d %lf %lf %lf %lf", &id, &pid, &layer, &x, &y, &w, &h) == 7 && !layer && w > 50 && h > 50) return puts(l.UTF8String), 0;
            }
        }
    }
    return 1;
}

static int picture(const char *file) {
    CGDirectDisplayID d = CGMainDisplayID();
    float red[256], green[256], blue[256];
    uint32_t n = 0;
    CGGetDisplayTransferByTable(d, 256, red, green, blue, &n);
    printf("display %u active %d online %d asleep %d, brightest %.2f %.2f %.2f\n", d, CGDisplayIsActive(d), CGDisplayIsOnline(d), CGDisplayIsAsleep(d), n ? red[n - 1] : -1, n ? green[n - 1] : -1,
           n ? blue[n - 1] : -1);
    printf("session %s\n", [[(__bridge_transfer NSDictionary *)CGSessionCopyCurrentDictionary() description] stringByReplacingOccurrencesOfString:@"\n" withString:@""].UTF8String ?: "none");
    /* Not in the headers since macOS 15, but still in the library. */
    CGImageRef (*take)(CGDirectDisplayID) = dlsym(RTLD_DEFAULT, "CGDisplayCreateImage"), i = take ? take(d) : NULL;
    if (!i) return puts("no picture"), 1;
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i), lit = 0, small = 720;
    uint32_t *p = calloc(w * h, 4);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), i);
    for (size_t k = 0; k < w * h; k++) lit += (p[k] & 0xffffff) != 0;
    printf("the guest's own picture: %zu of %zu pixels aren't black\n", lit, w * h);
    CGContextRef s = CGBitmapContextCreate(NULL, small, small * h / w, 8, small * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(s, CGRectMake(0, 0, small, small * h / w), i);
    CGImageRef out = CGBitmapContextCreateImage(s);
    NSData *jpeg = [[[NSBitmapImageRep alloc] initWithCGImage:out] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.6}];
    return ![[jpeg base64EncodedStringWithOptions:0] writeToFile:@(file) atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

/* Hides the guest's pointer. Programs still set and see its look, and events move it as before. A program in the background may do so only with this property, and macOS shows
 * the pointer again whenever another program starts, so this is looked after all the time. */
static void hide_pointer(void) {
    static int asked, refused;
    if (!asked++) {
        int (*me)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID"), (*set)(int, int, CFStringRef, CFTypeRef) = dlsym(RTLD_DEFAULT, "SLSSetConnectionProperty");
        refused = me && set ? set(me(), me(), (__bridge CFStringRef)@"SetsCursorInBackground", kCFBooleanTrue) : -1;
    }
    if (refused || !CGCursorIsVisible()) return;
    refused = CGDisplayHideCursor(CGMainDisplayID());
    if (refused) fprintf(stderr, "the guest's pointer can't be hidden: %d\n", refused);
}

static void tell_pointer(void) {
    static int (*seed)(void), last = -1;
    if (!seed && !(seed = dlsym(RTLD_DEFAULT, "SLSCurrentCursorSeed"))) return;
    int now = seed();
    if (now == last) return;
    last = now;
    NSCursor *c = NSCursor.currentSystemCursor;
    NSSize size = c.image.size;
    if (!c || size.width < 1 || size.height < 1 || size.width > 256 || size.height > 256) return;
    size_t w = (size_t)ceil(size.width * 2), h = (size_t)ceil(size.height * 2);
    NSRect r = NSMakeRect(0, 0, w, h);
    CGImageRef i = [c.image CGImageForProposedRect:&r context:nil hints:nil];
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef to = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (!i || !to) return;
    CGContextDrawImage(to, CGRectMake(0, 0, w, h), i);
    CGImageRef drawn = CGBitmapContextCreateImage(to);
    NSData *png = [[[NSBitmapImageRep alloc] initWithCGImage:drawn] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(drawn);
    CGContextRelease(to);
    CGColorSpaceRelease(rgb);
    tell([NSString stringWithFormat:@"pointer %.1f %.1f %.1f %.1f %@\n", size.width, size.height, c.hotSpot.x, c.hotSpot.y, [png base64EncodedStringWithOptions:0]]);
}

static void where_it_ends(int sig) {
    void *at[32];
    signal(sig, SIG_DFL);
    dprintf(2, "ended by signal %d, from:\n", sig);
    backtrace_symbols_fd(at, backtrace(at, 32), 2);
    raise(sig);
}

int main(int argc, char **argv) {
    for (const int *s = (const int[]){SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, 0}; *s; s++) signal(*s, where_it_ends);
    @autoreleasepool {
        /* A child of the agent that ran before launchd can't reach the window server. The host asks again. */
        mach_port_t server;
        kern_return_t bad = bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &server);
        /* A program that ran before launchd took over never sees the server. Otherwise the libraries of this one are in memory by the time that the server is there. */
        for (double end = CFAbsoluteTimeGetCurrent() + 60; bad == 1102 && CFAbsoluteTimeGetCurrent() < end; usleep(2000)) bad = bootstrap_look_up(bootstrap_port, "com.apple.windowserver.active", &server);
        if (bad) return fprintf(stderr, "the window server isn't there: %d\n", bad), 75;
        if (argc == 2 && !strcmp(argv[1], "--ready")) return listing() ? begin(), 0 : 75;
        if (argc == 2 && !strcmp(argv[1], "--dock")) {
            for (int i = 0; (bad = bootstrap_look_up(bootstrap_port, "com.apple.dock.server", &server)) && i < 200; i++) usleep(10000);
            return bad ? fprintf(stderr, "nothing stands in for the Dock: %d\n", bad), 75 : 0;
        }
        /* In a full system, which has its own Dock and menu bar: only the mouse and the keys. */
        if (argc == 2 && !strcmp(argv[1], "--hands")) {
            menus = dispatch_queue_create("uvm.menus", DISPATCH_QUEUE_SERIAL);
            puts("bar 0\nbar shows"), fflush(stdout);
            char *line = NULL;
            size_t room = 0;
            while (getline(&line, &room, stdin) > 0) @autoreleasepool { hand(line); }
            return 0;
        }
        if (argc == 2 && !strcmp(argv[1], "--menus")) return serve_menus();
        if (argc == 2 && !strcmp(argv[1], "--parents")) {
            NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
            NSMutableArray *numbers = [NSMutableArray array];
            for (NSDictionary *w in all) [numbers addObject:w[(id)kCGWindowNumber]];
            NSDictionary *hangs = parents(numbers);
            for (NSDictionary *w in all)
                printf("%d on %d on %d, layer %d, %s\n", [w[(id)kCGWindowNumber] intValue], [hangs[w[(id)kCGWindowNumber]] intValue],
                       [hangs[hangs[w[(id)kCGWindowNumber]] ?: @0] intValue], [w[(id)kCGWindowLayer] intValue], [w[(id)kCGWindowBounds] description].UTF8String);
            return 0;
        }
        if (argc == 2 && !strcmp(argv[1], "--shapes")) {
            for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID))) {
                Shape *s = [Shape new];
                CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)w[(id)kCGWindowBounds], &s->window);
                look_at(s, w[(id)kCGWindowNumber]);
                printf("%d layer %d at %.0f %.0f %.0f %.0f, drawn %.0f %.0f %.0f %.0f, at most %d of 255\n", [w[(id)kCGWindowNumber] intValue], [w[(id)kCGWindowLayer] intValue], s->window.origin.x,
                       s->window.origin.y, s->window.size.width, s->window.size.height, s->drawn.origin.x, s->drawn.origin.y, s->drawn.size.width, s->drawn.size.height, s->most);
            }
            return 0;
        }
        if (argc == 3 && !strcmp(argv[1], "--wait")) return wait_for_window(atoi(argv[2]));
        if (argc == 3 && !strcmp(argv[1], "--picture")) return picture(argv[2]);
    }
    setvbuf(stdout, NULL, _IOFBF, 1 << 16);
    /* Programs may start as soon as the window server is there, so the Dock's stand-in comes first. */
    become_dock();
    if (!getenv("UVM_OLD_HOST")) @autoreleasepool {
        for (int i = 0; !listing() && i < 5000; i++) usleep(2000);
        begin();
    }
    /* Only the main thread learns of a new display. */
    @autoreleasepool { two_dots(); }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ @autoreleasepool { mirror_begin(); } });
    /* The guest's display would go to sleep after some minutes without input, and with it all windows on the Mac. Not on the main thread, since powerd may be late. */
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        int (*hold)(CFStringRef, uint32_t, CFStringRef, uint32_t *) = dlsym(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), "IOPMAssertionCreateWithName");
        uint32_t held = 0;
        int refused = hold ? hold((__bridge CFStringRef)@"PreventUserIdleDisplaySleep", 255, (__bridge CFStringRef)@"uvm-window", &held) : -1;
        if (refused) fprintf(stderr, "the display may go to sleep: %#x\n", refused);
    });
    own_path = getenv("UVM_ME") ?: argv[0];
    signal(SIGPIPE, SIG_IGN);
    menus = dispatch_queue_create("uvm.menus", DISPATCH_QUEUE_SERIAL);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ @autoreleasepool { offer_menu_bar(argv[0]); } });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        char *line = NULL;
        size_t room = 0;
        while (getline(&line, &room, stdin) > 0) @autoreleasepool { input(line); }
        exit(0);
    });
    NSString *last = @"";
    bool told_bar = getenv("UVM_OLD_HOST") != NULL;
    pid_t front = 0;
    int turns = 0;
    fputs("it watches the guest's windows\n", stderr);
    if (!getenv("UVM_OLD_HOST")) tell([NSString stringWithFormat:@"bar %.0f\n", bar_height()]);
    clip_came = dispatch_semaphore_create(0);
    bool panes_wanted = !getenv("UVM_OLD_HOST");
    pthread_t painter;
    if (panes_wanted) pthread_create(&painter, NULL, draw_panes, NULL);
    for (;;) {
        @autoreleasepool {
            /* A program that pastes asks for the promise on this thread's run loop. */
            bool waits = !front && turns < 2500;
            if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, waits ? 0.004 : 0.016, false) == kCFRunLoopRunFinished) usleep(waits ? 4000 : 16000);
            if (!waits || !(turns % 4)) {
                if (!getenv("UVM_OLD_HOST")) clip_look();
                hide_pointer();
                tell_pointer();
            }
            NSString *now = listing();
            if (bar_shows && !told_bar) tell(@"bar shows\n"), told_bar = true;
            for (int i = ++turns % 32 ? told_count : 0; i < told_count; i++) {
                if (!kill(told[i], 0) || errno != ESRCH) continue;
                tell([NSString stringWithFormat:@"of %d 1\nicon - -\n", told[i]]);
                if (told[i] == program) program = 0;
                told[i--] = told[--told_count];
            }
            NSString *cut = masks;
            masks = nil;
            if (getenv("UVM_OLD_HOST")) cut = nil;
            if ([now isEqual:last]) {
                if (cut) tell(cut);
                continue;
            }
            last = now;
            if (panes_wanted) look_for_covered(now, sheets);
            pthread_mutex_lock(&newest_lock);
            newest = now;
            pthread_mutex_unlock(&newest_lock);
            front = front_of(now);
            bool changed = front && front != program;
            NSString *other = changed ? icon(now) : nil;
            now = cut ? [now stringByAppendingString:cut] : now;
            /* First whose windows they are, so that a new program has them from the start. */
            tell(other ? [other stringByAppendingString:now] : now);
            if (changed) tell_menus(program, 60);
        }
    }
}
