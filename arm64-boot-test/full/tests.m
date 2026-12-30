#import "tests.h"
#import "../src/base.h"
#import "../src/releases.h"
#import "drive.h"
#include <fts.h>
#include <pwd.h>
#include <signal.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

@implementation Run
@end

typedef NSMutableDictionary<NSString *, id> Line;
static NSString *const full_jobs = @
#include "bundled.inc"
;
static NSString *const recovery_jobs = @
#include "bundled-recovery.inc"
;
static NSString *folder;
static NSString *at(NSString *name) { return [folder stringByAppendingPathComponent:name]; }
static NSString *text(id o) { return [o isKindOfClass:[NSString class]] ? o : @""; }
static void say(NSString *s) { printf("%s\n", s.UTF8String), fflush(stdout); }
static double load(void) { double l[1] = {0}; getloadavg(l, 1); return l[0]; }
static double free_gb(void) { struct statfs s; return statfs(folder.fileSystemRepresentation, &s) ? 0 : (double)s.f_bavail * s.f_bsize / 1e9; }
static double setting(const char *name, double usual) { const char *v = getenv(name); return v && *v ? atof(v) : usual; }

static NSArray<NSDictionary *> *lines_of(NSString *file) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *l in [[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
        id d = l.length ? [NSJSONSerialization JSONObjectWithData:[l dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if ([d isKindOfClass:[NSDictionary class]]) [all addObject:d];
    }
    return all;
}

/* What names this Mac or its user stays out of every file. */
static NSString *clean(NSString *s) {
    static NSArray<NSArray<NSString *> *> *pairs;
    if (!pairs) {
        NSMutableArray *p = [NSMutableArray array];
        char host[256] = "";
        struct passwd *me = getpwuid(getuid());
        gethostname(host, sizeof host - 1);
        for (NSArray *a in @[@[@(getenv("HOME") ?: ""), @"~"], @[@(host), @"this-mac"], @[[@(host) componentsSeparatedByString:@"."].firstObject, @"this-mac"], @[@(me && me->pw_gecos ? me->pw_gecos : ""), @"user"], @[@(me ? me->pw_name : ""), @"user"]])
            if ([a[0] length] > 3 && ![a[0] isEqual:@"localhost"] && ![a[0] isEqual:@"root"]) [p addObject:a];
        pairs = p;
    }
    for (NSArray<NSString *> *a in pairs) s = [s stringByReplacingOccurrencesOfString:a[0] withString:a[1]];
    static NSRegularExpression *own;
    if (!own) own = [NSRegularExpression regularExpressionWithPattern:@"/var/folders/[^/ ]+/[^/ ]+|\\b([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\\b" options:0 error:nil];
    return [own stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"..."];
}

static void keep(NSDictionary *d) {
    Line *l = [d mutableCopy];
    l[@"load"] = @(round(load() * 10) / 10), l[@"at"] = @((long)time(NULL));
    NSString *s = [clean([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:l options:2 /* its keys in order */ error:nil] encoding:NSUTF8StringEncoding]) stringByAppendingString:@"\n"];
    FILE *f = fopen(at(@"steps.jsonl").fileSystemRepresentation, "a");
    if (f) fputs(s.UTF8String, f), fclose(f);
}

/* A VM at work for one part. Its kind is recovery or full. For macOS 11's Recovery it can also be graphics or plain, with and without the graphics drivers whatever is set, and turns, which compares the two. */
typedef struct { __unsafe_unretained NSString *kind, *version; } part;
static bool compares(part p) { return [@[@"graphics", @"plain", @"turns"] containsObject:p.kind]; }
static void take_drivers(part p) {
    static NSString *set;
    if (!set) set = @(getenv("OLD_GRAPHICS") ?: "");
    if (compares(p)) setenv("OLD_GRAPHICS", [p.kind isEqual:@"plain"] ? "off" : "on", 1);
    else if (set.length) setenv("OLD_GRAPHICS", set.UTF8String, 1);
    else unsetenv("OLD_GRAPHICS");
}
static Run *vm_run;
static NSString *vm_dir;
static int vm_count;
/* A Recovery that draws with graphics drivers from elsewhere says so in its name: 11.3+graphics-11.4. */
static NSString *name_of(part p) {
    NSString *from = [p.kind isEqual:@"full"] ? nil : release_drivers(release_named(p.version));
    return [p.kind isEqual:@"full"] ? [@"full-" stringByAppendingString:p.version] : from ? [NSString stringWithFormat:@"%@+graphics-%@", p.version, from] : p.version;
}

static void vm_stop(void) { end(vm_run), vm_run = nil, vm_dir = nil; }

/* nil, or what went wrong. ANSWER and SCREEN are the milliseconds to the first command and to the window server or the desktop. */
static NSString *vm_begin(part p, int *answer, int *screen) {
    bool full = [p.kind isEqual:@"full"];
    NSString *log = at([NSString stringWithFormat:@"logs/%@-%d.txt", name_of(p), ++vm_count]), *seconds = @"14400";
    NSMutableDictionary *env = [@{@"UVM_TESTS": @"1", @"UVM_SECONDS": seconds, @"UVM_TRUST": at(@"apps.trust"), @"UVM_TESTS_TRUST": at(@"apps.trust"), @"UVM_WINDOWS": @"/usr/bin/false", @"UVM_START": @"true", @"UVM_SCREEN_ASK": at(@"screen")} mutableCopy];
    vm_run = start(full ? @[@"full", @"open", p.version] : @[@"open", @"terminal", p.version], env, log);
    if (!vm_run) return @"our program didn't start";
    NSString *l = nil, *up = nil;
    double until = now() + 180;
    while (now() < until && vm_run.task.running && !stopped && !(l = line_with(vm_run, @"tests: vm "))) usleep(20000);
    if (l) {
        NSArray<NSString *> *w = [[l substringFromIndex:[l rangeOfString:@"tests: vm "].location + 10] componentsSeparatedByString:@" "];
        *answer = w[0].intValue, vm_dir = [[w subarrayWithRange:NSMakeRange(1, w.count - 1)] componentsJoinedByString:@" "];
        until = now() + 120;
        while (now() < until && vm_run.task.running && !stopped && !(up = line_with(vm_run, @"tests: screen "))) usleep(20000);
    }
    if (up && [up componentsSeparatedByString:@"screen "].lastObject.intValue > 0) return *screen = [up componentsSeparatedByString:@"screen "].lastObject.intValue, nil;
    bool ran = vm_run.task.running;
    vm_stop();
    return stopped ? @"stopped" : !l ? ran ? @"no answer within 3 minutes" : @"the VM ended before its first answer" : full ? @"no desktop came" : @"the window server didn't come";
}

/* The last lines that say why, for the table. */
static NSString *last_words(NSString *log) {
    NSString *all = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:log] ?: [NSData data] encoding:NSISOLatin1StringEncoding], *found = nil;
    for (NSString *l in [all componentsSeparatedByString:@"\n"])
        for (NSString *w in @[@"panic(", @"error: ", @"needs ", @"has failed", @"exited"]) if ([l containsString:w] && ![l containsString:@"debugger"]) { if (!found || ![found containsString:@"panic("]) found = l; break; }
    return found.length > 260 ? [found substringToIndex:260] : found ?: @"";
}

static NSString *work(part p) { return [p.kind isEqual:@"full"] ? @"/Users/Shared/uvm-tests" : @"/private/tmp/uvm-tests"; }
static NSString *apps_line(part p, NSString *args) {
    if ([p.kind isEqual:@"full"]) return [NSString stringWithFormat:@"cd /Users/Shared; exec launchctl asuser 501 sudo -H -u tester /private/tmp/uvm-apps %@ 2>&1", args];
    return [NSString stringWithFormat:@"cd /private/tmp; export HOME=/var/root __OSINSTALL_ENVIRONMENT=1; exec ./uvm-apps %@ 2>&1", args];
}
static NSString *jobs_of(part p) { return [p.kind isEqual:@"full"] ? full_jobs : recovery_jobs; }
static bool bring(part p) {
    return put(vm_dir, [NSData dataWithContentsOfFile:beside(@"uvm-apps")], @"/private/tmp/uvm-apps", @"755") && put(vm_dir, [jobs_of(p) dataUsingEncoding:NSUTF8StringEncoding], @"/private/tmp/bundled.txt", @"644");
}

static NSString *quoted(NSString *s) { return [NSString stringWithFormat:@"'%@'", [s stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]]; }

/* passed, failed, or needs (what a test VM lacks). */
static NSString *judged(NSString *verdict) {
    if ([@[@"not testable", @"no network", @"left out", @"not checked"] containsObject:verdict]) return @"needs";
    return [verdict hasPrefix:@"runs"] || [@[@"does its job", @"fine", @"works"] containsObject:verdict] ? @"passed" : @"failed";
}

/* nil, or that the VM's screen isn't drawn in the way that the part is about. */
static NSString *wrong_screen(part p) {
    NSDictionary *r = release_named(p.version);
    if ([p.kind isEqual:@"full"] || ![release_major(r) isEqual:@"11"]) return nil;
    bool card = line_with(vm_run, @"macOS shows pictures on the graphics card") != nil, should = release_drivers(r) != nil;
    return card == should ? nil : card ? @"drawn on the graphics card" : @"not drawn on the graphics card";
}

/* The VM's screen while an app is open, as its graphics card shows it: when the app's window looks empty from inside, this tells whether it was. Two seconds and a half
 * after the start the window is there and the app isn't asked to quit yet. */
static NSString *asks_screen(void) { return at(@"screen"); }
static void screen_soon(void) {
    NSString *ask = asks_screen();
    unlink([ask stringByAppendingString:@".png"].fileSystemRepresentation);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2500000000), dispatch_get_global_queue(0, 0), ^{ [NSData.data writeToFile:ask atomically:YES]; });
}

/* One try of one app: its line from uvm-apps, or one of ours when that didn't come. */
static Line *one_try(part p, NSDictionary *app, bool job, bool again) {
    NSString *file = [work(p) stringByAppendingPathComponent:job ? @"tasks.jsonl" : @"results.jsonl"], *name = text(app[@"path"]); /* two apps can have one name */
    NSString *args = [NSString stringWithFormat:@"%@ %@%@%@%@ %@", job ? @"do" : @"test", work(p), job ? @" /private/tmp/bundled.txt" : @"", again ? @" --again" : @"", [p.kind isEqual:@"full"] ? @"" : @" --direct", quoted(name)];
    NSMutableData *out = [NSMutableData data];
    double from = now();
    if (![p.kind isEqual:@"full"]) screen_soon();
    int is = inside(vm_dir, apps_line(p, args), nil, job ? 150 : 80, nil);
    Line *l = [Line dictionary];
    if (is >= 0 && !inside(vm_dir, [@"tail -n 1 " stringByAppendingString:file], nil, 10, out)) {
        id d = [NSJSONSerialization JSONObjectWithData:out options:0 error:nil];
        if ([d isKindOfClass:[NSDictionary class]] && [text(d[@"path"]) isEqual:text(app[@"path"])]) [l addEntriesFromDictionary:d];
    }
    if (!l.count || [text(l[@"verdict"]) hasPrefix:@"the test didn't"]) {
        usleep(500000);
        bool there = vm_run.task.running && !inside(vm_dir, @"echo here", nil, 6, nil);
        l[@"verdict"] = stopped ? @"stopped" : !there ? @"the VM ended or hangs" : is == LATE ? @"the test didn't come back" : @"the test itself failed";
        if (there) inside(vm_dir, [NSString stringWithFormat:@"pkill -9 uvm-apps; pkill -9 -f %@", quoted(text(app[@"program"]))], nil, 6, nil);
        else {
            NSString *log = vm_run.log;
            vm_stop();
            l[@"note"] = last_words(log), l[@"log"] = log.lastPathComponent;
        }
    }
    NSString *wrong = vm_run && [judged(text(l[@"verdict"])) isEqual:@"passed"] ? wrong_screen(p) : nil;
    if (wrong) l[@"note"] = [@"else it passed: " stringByAppendingString:text(l[@"verdict"])], l[@"verdict"] = wrong;
    l[@"took"] = @((int)(now() - from));
    return l;
}

static void take_picture(part p, NSDictionary *app, bool job, NSString *to) {
    NSMutableData *d = [NSMutableData data];
    NSString *of = [NSString stringWithFormat:@"%@/pictures/%@%@.jpg", work(p), text(app[@"name"]), job ? @"-task" : @""];
    int is = vm_dir ? inside(vm_dir, [@"cat " stringByAppendingString:quoted(of)], nil, 20, d) : LOST;
    if (is || d.length <= 100) {
        printf("no picture of %s: %d, %lu bytes\n", text(app[@"name"]).UTF8String, is, (unsigned long)d.length);
        return;
    }
    [d writeToFile:to atomically:YES];
    if (compares(p)) run_tool(@[@"/usr/bin/sips", @"-Z", @"1300", to], NULL); /* many of them go into one file */
}

/* Reports of other programs that crashed while an app was tested say nothing about the app. They're counted for the whole part. */
static NSCountedSet *others;
static NSString *others_seen(void) {
    NSMutableArray *s = [NSMutableArray array];
    for (NSString *n in [others.allObjects sortedArrayUsingSelector:@selector(compare:)]) [s addObject:[NSString stringWithFormat:@"%@ %lu", n, (unsigned long)[others countForObject:n]]];
    return s.count ? [@"parts of macOS that crashed meanwhile: " stringByAppendingString:[s componentsJoinedByString:@", "]] : @"";
}

static NSString *seen_in(NSDictionary *l) {
    NSMutableArray *s = [NSMutableArray array];
    for (NSString *k in @[@"note", @"file", @"title"]) if (text(l[k]).length) [s addObject:text(l[k])];
    if (l[@"status"]) {
        int is = [(NSNumber *)l[@"status"] intValue];
        [s addObject:is & 127 ? [NSString stringWithFormat:@"ended by signal %d", is & 127] : [NSString stringWithFormat:@"exit status %d", is >> 8 & 255]];
    }
    if (text(l[@"said"]).length) {
        NSString *last = [text(l[@"said"]) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [s addObject:[@"said: " stringByAppendingString:last.length > 200 ? [last substringFromIndex:last.length - 200] : last]];
    }
    for (NSString *r in [l[@"reports"] isKindOfClass:[NSArray class]] ? l[@"reports"] : @[]) {
        NSString *who = [text(r) componentsSeparatedByString:@":"][0];
        if ([who isEqual:text(l[@"program"]).lastPathComponent] || [who isEqual:text(l[@"name"])]) [s addObject:r];
        else [others addObject:who];
    }
    if ([l[@"words"] isKindOfClass:[NSArray class]] && [l[@"words"] count]) [s addObject:[@"words: " stringByAppendingString:[[l[@"words"] subarrayWithRange:NSMakeRange(0, MIN(6u, [l[@"words"] count]))] componentsJoinedByString:@" / "]]];
    NSString *all = [[s componentsJoinedByString:@". "] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return all.length > 300 ? [all substringToIndex:300] : all;
}

/* Starts the VM again if it went. False when that no longer helps. */
static int restarts;
static bool have_vm(part p) {
    int a = 0, s = 0;
    while (!vm_dir && restarts < 12 && !stopped) {
        restarts++;
        NSString *bad = vm_begin(p, &a, &s);
        if (!bad && !bring(p)) vm_stop();
    }
    return vm_dir && !stopped;
}

static bool has_job(part p, NSDictionary *app) { return [[@"\n" stringByAppendingString:jobs_of(p)] containsString:[NSString stringWithFormat:@"\napp %@\n", app[@"name"]]]; }

/* What bundled.txt says that an app needs and a test VM hasn't. */
static NSString *cant(part p, NSDictionary *app) {
    NSArray<NSString *> *two = [[@"\n" stringByAppendingString:jobs_of(p)] componentsSeparatedByString:[NSString stringWithFormat:@"\napp %@\ncan't ", app[@"name"]]];
    return two.count > 1 ? [two[1] componentsSeparatedByString:@"\n"][0] : nil;
}

/* A VM that has opened many apps holds much of the Mac's memory, so another one takes over. */
#define APPS_IN_ONE_VM 40
static int taken;

static bool one_app(part p, NSDictionary *app, bool job) {
    if (vm_dir && taken >= APPS_IN_ONE_VM) vm_stop(), restarts--;
    if (!vm_dir) taken = 0;
    taken++;
    NSMutableArray *tries = [NSMutableArray array], *screens = [NSMutableArray array], *seen = [NSMutableArray array];
    Line *l = nil;
    NSString *log = nil, *is = nil, *picture = [NSString stringWithFormat:@"pictures/%@-%@%@.jpg", name_of(p), [text(app[@"name"]) stringByReplacingOccurrencesOfString:@"/" withString:@"-"], job ? @"-job" : @""];
    for (int i = 0; i < 2; i++) {
        /* The second try is in a VM where no other app was before. */
        if (i && vm_dir && taken > 1 && ![tries.lastObject isEqual:@"no window"]) vm_stop(), restarts--, taken = 1;
        if (!have_vm(p)) return false;
        l = one_try(p, app, job, i > 0);
        if (stopped) return false;
        [tries addObject:text(l[@"verdict"])];
        NSString *fell = [l[@"fallen"] isKindOfClass:[NSArray class]] ? [l[@"fallen"] componentsJoinedByString:@", "] : @"", *looks = text(l[@"looks"]);
        if (fell.length) [seen addObject:[NSString stringWithFormat:@"programs that ended by a fault in try %d: %@", i + 1, fell]];
        if (!log && [tries.lastObject isEqual:@"draws nothing"]) log = vm_run.log.lastPathComponent;
        if (looks.length) [seen addObject:[NSString stringWithFormat:@"try %d, as app number %d of its VM: %@", i + 1, taken, looks]];
        is = judged(tries.lastObject);
        /* A part of the system that lies among the apps and only does something when it's called. */
        if ([tries.lastObject isEqual:@"ended by itself"] && ![(NSNumber *)l[@"status"] intValue] && [[text(app[@"path"]) stringByDeletingLastPathComponent] isEqual:@"/System/Library/CoreServices"]) is = @"needs", l[@"note"] = @"a part of the system that waits to be called";
        if (![is isEqual:@"passed"] || i || compares(p)) take_picture(p, app, job, at(picture));
        NSString *screen = [asks_screen() stringByAppendingString:@".png"];
        if ([tries.lastObject isEqual:@"draws nothing"] && !access(screen.fileSystemRepresentation, R_OK)) {
            NSString *to = [NSString stringWithFormat:@"%@-screen-%d.jpg", [picture stringByDeletingPathExtension], i + 1];
            if (!run_tool(@[@"/usr/bin/sips", @"-Z", @"1300", @"-s", @"format", @"jpeg", screen, @"--out", at(to)], NULL)) [screens addObject:to.lastPathComponent];
        }
        unlink(screen.fileSystemRepresentation);
        if (![is isEqual:@"failed"]) break;
    }
    if (tries.count == 2 && [is isEqual:@"passed"]) is = @"unsteady";
    /* Preview and QuickTime Player only show what they are given. Their small job gives them something. */
    NSString *lacks = cant(p, app);
    if (!job && lacks && [is isEqual:@"failed"] && [@[@"no window", @"draws nothing", @"ended by itself"] containsObject:tries.lastObject]) is = @"needs", l[@"note"] = [NSString stringWithFormat:@"%@: %@", tries.lastObject, lacks];
    else if (!job && [tries.lastObject isEqual:@"no window"] && has_job(p, app)) is = @"passed", l[@"note"] = @"no window of its own as long as it has no file, so its small job counts";
    if ([is isEqual:@"failed"] && [tries.lastObject isEqual:@"ended by itself"] && ([text(l[@"said"]) containsString:@"not in dyld cache"] || [text(l[@"said"]) containsString:@"missing weak symbol"])) is = @"needs", l[@"note"] = @"a library that isn't in this system";
    if (([is isEqual:@"passed"] || [is isEqual:@"needs"]) && !compares(p)) [NSFileManager.defaultManager removeItemAtPath:at(picture) error:nil];
    Line *k = [@{@"part": name_of(p), @"what": job ? @"job" : @"app", @"app": text(app[@"name"]), @"path": text(app[@"path"]), @"result": is, @"verdicts": tries, @"seen": [[seen arrayByAddingObject:seen_in(l)] componentsJoinedByString:@". "], @"took": l[@"took"]} mutableCopy];
    if (screens.count) k[@"screens"] = screens;
    if (log) k[@"log"] = log;
    for (NSString *n in @[@"ms to window", @"ms to picture", @"log", @"colors", @"size"]) if (l[n]) k[n] = l[n];
    if (!access(at(picture).fileSystemRepresentation, R_OK)) k[@"picture"] = picture.lastPathComponent;
    keep(k);
    say([NSString stringWithFormat:@"tests: %@, %@%@: %@%@", name_of(p), app[@"name"], job ? @", its small job" : @"", is, [is isEqual:@"passed"] ? @"" : [NSString stringWithFormat:@" (%@)", [tries componentsJoinedByString:@", then: "]]]);
    return true;
}

static bool is_done(NSArray<NSDictionary *> *all, NSString *part, NSString *what, NSString *path) {
    for (NSDictionary *d in all) if ([d[@"part"] isEqual:part] && [d[@"what"] isEqual:what] && (!path || [d[@"path"] isEqual:path]) && !part_skipped(d)) return true;
    return false;
}

/* Whether the run itself brought a part's files and hasn't deleted them since. */
static bool is_mine(NSString *part) {
    bool mine = false;
    for (NSDictionary *d in lines_of(at(@"steps.jsonl"))) if ([d[@"part"] isEqual:part]) mine = [d[@"what"] isEqual:@"mine"] || (mine && ![d[@"what"] isEqual:@"deleted"]);
    return mine;
}

static NSString *cache(void) {
    return getenv("UVM_CACHE") ? @(getenv("UVM_CACHE")) : [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
}

static bool here(part p) {
    NSString *first = cache();
    NSString *d = [p.kind isEqual:@"full"] ? [NSString stringWithFormat:@"%@/full-macos/%@/user.img", first, p.version] : [p.version isEqual:@"27.3.1"] ? [first stringByAppendingPathComponent:@"complete.txt"] : [NSString stringWithFormat:@"%@/%@/complete.txt", first, release_folder(release_named(p.version))];
    return !access(d.fileSystemRepresentation, F_OK);
}

/* The part's apps, from the system itself. */
static NSArray<NSDictionary *> *apps_in(part p) {
    NSString *file = at([NSString stringWithFormat:@"apps/%@.jsonl", name_of(p)]);
    if (access(file.fileSystemRepresentation, R_OK)) {
        NSMutableData *out = [NSMutableData data];
        if (!have_vm(p) || inside(vm_dir, apps_line(p, @"list"), nil, 60, out)) return nil;
        [out writeToFile:file atomically:YES];
    }
    NSMutableArray *all = [NSMutableArray array];
    const char *only = getenv("UVM_TESTS_ONLY");
    NSArray *names = only ? [@(only) componentsSeparatedByString:@"|"] : nil;
    for (NSDictionary *a in lines_of(file)) if ([a[@"kind"] isEqual:@"app"] && (!names || [names containsObject:text(a[@"name"])])) [all addObject:a];
    return all;
}

/* macOS gives the room of deleted files back bit by bit, so after a deletion a disk can look too full for some minutes. */
#define ROOM_COMES setting("UVM_TESTS_WAIT", 300)
static double deleted;
static bool has_room(NSString *name, double needs, double stays) {
    const double from = now(), before = free_gb();
    if (before - needs >= stays) return true;
    if (now() - deleted < ROOM_COMES) say([NSString stringWithFormat:@"tests: %@ waits until macOS gives the room of the deleted files back, %.0f GB are free and %.0f needed", name, before, needs + stays]);
    while (!stopped && now() - deleted < ROOM_COMES) {
        sleep(1);
        if (free_gb() - needs >= stays) return keep(@{@"part": name, @"what": @"waited for room", @"took": @((int)(now() - from)), @"gb": @(round(before)), @"free": @(round(free_gb()))}), true;
    }
    return false;
}

/* What the app's own folder holds in GB, or one folder in it. */
static double holds(NSString *folder) {
    char *paths[] = {(char *)folder.fileSystemRepresentation, NULL};
    double all = 0;
    FTS *t = fts_open(paths, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, NULL);
    for (FTSENT *e; t && (e = fts_read(t));) if (e->fts_info == FTS_F) all += (double)e->fts_statp->st_blocks * 512 / 1e9;
    if (t) fts_close(t);
    return all;
}

/* Brings a part's files unless they are here. A part whose files don't come ends with a line of its own, if it ENDS there. */
enum { GOT, FAILED, STOPPED };
static int fetched(part p, NSArray<NSDictionary *> *all, bool ends) {
    NSString *name = name_of(p);
    const bool full = [p.kind isEqual:@"full"];
    const double from = now(), needs = release_disk(release_named(p.version), full), stays = setting("UVM_TESTS_KEEP_GB", 35);
    part tools = {@"recovery", @"27.3.1"};
    if (here(p)) {
        if (getenv("UVM_TESTS_AS_IT_IS") && !is_done(all, name, @"get", nil)) keep(@{@"part": name, @"what": @"get", @"result": @"passed"});
        if (is_done(lines_of(at(@"steps.jsonl")), name, @"get", nil)) return GOT;
    } else if (!has_room(name, needs, stays)) {
        if (stopped) return STOPPED;
        if (ends) keep(@{@"part": name, @"what": @"end", @"result": @"no room", @"seen": [NSString stringWithFormat:@"%.0f GB are free, it needs %.0f for a while and %.0f stay free", free_gb(), needs, stays]});
        return FAILED;
    }
    if (full && !is_mine(@"27.3.1") && !here(tools)) keep(@{@"part": @"27.3.1", @"what": @"mine"});
    if (!is_mine(name) && !here(p)) keep(@{@"part": name, @"what": @"mine"});
    const double before = free_gb();
    for (int i = 0; i < 2; i++) {
        Run *r = start(full ? @[@"full", @"get", p.version] : @[@"get", p.version], @{@"UVM_KEEP_GB": [NSString stringWithFormat:@"%.0f", stays]}, at([NSString stringWithFormat:@"logs/%@-get.txt", name]));
        const bool ended = r && wait_for(r, full ? 3 * 3600 : 3600);
        if (!ended) end(r);
        if (stopped) return STOPPED;
        if (ended && !r.task.terminationStatus) return keep(@{@"part": name, @"what": @"get", @"result": @"passed", @"took": @((int)(now() - from)), @"gb": @(round((before - free_gb()) * 10) / 10)}), GOT;
        if (!i) continue;
        keep(@{@"part": name, @"what": @"get", @"result": @"failed", @"seen": ended ? last_words(r.log) : @"not ready in time", @"log": r.log.lastPathComponent ?: @""});
        if (ends) keep(@{@"part": name, @"what": @"end", @"result": @"failed", @"seen": @"its files couldn't be made"});
    }
    return FAILED;
}

/* Intel versions have a VMM and tests of their own (intel-guests/TESTS.md), which leave a line for each thing tested in results.jsonl. They delete what they made themselves. */
static bool intel_part(part p, NSDictionary *release) {
    NSString *name = name_of(p), *to = at([@"intel/" stringByAppendingString:name]), *log = at([NSString stringWithFormat:@"logs/%@.txt", name]);
    NSFileManager *files = NSFileManager.defaultManager;
    double from = now();
    say([NSString stringWithFormat:@"tests: part %@, Intel", name]);
    [files removeItemAtPath:to error:nil];
    [files createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:nil];
    has_room(name, release_disk(release, [p.kind isEqual:@"full"]), setting("UVM_TESTS_KEEP_GB", 35));
    if (stopped) return false;
    NSDictionary *more = @{@"UVM_TESTS_CACHE": [cache() stringByAppendingPathComponent:@"intel"], @"UVM_TESTS_KEEP_GB": [NSString stringWithFormat:@"%.0f", setting("UVM_TESTS_KEEP_GB", 35)], @"KEYS": intel_keys() ?: @""};
    Run *r = start_with(@"/bin/bash", @[[intel_tools() stringByAppendingPathComponent:@"tests.sh"], [NSString stringWithFormat:@"%@-%@", release[@"version"], release[@"build"]], p.kind, to], more, log);
    bool ended = r && wait_for(r, [p.kind isEqual:@"full"] ? 5 * 3600 : 2 * 3600);
    if (!ended) end(r);
    if (stopped) return false;
    int is = ended ? r.task.terminationStatus : -1, told = 0;
    NSString *why = nil;
    for (NSDictionary *d in lines_of([to stringByAppendingPathComponent:@"results.jsonl"])) {
        NSString *what = text(d[@"test"]), *result = text(d[@"result"]);
        Line *l = [@{@"part": name, @"what": [what isEqual:@"start"] ? @"start" : what, @"result": result} mutableCopy];
        const bool app = [what isEqual:@"app"] || [what isEqual:@"job"];
        if (app) l[@"app"] = text(d[@"name"]), l[@"path"] = text(d[@"path"]);
        if ([d[@"verdicts"] isKindOfClass:[NSArray class]]) l[@"verdicts"] = d[@"verdicts"];
        l[app ? @"ms to window" : @"ms"] = d[@"ms"] ?: @0;
        if (text(d[@"why"]).length) l[@"seen"] = text(d[@"why"]);
        NSArray<NSString *> *found = [d[@"files"] isKindOfClass:[NSArray class]] ? d[@"files"] : @[];
        for (NSString *f in found) {
            bool shows = [f hasPrefix:@"pictures/"];
            NSString *one = f.lastPathComponent, *there = [at(shows ? @"pictures" : @"logs") stringByAppendingPathComponent:one];
            [files removeItemAtPath:there error:nil];
            if ([files copyItemAtPath:[to stringByAppendingPathComponent:f] toPath:there error:nil]) l[shows ? @"picture" : @"log"] = one;
        }
        keep(l), told++;
        if ([what isEqual:@"start"] && [result isEqual:@"needs"]) is = 2, why = text(d[@"why"]);
    }
    [files removeItemAtPath:to error:nil];
    const bool began = told && is != 2;
    if (began) deleted = now();
    keep(@{@"part": name, @"what": @"end", @"result": began && ended ? @"passed" : is == 2 ? @"left out" : @"failed", @"seen": began && ended ? @"" : is == 2 ? why.length ? why : @"it couldn't begin, its log says why" : ended ? @"it ended without a result, its log says why" : @"it wasn't through in time", @"log": began && ended ? @"" : log.lastPathComponent, @"took": @((int)(now() - from))});
    say([NSString stringWithFormat:@"tests: %@: %d lines, status %d", name, told, is]);
    return true;
}

/* The window server's processor time while Terminal shows 250 lines, one after the other, in hundredths of a second, or -1. */
static int scrolling(void) {
    NSMutableData *out = [NSMutableData data];
    NSString *line = @"export __OSINSTALL_ENVIRONMENT=1 HOME=/var/root UVM_LOOK=1; cd /; b=$(ls /dev/ttys0* 2> /dev/null); A=/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal\n"
                      "/Volumes/layer-1/bin/uvm-where --run $A > /dev/null 2>&1 &\n"
                      "n=0; while [ $n -lt 100 ] && [ \"$(ls /dev/ttys0* 2> /dev/null)\" = \"$b\" ]; do n=$((n + 1)); sleep 0.1; done; sleep 2\n"
                      "T=$(ls -t /dev/ttys0* | head -1); s() { ps -axo time,comm | sed -n 's/^ *\\([0-9]*\\):\\([0-9]*\\)[.]\\([0-9]*\\) .*WindowServer$/\\1 \\2 \\3/p' | head -1; }\n"
                      "f=$(s); n=0; while [ $n -lt 250 ]; do n=$((n + 1)); echo \"$n the quick brown fox jumps over the lazy dog, and the window server moves every line above it\"; sleep 0.01; done > $T; sleep 0.5; echo \"$f $(s)\"\n";
    if (inside(vm_dir, line, nil, 60, out)) return -1;
    int m[2], s[2], h[2];
    NSString *all = [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
    return sscanf(all.UTF8String ?: "", "%d %d %d %d %d %d", &m[0], &s[0], &h[0], &m[1], &s[1], &h[1]) == 6 ? (m[1] - m[0]) * 6000 + (s[1] - s[0]) * 100 + h[1] - h[0] : -1;
}

/* Starts of macOS 11's Recovery with and without the graphics drivers in turns. The first round only warms up. */
#define ROUNDS 8
/* From which picture on an app's window looks empty on the graphics card: as the app is, and with each of our two changes to Apple's graphics framework left out (gfx/gfx.m). */
static bool looks_on(part p) {
    const char *const ways[] = {NULL, "UVM_GFX_PAGES", "UVM_GFX_MOVED"};
    for (int i = 0; i < 3; i++) @autoreleasepool {
        NSString *way = ways[i] ? [NSString stringWithFormat:@"%s=1", ways[i]] : @"as it is";
        if (is_done(lines_of(at(@"steps.jsonl")), name_of(p), @"looks", way)) continue;
        int answer = 0, screen = 0;
        NSMutableArray *told = [NSMutableArray array];
        if (ways[i]) setenv(ways[i], "1", 1);
        NSString *bad = vm_begin(p, &answer, &screen);
        if (ways[i]) unsetenv(ways[i]);
        if (stopped) return false;
        if (!bad && !bring(p)) bad = @"our test program couldn't be brought in";
        for (NSString *app in bad ? @[] : @[@"Terminal", @"DiagsLoader"]) {
            NSMutableData *out = [NSMutableData data];
            const int is = inside(vm_dir, apps_line(p, [NSString stringWithFormat:@"looks /private/tmp/looks 300 %@", app]), nil, 70, out);
            if (stopped) return false;
            NSString *said = [[[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding] ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            [told addObject:[NSString stringWithFormat:@"%@: %@", app, is || !said.length ? [NSString stringWithFormat:@"no answer (%d)", is] : [said componentsSeparatedByString:@"\n"].lastObject]];
        }
        vm_stop();
        keep(@{@"part": name_of(p), @"what": @"looks", @"path": way, @"seen": bad ?: [told componentsJoinedByString:@". "]});
    }
    return true;
}

static bool in_turns(part p) {
    NSString *whole = [@"turns-" stringByAppendingString:p.version];
    say([NSString stringWithFormat:@"tests: %@ with and without the graphics card, in turns", p.version]);
    for (int i = 0; i < ROUNDS; i++)
        for (NSString *kind in @[@"graphics", @"plain"]) @autoreleasepool {
            part one = {kind, p.version};
            take_drivers(one);
            NSString *name = name_of(one), *round = [NSString stringWithFormat:@"%d", i];
            if (is_done(lines_of(at(@"steps.jsonl")), name, @"turn", round)) continue;
            if (!here(one) && fetched(one, lines_of(at(@"steps.jsonl")), false) == STOPPED) return false;
            if (!here(one)) return keep(@{@"part": whole, @"what": @"end", @"result": @"left out", @"seen": [name stringByAppendingString:@" isn't here"]}), true;
            int answer = 0, screen = 0;
            NSString *bad = vm_begin(one, &answer, &screen);
            if (stopped) return false;
            Line *l = [@{@"part": name, @"what": @"turn", @"path": round, @"result": bad ? @"failed" : @"passed", @"ms": @(answer), @"screen": @(screen), @"seen": bad ?: @""} mutableCopy];
            if (!bad && bring(one)) {
                NSDictionary *app = nil;
                for (NSDictionary *a in apps_in(one)) if ([a[@"name"] isEqual:@"Terminal"]) app = a;
                Line *t = app ? one_try(one, app, false, false) : nil;
                for (NSString *k in @[@"ms to window", @"ms to picture"]) if (t[k]) l[k] = t[k];
                if (app && ![judged(text(t[@"verdict"])) isEqual:@"passed"]) l[@"result"] = @"failed", l[@"seen"] = [@"Terminal: " stringByAppendingString:text(t[@"verdict"])];
                if (vm_dir && i == ROUNDS - 1) l[@"scrolling"] = @(scrolling());
            }
            vm_stop();
            if (stopped) return false;
            keep(l);
        }
    part card = {@"graphics", p.version};
    take_drivers(card);
    if (!looks_on(card)) return false;
    keep(@{@"part": whole, @"what": @"end", @"result": @"passed"});
    return true;
}

static int by_size(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
/* The middle one of the rounds that count, with the smallest and the largest. */
static NSString *middle(NSArray<NSDictionary *> *all, NSString *key, NSString *more) {
    int v[ROUNDS], n = 0;
    for (NSDictionary *d in all) if (![d[@"path"] isEqual:@"0"] && [d[key] intValue] > 0 && n < ROUNDS) v[n++] = [d[key] intValue] + (more ? [d[more] intValue] : 0);
    qsort(v, (size_t)n, sizeof *v, by_size);
    return n ? [NSString stringWithFormat:@"%.2f s (%.2f to %.2f)", v[n / 2] / 1e3, v[0] / 1e3, v[n - 1] / 1e3] : @"-";
}
static NSString *turns_table(NSArray<NSDictionary *> *all, NSArray<NSString *> *names) {
    NSMutableString *r = [NSMutableString string];
    for (NSString *p in names) {
        NSMutableArray *turns = [NSMutableArray array];
        int good = 0, scrolls = -1;
        for (NSDictionary *d in all) {
            if (![d[@"part"] isEqual:p] || ![d[@"what"] isEqual:@"turn"]) continue;
            [turns addObject:d], good += [d[@"result"] isEqual:@"passed"];
            if (d[@"scrolling"]) scrolls = [d[@"scrolling"] intValue];
        }
        if (!turns.count) continue;
        if (!r.length) [r appendString:@"\n## macOS 11 with and without the graphics drivers\n\nStarts in turns, the first of each not counted: the middle one, the fastest and the slowest. Scrolling is the window server's processor time for 250 lines in Terminal.\n\n"
                                         "| macOS | starts that worked | first command | screen | Terminal's picture after its start | screen and picture | scrolling |\n|---|---|---|---|---|---|---|\n"];
        [r appendFormat:@"| %@ | %d of %lu | %@ | %@ | %@ | %@ | %@ |\n", p, good, (unsigned long)turns.count, middle(turns, @"ms", nil), middle(turns, @"screen", nil), middle(turns, @"ms to picture", nil),
                        middle(turns, @"ms to picture", @"screen"), scrolls < 0 ? @"-" : [NSString stringWithFormat:@"%.2f s", scrolls / 100.0]];
    }
    return r;
}

/* False when the run has to stop. */
static bool one_part(part p) {
    take_drivers(p);
    if ([p.kind isEqual:@"turns"]) return is_done(lines_of(at(@"steps.jsonl")), [@"turns-" stringByAppendingString:p.version], @"end", nil) || in_turns(p);
    NSString *name = name_of(p);
    bool full = [p.kind isEqual:@"full"];
    NSArray<NSDictionary *> *all = lines_of(at(@"steps.jsonl"));
    if (is_done(all, name, @"end", nil)) return true;
    NSDictionary *release = release_named(p.version);
    NSString *lacks = release_lacks(release, full);
    if (lacks) return keep(@{@"part": name, @"what": @"end", @"result": @"left out", @"seen": lacks}), true;
    if (release_is_intel(release)) return intel_part(p, release);
    double from = now();
    others = [NSCountedSet set];
    say([NSString stringWithFormat:@"tests: part %@", name]);
    const int got = fetched(p, all, true);
    if (got != GOT) return got != STOPPED;
    all = lines_of(at(@"steps.jsonl"));
    restarts = 0;
    if (!is_done(all, name, @"start", nil)) {
        NSMutableArray *tries = [NSMutableArray array];
        for (int i = 0; i < 2; i++) {
            int answer = 0, screen = 0;
            NSString *bad = vm_begin(p, &answer, &screen);
            if (stopped) return false;
            if (!bad && !bring(p)) bad = @"our test program couldn't be brought in", vm_stop();
            NSString *log = at([NSString stringWithFormat:@"logs/%@-%d.txt", name, vm_count]);
            if (bad) [tries addObject:[NSString stringWithFormat:@"%@. %@", bad, last_words(log)]];
            if (bad && !i) continue;
            keep(@{@"part": name, @"what": @"start", @"result": bad ? @"failed" : i ? @"unsteady" : @"passed", @"ms": @(answer), @"screen": @(screen), @"seen": [tries componentsJoinedByString:@" | "], @"log": bad ? log.lastPathComponent : @""});
            say([NSString stringWithFormat:@"tests: %@ starts: %@, first command after %d ms, %@ after %d ms", name, bad ?: @"passed", answer, full ? @"desktop" : @"window server", screen]);
            if (bad) return keep(@{@"part": name, @"what": @"end", @"result": @"failed", @"seen": @"it doesn't start"}), true;
            break;
        }
    }
    NSArray<NSDictionary *> *apps = apps_in(p);
    if (stopped) return false;
    if (!apps.count) keep(@{@"part": name, @"what": @"list", @"result": @"failed", @"seen": @"our test program told of no apps"});
    for (NSDictionary *a in apps) @autoreleasepool {
        NSString *path = text(a[@"path"]);
        all = lines_of(at(@"steps.jsonl"));
        if (!is_done(all, name, @"app", path) && !one_app(p, a, false)) break;
        all = lines_of(at(@"steps.jsonl"));
        bool opened = false;
        for (NSDictionary *d in all) if ([d[@"part"] isEqual:name] && [d[@"what"] isEqual:@"app"] && [d[@"path"] isEqual:path]) opened = ![d[@"result"] isEqual:@"failed"] && ![d[@"result"] isEqual:@"needs"];
        if (opened && has_job(p, a) && !is_done(all, name, @"job", path) && !one_app(p, a, true)) break;
        tests_report(folder);
    }
    if (stopped) return false;
    bool gone = !vm_dir && apps.count;
    vm_stop();
    keep(@{@"part": name, @"what": @"end", @"result": gone ? @"failed" : @"passed", @"seen": gone ? @"the VM ended too often, so its other apps weren't tried" : others_seen(), @"took": @((int)(now() - from))});
    return true;
}

/* What the run brought itself goes again. 27.3.1's recovery makes the full disks, so it goes last. */
static void tidy(part p) {
    if ([p.kind isEqual:@"turns"]) return tidy((part){@"graphics", p.version}), tidy((part){@"plain", p.version});
    take_drivers(p);
    NSString *name = name_of(p), *log = at([NSString stringWithFormat:@"logs/%@-delete.txt", name]);
    if (!is_mine(name) || getenv("UVM_TESTS_KEEP")) return;
    const double before = free_gb();
    for (int i = 0; i < 3; i++) {
        if (i) sleep(3);
        Run *r = start([p.kind isEqual:@"full"] ? @[@"full", @"delete", p.version] : @[@"delete", p.version], @{}, log);
        const bool ended = r && wait_for(r, 300);
        if (!ended) end(r);
        deleted = now();
        if (ended && !r.task.terminationStatus && !here(p)) return keep(@{@"part": name, @"what": @"deleted", @"before": @(round(before * 10) / 10), @"free": @(round(free_gb() * 10) / 10)});
    }
    keep(@{@"part": name, @"what": @"delete", @"result": @"failed", @"seen": [@"its files are still on the disk: " stringByAppendingString:last_words(log)]});
}

NSArray<NSString *> *tests_parts(NSArray<NSString *> *words) {
    NSMutableArray *parts = [NSMutableArray array];
    NSString *kind = words.firstObject, *bad = nil;
    if (![@[@"recovery", @"full", @"both"] containsObject:kind ?: @""]) {
        for (NSString *w in words) {
            NSArray<NSString *> *two = [w componentsSeparatedByString:@":"];
            NSDictionary *r = two.count == 2 ? release_named(two[1]) : nil;
            const bool old = r && [release_major(r) isEqual:@"11"] && !release_is_intel(r) && [@[@"graphics", @"plain", @"turns"] containsObject:two[0]];
            if (!r || (![two[0] isEqual:@"full"] && ![two[0] isEqual:@"recovery"] && !old)) return printf("error: \"%s\" is neither recovery:VERSION nor full:VERSION, nor graphics:, plain: or turns: with a macOS 11\n", w.UTF8String), nil;
            [parts addObject:[NSString stringWithFormat:@"%@:%@", two[0], release_name(r)]];
        }
        return parts;
    }
    words = [words subarrayWithRange:NSMakeRange(1, words.count - 1)];
    for (NSString *k in [kind isEqual:@"both"] ? @[@"recovery", @"full"] : @[kind]) {
        NSArray *picked = releases_picked(words, [k isEqual:@"full"], &bad);
        if (!picked) return printf("error: \"%s\" is no release or build in the list, no major release, and not \"all\" or \"newest\"\n", bad.UTF8String), nil;
        for (NSDictionary *r in releases_in_turn(picked)) [parts addObject:[NSString stringWithFormat:@"%@:%@", k, release_name(r)]];
    }
    return parts;
}

void tests_plan(NSArray<NSString *> *parts) {
    double gb = 0, most = 0, minutes = 0;
    int runs = 0, not = 0;
    bool tools = false;
    for (NSString *t in parts) {
        NSArray<NSString *> *w = [t componentsSeparatedByString:@":"];
        const bool full = [w[0] isEqual:@"full"];
        NSDictionary *r = release_named(w[1]);
        if (release_lacks(r, full)) { not++; continue; }
        runs++, tools = tools || (full && !release_is_intel(r));
        if (![w[0] isEqual:@"plain"] && ![w[0] isEqual:@"turns"]) gb += release_download(r, full);
        most = MAX(most, release_disk(r, full)), minutes += release_minutes(r, full);
    }
    if (tools) most += 7;
    printf("plan\t%d\t%d\t%.1f\t%.0f\t%.0f\n", runs, not, gb, most, minutes);
}

static bool there(NSString *name) { return !access(at(name).fileSystemRepresentation, R_OK); }

/* A new run leaves only the last one's results there, to be compared with. */
static void anew(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    if (there(@"steps.jsonl")) rename(at(@"steps.jsonl").fileSystemRepresentation, at(@"last.jsonl").fileSystemRepresentation);
    for (NSString *n in @[@"logs", @"pictures", @"apps", @"parts.txt", @"through.txt", @"report.md", @"report.html", @"results.tsv", @"macos-boot-test-results.zip"]) [files removeItemAtPath:at(n) error:nil];
}

/* A run that was stopped can have files of its own on the disk. The next one deletes them, even when it begins anew. */
static NSArray<NSString *> *left_over(void) {
    NSMutableArray *left = [NSMutableArray array];
    NSString *before = [NSString stringWithContentsOfFile:at(@"parts.txt") encoding:NSUTF8StringEncoding error:nil] ?: @"";
    for (NSString *t in [before componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *w = [t componentsSeparatedByString:@":"];
        if (w.count != 2 || [w[0] isEqual:@"turns"]) continue;
        part p = {w[0], w[1]};
        take_drivers(p);
        if (is_mine(name_of(p))) [left addObject:t];
    }
    if (is_mine(@"27.3.1") && ![left containsObject:@"recovery:27.3.1"]) [left addObject:@"recovery:27.3.1"];
    return left;
}

int tests_run(NSString *to, NSArray<NSString *> *parts, bool fresh) {
    folder = to;
    NSArray<NSString *> *left = fresh ? left_over() : @[];
    if (fresh) anew();
    if (!parts.count) parts = [[NSString stringWithContentsOfFile:at(@"parts.txt") encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"];
    if (!parts.count) return printf("error: there is no run to go on with\n"), 2;
    signal(SIGTERM, stop), signal(SIGINT, stop), signal(SIGPIPE, SIG_IGN);
    for (NSString *d in @[@"", @"logs", @"pictures", @"apps"]) [NSFileManager.defaultManager createDirectoryAtPath:at(d) withIntermediateDirectories:YES attributes:nil error:nil];
    [[parts componentsJoinedByString:@"\n"] writeToFile:at(@"parts.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSTask *awake = [NSTask new];
    awake.executableURL = [NSURL fileURLWithPath:@"/usr/bin/caffeinate"];
    awake.arguments = @[@"-ims", @"-w", [NSString stringWithFormat:@"%d", getpid()]];
    [awake launchAndReturnError:nil];
    NSString *trust = at(@"apps");
    trust_all(@[beside(@"uvm-apps")], trust);
    vm_count = (int)[NSFileManager.defaultManager contentsOfDirectoryAtPath:at(@"logs") error:nil].count;
    unlink(at(@"through.txt").fileSystemRepresentation);
    rosetta_clean();
    for (NSString *t in left) {
        NSArray<NSString *> *w = [t componentsSeparatedByString:@":"];
        part p = {w[0], w[1]};
        take_drivers(p);
        keep(@{@"part": name_of(p), @"what": @"mine"});
        if (![parts containsObject:t] && ![t isEqual:@"recovery:27.3.1"]) tidy(p);
    }
    /* First every part, then once more those that had no room, then what is still there. */
    for (int round = 0; round < 3 && !stopped; round++)
        for (NSString *t in parts) @autoreleasepool {
            NSArray<NSString *> *w = [t componentsSeparatedByString:@":"];
            if (w.count != 2 || stopped) continue;
            part p = {w[0], w[1]};
            const bool tools = [t isEqual:@"recovery:27.3.1"], compared = ([p.kind isEqual:@"graphics"] || [p.kind isEqual:@"plain"]) && [parts containsObject:[@"turns:" stringByAppendingString:p.version]];
            if (round < 2 && (!round || parts_skipped(folder))) one_part(p), vm_stop(), tests_report(folder);
            if (!stopped && (round == 2 || (!tools && !compared))) tidy(p);
        }
    if (stopped) vm_stop();
    else {
        tidy((part){@"recovery", @"27.3.1"});
        const int skipped = parts_skipped(folder);
        [skipped ? [NSString stringWithFormat:@"%d", skipped] : @"" writeToFile:at(@"through.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    tests_report(folder);
    say(stopped ? @"tests: stopped. The next start goes on from here" : @"tests: through");
    return stopped ? 3 : 0;
}

static NSString *seconds_of(id ms) { return [ms intValue] > 0 ? [NSString stringWithFormat:@"%.2f s", [ms doubleValue] / 1000] : @"-"; }

/* The report and the whole table as a page, which every Mac opens. */
static NSString *page(NSString *report, NSString *table) {
    NSString *(^safe)(NSString *) = ^(NSString *s) {
        for (NSArray *a in @[@[@"&", @"&amp;"], @[@"<", @"&lt;"], @[@">", @"&gt;"]]) s = [s stringByReplacingOccurrencesOfString:a[0] withString:a[1]];
        return s;
    };
    NSMutableString *h = [NSMutableString stringWithString:@"<!doctype html><meta charset=utf-8><title>macOS Boot Test</title><style>body{font:13px -apple-system,sans-serif;margin:24px;color-scheme:light dark}"
                          "table{border-collapse:collapse;margin:12px 0}td,th{border:1px solid #8885;padding:3px 7px;text-align:left;vertical-align:top}.failed{color:#d33}.unsteady{color:#c80}.needs{opacity:.6}</style>"];
    bool in = false;
    for (NSString *l in [report componentsSeparatedByString:@"\n"]) {
        const bool row = [l hasPrefix:@"|"];
        if (row != in) [h appendString:row ? @"<table>" : @"</table>"], in = row;
        if ([l hasPrefix:@"|--"]) continue;
        if (row) [h appendFormat:@"<tr><td>%@</tr>", [[safe(l) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"| "]] stringByReplacingOccurrencesOfString:@" | " withString:@"<td>"]];
        else if ([l hasPrefix:@"#"]) [h appendFormat:@"<h2>%@</h2>", [safe(l) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]]];
        else if (l.length) [h appendFormat:@"<p>%@", [safe(l) stringByReplacingOccurrencesOfString:@"**" withString:@""]];
    }
    [h appendString:@"<h2>Everything that was tested</h2><table>"];
    for (NSString *l in [table componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *w = [safe(l) componentsSeparatedByString:@"\t"];
        if (w.count > 3) [h appendFormat:@"<tr class=%@><td>%@</tr>", w[3], [w componentsJoinedByString:@"<td>"]];
    }
    [h appendString:@"</table>"];
    return h;
}

/* Without the lines that a later one of the same part has settled: a version that had room in the end, or files that went after all. */
static NSArray<NSDictionary *> *settled(NSArray<NSDictionary *> *all) {
    NSMutableArray *kept = [NSMutableArray array];
    NSMutableSet *later = [NSMutableSet set], *gone = [NSMutableSet set];
    for (NSDictionary *d in all.reverseObjectEnumerator) {
        NSString *p = text(d[@"part"]), *what = text(d[@"what"]);
        const bool old = part_skipped(d) ? [later containsObject:p] : [what isEqual:@"delete"] && [gone containsObject:p];
        if ([what isEqual:@"deleted"]) [gone addObject:p];
        [later addObject:p];
        if (!old) [kept insertObject:d atIndex:0];
    }
    return kept;
}

/* How much of the disk was free, and what is still there. */
static NSString *disk_words(NSArray<NSDictionary *> *all) {
    NSMutableString *r = [NSMutableString string];
    NSMutableArray *skipped = [NSMutableArray array];
    double first = 0, least = 1e9, last = 0, waits = 0;
    int n = 0, waited = 0;
    for (NSDictionary *d in all) {
        if (part_skipped(d) && ![text(d[@"part"]) hasPrefix:@"turns-"]) [skipped addObject:d[@"part"]];
        if ([d[@"what"] isEqual:@"waited for room"]) waited++, waits += [d[@"took"] doubleValue];
        if (![d[@"what"] isEqual:@"deleted"] || !d[@"before"]) continue;
        const double before = [d[@"before"] doubleValue], after = [d[@"free"] doubleValue];
        if (!n++) first = before;
        least = MIN(least, before), last = after;
    }
    if (n) [r appendFormat:@"Files of %d version%s were deleted after their turn. Free before the first of these: %.0f GB, at the lowest %.0f GB, right after the last %.0f GB. ", n, n == 1 ? "" : "s", first, least, last];
    if (waited) [r appendFormat:@"%d times the test waited until macOS gave deleted files' room back, %.0f s in all. ", waited, waits];
    [r appendFormat:@"%.0f GB are free now.\n\n", free_gb()];
    NSMutableArray *stay = [NSMutableArray array];
    for (NSString *d in @[@"other-macos", @"full-macos"]) {
        NSString *in = [cache() stringByAppendingPathComponent:d];
        for (NSString *v in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:in error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
            const double gb = holds([in stringByAppendingPathComponent:v]);
            if (gb >= 0.1) [stay addObject:[NSString stringWithFormat:@"%@%@ %.1f GB", v, [d hasPrefix:@"full"] ? @" full" : @"", gb]];
        }
    }
    if (stay.count) [r appendFormat:@"Versions that stay on the disk because they were there before or are in use now: %@.\n\n", [stay componentsJoinedByString:@", "]];
    if (skipped.count) [r appendFormat:@"**Not tested, for want of room: %lu version%s.** Go On tests what is left out as soon as more of the disk is free: %@.\n\n", (unsigned long)skipped.count, skipped.count == 1 ? "" : "s", [skipped componentsJoinedByString:@", "]];
    return r;
}

int tests_report(NSString *to) {
    folder = to;
    NSArray<NSDictionary *> *all = settled(lines_of(at(@"steps.jsonl")));
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *before = [NSMutableDictionary dictionary], *is = [NSMutableDictionary dictionary];
    for (NSDictionary *d in all) if (![names containsObject:text(d[@"part"])]) [names addObject:text(d[@"part"])];
    for (NSDictionary *d in lines_of(at(@"last.jsonl"))) if (text(d[@"result"]).length) before[[NSString stringWithFormat:@"%@, %@ %@", d[@"part"], text(d[@"app"]), d[@"what"]]] = d[@"result"];
    char chip[128] = "", os[64] = "";
    size_t n = sizeof chip, m = sizeof os;
    sysctlbyname("machdep.cpu.brand_string", chip, &n, NULL, 0), sysctlbyname("kern.osproductversion", os, &m, NULL, 0);
    double least = 1e9, most = 0;
    for (NSDictionary *d in all) least = MIN(least, [d[@"load"] doubleValue]), most = MAX(most, [d[@"load"] doubleValue]);
    NSMutableString *r = [NSMutableString stringWithFormat:@"# macOS Boot Test " VERSION ": the tests that ran by themselves\n\n%s, macOS %s. The Mac's load was %.1f to %.1f. Times count from the VM's start.\n\n"
                          "| macOS | first command | screen | load | apps passed | failed | unsteady | needs what a VM lacks | small jobs passed | failed | unsteady | end |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n", chip, os, least > 1e8 ? 0 : least, most];
    NSMutableString *faults = [NSMutableString string], *table = [NSMutableString stringWithString:@"macos\twhat\tapp\tresult\tms_to_window\tms_to_picture\tload\tverdicts\tseen\n"];
    for (NSString *p in names) {
        NSCountedSet *c = [NSCountedSet set];
        NSDictionary *begun = nil, *shown = nil, *ended = nil;
        for (NSDictionary *d in all) {
            if (![d[@"part"] isEqual:p]) continue;
            NSString *what = text(d[@"what"]), *result = text(d[@"result"]), *key = [NSString stringWithFormat:@"%@, %@ %@", p, text(d[@"app"]), what];
            if (result.length) is[key] = result;
            [c addObject:[NSString stringWithFormat:@"%@ %@", what, result]];
            if ([what isEqual:@"start"]) begun = d;
            if ([what isEqual:@"screen"]) shown = d;
            if ([what isEqual:@"end"]) ended = d;
            if (!result.length) continue;
            NSString *verdicts = [d[@"verdicts"] isKindOfClass:[NSArray class]] ? [d[@"verdicts"] componentsJoinedByString:@", then: "] : @"";
            [table appendFormat:@"%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\n", p, what, text(d[@"app"]), result, d[@"ms to window"] ?: @"", d[@"ms to picture"] ?: @"", d[@"load"], verdicts, [text(d[@"seen"]) stringByReplacingOccurrencesOfString:@"\t" withString:@" "]];
            if ([result isEqual:@"failed"] || [result isEqual:@"unsteady"] || ([result isEqual:@"left out"] && [d[@"log"] length]))
                [faults appendFormat:@"- **%@, %@%@**: %@%@%@%@%@\n", p, text(d[@"app"]).length ? text(d[@"app"]) : what, [what isEqual:@"job"] ? @", small job" : @"", result, verdicts.length ? [NSString stringWithFormat:@" (%@)", verdicts] : @"",
                                      text(d[@"seen"]).length ? [@". " stringByAppendingString:text(d[@"seen"])] : @"", d[@"picture"] ? [NSString stringWithFormat:@". Picture %@", d[@"picture"]] : @"", text(d[@"log"]).length ? [NSString stringWithFormat:@". Log %@", d[@"log"]] : @""];
        }
        #define N(k) (unsigned long)[c countForObject:k]
        [r appendFormat:@"| %@ | %@ | %@ | %@ | %lu | %lu | %lu | %lu | %lu | %lu | %lu | %@ |\n", p, seconds_of(begun[@"ms"]), seconds_of(shown[@"ms"] ?: begun[@"screen"]), begun[@"load"] ?: @"-", N(@"app passed"), N(@"app failed"), N(@"app unsteady"), N(@"app needs") + N(@"job needs"),
                        N(@"job passed"), N(@"job failed"), N(@"job unsteady"), !ended ? @"under way" : [ended[@"result"] isEqual:@"passed"] ? @"through" : text(ended[@"seen"]).length ? ended[@"seen"] : ended[@"result"]];
    }
    if ([[names componentsJoinedByString:@" "] containsString:@"+graphics-"])
        [r appendString:@"\nNAME+graphics-VERSION: this Recovery drew with the Mac's graphics card, with drivers of that macOS version's full system, which it lacks itself. For 11.0.1 to 11.3.1 that's another release, 11.4, so those aren't that macOS alone.\n"];
    [r appendString:turns_table(all, names)];
    if (before.count) {
        NSMutableArray *fresh = [NSMutableArray array], *cured = [NSMutableArray array];
        for (NSString *k in [is.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            bool was = [before[k] isEqual:@"failed"], now_bad = [is[k] isEqual:@"failed"];
            if (before[k] && now_bad && !was) [fresh addObject:k];
            if (before[k] && was && !now_bad) [cured addObject:k];
        }
        [r appendFormat:@"\n## Against the run before\n\nNew faults: %@.\n\nCured: %@.\n", fresh.count ? [fresh componentsJoinedByString:@"; "] : @"none", cured.count ? [cured componentsJoinedByString:@"; "] : @"none"];
    }
    NSMutableString *looks = [NSMutableString string];
    for (NSDictionary *d in all) if ([d[@"what"] isEqual:@"looks"]) [looks appendFormat:@"- %@, %@: %@\n", d[@"part"], d[@"path"], d[@"seen"]];
    if (looks.length) [r appendFormat:@"\n## Pictures of a window in a row, on the graphics card\n\n%@", looks];
    [r appendFormat:@"\n## Disk\n\n%@", disk_words(all)];
    [r appendFormat:@"\n## What didn't pass\n\n%@", faults.length ? faults : @"Nothing.\n"];
    [clean(r) writeToFile:at(@"report.md") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [page(clean(r), clean(table)) writeToFile:at(@"report.html") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [clean(table) writeToFile:at(@"results.tsv") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    /* One file to hand on: the tables, and logs and pictures of what failed. */
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *box = at(@"macos-boot-test-results"), *zip = at(@"macos-boot-test-results.zip"), *fresh = at(@"results.new.zip");
    [files removeItemAtPath:box error:nil], [files removeItemAtPath:fresh error:nil];
    [files createDirectoryAtPath:box withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *f in @[@"report.md", @"report.html", @"results.tsv"]) [files copyItemAtPath:at(f) toPath:[box stringByAppendingPathComponent:f] error:nil];
    for (NSDictionary *d in all) {
        for (NSString *n in [d[@"screens"] isKindOfClass:[NSArray class]] ? d[@"screens"] : @[]) [files copyItemAtPath:at([@"pictures" stringByAppendingPathComponent:n]) toPath:[box stringByAppendingPathComponent:n] error:nil];
        if (d[@"picture"]) [files copyItemAtPath:at([@"pictures" stringByAppendingPathComponent:d[@"picture"]]) toPath:[box stringByAppendingPathComponent:d[@"picture"]] error:nil];
        if (!text(d[@"log"]).length || [d[@"result"] isEqual:@"passed"]) continue;
        NSString *log = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:at([@"logs" stringByAppendingPathComponent:d[@"log"]])] ?: [NSData data] encoding:NSISOLatin1StringEncoding];
        if (log.length > 60000) log = [log substringFromIndex:log.length - 60000];
        [clean(log) writeToFile:[box stringByAppendingPathComponent:d[@"log"]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if (!run_tool(@[@"/usr/bin/ditto", @"-c", @"-k", @"--norsrc", @"--noextattr", @"--noqtn", @"--keepParent", box, fresh], NULL)) rename(fresh.fileSystemRepresentation, zip.fileSystemRepresentation);
    [files removeItemAtPath:box error:nil];
    return 0;
}
