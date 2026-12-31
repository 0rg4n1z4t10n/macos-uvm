/* The window: a list of macOS versions with what each holds. Starts uvm-boot-test for what is picked and shows what it prints. BootTest --picture FILE draws the window into a PNG and ends. */
#import <AppKit/AppKit.h>
#import "releases.h"
#import "tests-window.h"
#include "apps-known.h"
#include "stamp.h"
#include <fts.h>
#include <sys/mount.h>
#include <sys/stat.h>
#ifdef LAB
#include "lab.h"
#endif

static NSString *const facts[][2] = {
    {@"Downloads", @"@DOWNLOAD@ from Apple's download server, once, and the keys for two parts from Apple's key server. Safari and Calculator download 2.5 GB more, once. Another macOS downloads about 0.5 to 1.7 GB, and all of a macOS 11 to 17 GB, once for each version; the list has each one's size. A download that breaks off goes on from there at the next start. Nothing is uploaded."},
    {@"Disk", @"@DISK@ in ~/Library/Caches/macos-uvm-boot-test, and @SAFARI@ more with Safari or Calculator, which need 20 GB free while their disks are made. Another macOS takes about 4 to 6 GB for each version, and a macOS 11 that draws on the graphics card, as 11.3 to 11.7.10 do by themselves, about 2 GB more. Delete takes away one version, Remove Files all. 16 GB of the disk stay free: a download waits for room, and stops with a message after 10 minutes."},
    {@"Permissions", @"None. No administrator password and no change to system settings. The virtual machine sees no files of this Mac but a copy of its Calculator. It opens captive.apple.com and www.apple.com, and the pages you visit in a browser there, through this Mac's connection."},
    {@"Load", @"Up to 8 GB of memory and four processor cores, for 12 minutes at most after the download, about 2 for Test Drawing. Each further VM takes as much again. What you start with Start runs until you quit the app or press Stop; what you open from the menu Open in the VM also ends by itself after 20 minutes."},
    {@"Automatic tests", @"Their window says what your choice downloads, how much of the disk it takes at one time and about how long it runs. 35 GB of the disk stay free. One virtual machine runs at a time, without windows, with up to 8 GB of memory and 8 processor cores, and the Mac stays awake. A version's files are deleted after its turn, unless they were here before. For all of macOS 13 and later, Apple's signing service is asked once for each version, with a made-up number and nothing of this Mac or of you. The results stay here until you save them: this Mac's chip and macOS version, what each app did, and pictures and logs of the virtual machine for what failed."},
    {@"Report", @"Chip, macOS version, timings and the test kernel's log. No names, serial numbers or files."}};
static NSString *const about = @"Starts macOS in small virtual machines. Pick a version, then one of its apps or its whole desktop, and press Start. Several can run at once.";
static NSString *const apps[][2] = {{@"Terminal", @"terminal"}, {@"Calculator (with Safari's files)", @"calculator"}, {@"Disk Utility", @"disk-utility"}, {@"Startup Disk", @"startup-disk"}, {@"RepairAssistant", @"repair-assistant"}, {@"Web Browser", @"web-browser"}, {@"Safari (2.5 GB more)", @"safari"}};
#ifndef PREVIEW
static NSString *const remote_key = @"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLbX6/YFC10rb+chUPq0CfEEqzHklSRnNPiMUGryLED uvm-remote"; /* its private half is only on the machine that Claude works on */
#endif
#define COUNT(a) (sizeof(a) / sizeof *(a))

/* The full systems that were made and measured take this much, in GB; the others about as much as their libraries (0 is unknown). */
static const struct { NSString *version; double disk; } full_disks[] = {{@"27.3.1", 17}, {@"26.6.2", 20}, {@"15.6.1", 18}, {@"14.6.1", 16}, {@"13.6", 14}, {@"12.6.1", 16}};
#define FIRST @"27.3.1"
#define DISK 4.5 /* what a recovery's disks take beside the download, at most */
#define MORE_DOWNLOAD 2.5 /* Safari and Calculator, which need libraries of the full system */
#define MORE_DISK 7.9
#define STAYS_FREE 17.2 /* the 16 GB of 2^30 bytes that fetch.m keeps free */

/* One program of ours at work: a VM, a download, a session. */
@interface Job : NSObject
@property (nonatomic, strong) NSTask *task;
@property (nonatomic, copy) NSArray<NSString *> *arguments;
@property (nonatomic, copy) NSString *title, *version, *doing, *stage, *wrong;
@property (nonatomic, strong) NSMutableString *log;
@property (nonatomic, strong) NSDate *until; /* when a session ends by itself */
@property (nonatomic, strong) NSTextField *line;
@property (nonatomic) BOOL ended, stopped, ready;
@end
@implementation Job
@end

/* Something to start in a version: WHAT is its name for uvm-boot-test. */
@interface Choice : NSObject
@property (nonatomic, copy) NSString *what, *name, *kind, *tested;
@end
@implementation Choice
@end

@interface BootTest : NSObject <NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@end

@implementation BootTest {
    TestsWindow *tests;
    NSWindow *window;
    NSButton *check, *report, *copy, *save, *clean, *go, *delete;
    NSTextField *banner, *says_line, *nothing;
    NSStackView *banner_row, *running;
    NSPopUpButton *open, *remote, *logs;
    NSSegmentedControl *kind_of_system;
    NSButton *quick_start, *graphics;
    NSSearchField *search;
    NSTableView *version_table, *app_table;
    NSTextView *text;
    NSMutableArray<Job *> *jobs; /* the newest last, also those that ended */
    Job *shown_job;
    NSString *version;
    NSArray<Choice *> *choices;
    NSDictionary<NSString *, NSNumber *> *takes; /* GB on the disk of each version */
    NSMutableSet<NSString *> *asked; /* versions whose own files were asked for their apps */
    NSTask *asks; /* one of those versions */
    BOOL counting, filling, closed;
    double shown; /* when this app's window was there */
    int starts;
}

static NSString *in_caches(NSString *name) {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [folder stringByAppendingPathComponent:name];
}

/* The lists show each major release under a line of its own. */
static NSArray *version_rows(void) {
    static NSMutableArray *rows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rows = [NSMutableArray array];
        NSString *major = nil;
        for (NSDictionary *r in releases_all()) {
            if (![major isEqual:release_major(r)]) [rows addObject:major = release_major(r)];
            [rows addObject:r];
        }
    });
    return rows;
}
static NSString *version_at(NSInteger row) { return row >= 0 && [version_rows()[(NSUInteger)row] isKindOfClass:[NSDictionary class]] ? release_name(version_rows()[(NSUInteger)row]) : nil; }
static NSUInteger row_of(NSString *v) {
    NSUInteger n = 0;
    for (id r in version_rows()) if ([r isKindOfClass:[NSDictionary class]] && [release_name(r) isEqual:v]) return n; else n++;
    return 1;
}
static double recovery_gb(NSString *v) { return release_download(release_named(v), false); }
static NSString *full_lacks(NSString *v) { return release_unopened(release_named(v), true); }
static double full_gb(NSString *v) { return full_lacks(v) ? 0 : release_download(release_named(v), true); }
static double full_disk(NSString *v) {
    for (size_t i = 0; i < COUNT(full_disks); i++) if ([full_disks[i].version isEqual:v]) return full_disks[i].disk;
    return 18;
}

/* The folder of a version's files for its next start, and the one with all of its files. That of the first one also holds the others and the session's. */
static NSString *folder_of(NSString *v) { return in_caches(release_folder(release_named(v))); }
static NSString *whole_folder(NSString *v) { return [v isEqual:FIRST] ? in_caches(@"") : [in_caches(@"other-macos") stringByAppendingPathComponent:v]; }

/* Whether macOS 11's Recovery may use graphics drivers from elsewhere. Every program that this app starts goes by it. */
/* What the user chose for the graphics card in macOS 11: "on", "off", or nil for our own list of releases that passed. 0.0.67 knew only off. */
static NSString *drivers_choice(void) {
    NSUserDefaults *kept = NSUserDefaults.standardUserDefaults;
    return [kept stringForKey:@"OldGraphics"] ?: [kept boolForKey:@"OldGraphicsOff"] ? @"off" : nil;
}
static void take_drivers(void) { drivers_choice() ? setenv("OLD_GRAPHICS", drivers_choice().UTF8String, 1) : unsetenv("OLD_GRAPHICS"); }
static BOOL has(NSString *v, NSString *file) { return !access([folder_of(v) stringByAppendingPathComponent:file].fileSystemRepresentation, R_OK); }
static BOOL is_here(NSString *v) { return has(v, @"base.img") && has(v, @"base-recipe.txt") && has(v, @"complete.txt"); }

/* The full system of a version has a folder of its own. In the lists it goes by this name. */
static NSString *full_name(NSString *v) { return [@"full " stringByAppendingString:v]; }
static NSString *full_folder(NSString *v) { return [in_caches(@"full-macos") stringByAppendingPathComponent:v]; }
/* Those that went from the download to the desktop with this app's own steps on a real Mac. */
static BOOL full_was_tried(NSString *v) { return [@[@"26.6.2", @"14.6.1", @"13.6", @"12.6.1"] containsObject:v]; }
/* Those whose apps open without the desktop (one_app in full/full.m), and the apps that were seen to do so. */
static BOOL full_alone(NSString *v) { return [v isEqual:@"27.3.1"]; }
static BOOL seen_alone(NSString *v, NSString *app) { return full_alone(v) && [@[@"Calculator", @"Terminal", @"Safari", @"TextEdit", @"System Settings"] containsObject:app]; }
static BOOL full_is_here(NSString *v) { return !access([full_folder(v) stringByAppendingPathComponent:@"user.img"].fileSystemRepresentation, R_OK); }

static double free_gb(void) {
    struct statfs s;
    return statfs(in_caches(@"").fileSystemRepresentation, &s) ? 0 : (double)s.f_bavail * s.f_bsize / 1e9;
}

static double gb_in(NSString *folder, BOOL first) {
    char *const at[] = {(char *)(uintptr_t)folder.fileSystemRepresentation, NULL};
    double sum = 0;
    FTS *t = fts_open(at, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    for (FTSENT *e; t && (e = fts_read(t));) {
        if (first && e->fts_level == 1 && (!strcmp(e->fts_name, "lab") || !strcmp(e->fts_name, "other-macos") || !strcmp(e->fts_name, "full-macos"))) fts_set(t, e, FTS_SKIP);
        else if (e->fts_info == FTS_F) sum += (double)e->fts_statp->st_blocks * 512;
    }
    if (t) fts_close(t);
    return sum / 1e9;
}

static NSTextField *label(NSString *s, BOOL bold);
static NSString *gb(double n) { return [NSString stringWithFormat:n < 9.95 ? @"%.1f GB" : @"%.0f GB", n]; }

/* An experiments session can read this file, and nothing else about what the Mac's user does, so that it times nothing meanwhile. */
static void tell_running(BOOL is) { [is ? @"yes\n" : @"no\n" writeToFile:in_caches(@"vm-running") atomically:YES encoding:NSUTF8StringEncoding error:nil]; }

#ifndef PREVIEW
static NSString *remote_name(void) {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    if (![NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:@"tunnel"]]) return nil;
    return [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"name"] encoding:NSUTF8StringEncoding error:nil];
}

#endif

static NSTask *tool(NSArray<NSString *> *arguments) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Helpers/uvm-boot-test"]];
    t.arguments = arguments;
    return t;
}

static BOOL is_session(Job *j) { return [j.arguments[0] isEqual:@"lab"] || [j.arguments[0] hasPrefix:@"remote"]; }
static BOOL measures(Job *j) { return [@[@"check", @"report", @"compare"] containsObject:j.arguments[0]]; }
static BOOL runs_vm(Job *j) { return measures(j) || [@[@"open", @"quick", @"tests"] containsObject:j.arguments[0]] || ([j.arguments[0] isEqual:@"full"] && [j.arguments[1] isEqual:@"open"]); }

- (NSArray<Job *> *)working {
    NSMutableArray *all = [NSMutableArray array];
    for (Job *j in jobs) if (!j.ended) [all addObject:j];
    return all;
}

- (void)update {
    BOOL measuring = NO, any = NO, vm = NO;
    Job *session = nil, *tunnel = nil;
    for (Job *j in self.working) {
        any = YES;
        measuring |= measures(j);
        vm |= runs_vm(j);
        if (is_session(j)) session = j;
        if ([j.arguments[0] hasPrefix:@"tunnel"]) tunnel = j;
        j.line.stringValue = [NSString stringWithFormat:@"%@: %@", j.title, j.stopped ? @"is being stopped" : j.doing];
    }
    check.enabled = report.enabled = !measuring;
    remote.enabled = !session && !tunnel;
    clean.enabled = !any;
    NSString *says = [NSString stringWithFormat:[session.arguments[0] isEqual:@"lab"] ? @"Remote experiments on this Mac until %@" : @"Remote session open until %@",
                                                [NSDateFormatter localizedStringFromDate:session.until ?: NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle]];
    banner_row.hidden = !session;
    banner.stringValue = session ? [says stringByAppendingString:@" at the latest. End Session ends it, and not your own VMs."] : @"";
    window.title = session ? [@"macOS Boot Test @VERSION@: r" stringByAppendingString:[says substringFromIndex:1]] : @"macOS Boot Test @VERSION@";
    /* The window may be closed while a session runs, but it stays in sight. */
    NSApp.dockTile.badgeLabel = session ? @"remote" : nil;
    nothing.hidden = any;
    copy.enabled = save.enabled = shown_job.log.length > 0;
    Job *all = nil;
    for (Job *j in self.working) if ([j.arguments[0] isEqual:@"tests"]) all = j;
    [tests runs:!all ? nil : all.stopped ? @"is being stopped" : all.doing];
    [self describe];
    static BOOL told, before;
    if (!told || before != vm) tell_running(vm), told = YES, before = vm;
    if (!any && closed) [NSApp terminate:nil];
}

/* The version as the lists have it now: its recovery, or its full system. */
- (NSString *)picked { return kind_of_system.selectedSegment == 1 ? full_name(version) : version; }

/* The line under the lists, and what the buttons beside it can do. */
- (void)describe {
    BOOL full = kind_of_system.selectedSegment == 1, busy = NO;
    NSString *lacks = release_unopened(release_named(version), full);
    for (Job *j in self.working) busy |= [j.version isEqual:self.picked];
    double here = takes[self.picked].doubleValue, recovery = recovery_gb(version);
    NSString *says;
    if (lacks) says = [NSString stringWithFormat:full ? @"All of macOS %@ can't be started: %@." : @"macOS %@'s Recovery can't be started: %@.", version, lacks];
    else if (full && full_is_here(version)) says = [NSString stringWithFormat:@"The full macOS %@ is on this Mac and takes %@.", version, gb(here)];
    else if (full) says = [NSString stringWithFormat:@"The full macOS %@ downloads %@ from Apple, once, and takes about %@ then, 11 GB more while it is made.", version, gb(full_gb(version)), gb(full_disk(version))];
    else if (is_here(version)) says = [NSString stringWithFormat:@"macOS %@'s recovery is on this Mac and takes %@.", version, gb(here)];
    else says = [NSString stringWithFormat:@"macOS %@'s recovery downloads %@ from Apple, once, and takes up to %@ then.", version, recovery ? gb(recovery) : @"about 1 to 1.6 GB", gb((recovery ?: 1.6) + DISK)];
    if (full && full_gb(version) && !full_was_tried(version)) says = [says stringByAppendingString:full_alone(version) ? @" Its desktop and five of its apps have opened with this app, but its download hasn't been tried from start to end." : @" It hasn't been tried with this app yet. 26.6.2, 14.6.1, 13.6 and 12.6.1 have."];
    NSInteger row = app_table.selectedRow;
    quick_start.hidden = !full || ![version isEqual:FIRST] || row < 0 || row >= (NSInteger)choices.count || ![choices[(NSUInteger)row].what hasPrefix:@"/"];
    NSDictionary *release = release_named(version);
    NSString *drivers = release_drivers(release);
    graphics.hidden = full || lacks || ![release_major(release) isEqual:@"11"] || release_is_intel(release);
    graphics.state = drivers ? NSControlStateValueOn : NSControlStateValueOff;
    graphics.toolTip = [@"For all versions of macOS 11. Off: the VM's processors draw, and nothing comes from another system." stringByAppendingString:release_drivers_tried(release) ? @" On, a version downloads up to 80 MB more and takes about 2 GB more of the disk. DiagsLoader can look empty when another app was open in the same VM before." : @" Not all apps of this version's Recovery have passed with it yet, so it's off until you turn it on."];
    if (!graphics.hidden && drivers) says = [says stringByAppendingFormat:[drivers isEqual:version] ? @" It draws on the Mac's graphics card, with three files from the full macOS %@." : @" It draws on the Mac's graphics card with the drivers of macOS %@, since it has none for a VM.", drivers];
    if (self.quick) says = [says stringByAppendingString:@" This app opens on Recovery's kernel with the full system's own files, for a user \"tester\" without a login. The first such start prepares that for about a minute and takes about 0.1 GB, the later ones show the app after 2 to 3 s."];
    else if (full && full_gb(version) && row >= 0 && row < (NSInteger)choices.count && [choices[(NSUInteger)row].what hasPrefix:@"/"])
        says = [says stringByAppendingString:full_alone(version) ? @" This app opens alone, without the desktop, from a second disk that the first one of them makes, about 2 GB. Most of macOS's services are off then, so parts of an app may fail: location, calls, sharing, Siri." : @" This app opens on the full desktop. Without it, apps open in 27.3.1 only so far."];
    says_line.stringValue = [says stringByAppendingFormat:@" The disk has %@ free, and 16 GB of it stay free.", gb(free_gb())];
    if (!full && row == 0 && choices.count && !choices[0].what.length && !search.stringValue.length)
        says_line.stringValue = @"The whole Recovery can't be started: its first page asks Apple whether the Mac is activated, which a VM can't answer. Its apps and screens open one by one.";
    go.enabled = row >= 0 && row < (NSInteger)choices.count && choices[(NSUInteger)row].what.length;
    delete.enabled = !busy && here > 0.05;
    delete.title = [NSString stringWithFormat:@"Delete %@…", self.picked];
}

- (void)pickGraphics:(id)sender {
    [NSUserDefaults.standardUserDefaults setObject:graphics.state == NSControlStateValueOff ? @"off" : @"on" forKey:@"OldGraphics"];
    take_drivers();
    [self fillVersions];
    [self fillApps];
}

- (BOOL)quick { return !quick_start.hidden && quick_start.state == NSControlStateValueOn; }

- (NSString *)stateOf:(NSString *)v {
    BOOL full = kind_of_system.selectedSegment == 1;
    if (release_unopened(release_named(v), full)) return @"not yet";
    NSString *name = full ? full_name(v) : v;
    for (Job *j in self.working) if ([j.version isEqual:name] && !is_session(j)) return j.doing;
    if (full) return full_is_here(v) ? @"ready" : takes[name].doubleValue > 0.05 ? @"part is here" : @"not here";
    return is_here(v) ? @"ready" : takes[v].doubleValue > 0.05 ? @"part is here" : @"not here";
}

/* Counts what each version takes, beside the window, then shows it. */
- (void)refresh {
    if (counting) return;
    counting = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary *all = [NSMutableDictionary dictionary];
        for (NSDictionary *r in releases_all()) {
            NSString *v = release_name(r);
            if (!access(whole_folder(v).fileSystemRepresentation, F_OK)) all[v] = @(gb_in(whole_folder(v), [v isEqual:FIRST]));
            if (!access(full_folder(v).fileSystemRepresentation, F_OK)) all[full_name(v)] = @(gb_in(full_folder(v), NO));
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->takes = all;
            self->counting = NO;
            [self fillVersions];
            [self update];
        });
    });
}

- (void)fillVersions {
    filling = YES;
    [version_table reloadData];
    [version_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row_of(version)] byExtendingSelection:NO];
    filling = NO;
}

static Choice *choice(NSString *what, NSString *name, NSString *kind, NSString *tested) {
    Choice *c = [Choice new];
    c.what = what;
    c.name = name;
    c.kind = kind;
    c.tested = tested;
    return c;
}

/* How an app's test went, from the table of all apps (docs/apps). As long as that has none: what was seen to open, by hand or in a timed start. */
static NSString *tested(NSString *v, NSString *name) {
    static NSString *const none = @"not tested";
    for (size_t i = 0; i < COUNT(known_apps); i++)
        if ([known_apps[i][0] isEqual:v] && [known_apps[i][2] isEqual:name] && ![known_apps[i][4] isEqual:none]) return known_apps[i][4];
    if ([@[@"11.6", @"11.3.1", @"11.2.3", @"11.1"] containsObject:v]) return none;
    NSArray *all = @[@"Terminal", @"Disk Utility", @"Web Browser", @"Safari"], *first = @[@"Startup Disk", @"RepairAssistant", @"Calculator"];
    return [all containsObject:name] || ([v isEqual:FIRST] && [first containsObject:name]) ? @"opens" : none;
}

/* The version in the catalogue that stands for this one: itself, or one of the same major release, whose recovery has the same apps but for a few. */
static NSString *known_as(NSString *v) {
    NSString *near = nil;
    for (size_t i = 0; i < COUNT(known_apps); i++) {
        if ([known_apps[i][0] isEqual:v]) return v;
        if (known_apps[i][0].intValue == v.intValue) near = known_apps[i][0];
    }
    return near;
}

/* The apps of a version: from its own files if they are here, else from the catalogue of Apple's images, else the three that every recovery has. REST says that there are more. */
static NSArray<Choice *> *choices_for(NSString *v, BOOL *rest) {
    NSMutableArray<Choice *> *all = [NSMutableArray array];
    NSString *own = [NSString stringWithContentsOfFile:[folder_of(v) stringByAppendingPathComponent:@"apps-1.txt"] encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSArray<NSString *> *> *kinds = @[@[@"app", @"app"], @[@"part", @"part of the system"], @[@"own screen", @"recovery starts it itself"]];
    BOOL browser = NO, first = [v isEqual:FIRST];
    NSString *as = known_as(v), *like = !as || [as isEqual:v] ? @"" : [@", as in " stringByAppendingString:as];
    for (NSArray<NSString *> *kind in kinds) {
        for (NSString *l in [own componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *w = [l componentsSeparatedByString:@"\t"];
            if (w.count == 4 && [w[0] isEqual:kind[0]]) [all addObject:choice([@"app:" stringByAppendingString:w[2]], w[1], kind[1], tested(v, w[1]))];
        }
        for (size_t i = 0; i < COUNT(known_apps) && !own.length; i++)
            if ([known_apps[i][0] isEqual:as] && [known_apps[i][1] isEqual:kind[0]]) [all addObject:choice([@"app:" stringByAppendingString:known_apps[i][3]], known_apps[i][2], [kind[1] stringByAppendingString:like], tested(v, known_apps[i][2]))];
    }
    *rest = !all.count || like.length;
    if (!all.count) {
        [all addObject:choice(@"terminal", @"Terminal", @"app", tested(v, @"Terminal"))];
        [all addObject:choice(@"disk-utility", @"Disk Utility", @"app", tested(v, @"Disk Utility"))];
    }
    for (Choice *c in all) browser |= [c.name isEqual:@"Safari"] || [c.name isEqual:@"Web Browser"];
    NSString *name = v.intValue < 26 ? @"Safari" : @"Web Browser";
    if (!browser) [all insertObject:choice(@"web-browser", name, @"app", tested(v, name)) atIndex:0];
    if (first) {
        [all insertObject:choice(@"safari", @"Safari of the full system", @"app, 2.5 GB more", tested(v, @"Safari")) atIndex:0];
        [all insertObject:choice(@"calculator", @"Calculator of this Mac", @"app, 2.5 GB more", tested(v, @"Calculator")) atIndex:0];
    }
    [all insertObject:choice(@"", @"The whole Recovery isn't available", @"Apple's check stops it", @"") atIndex:0];
    return all;
}

/* The full system, or one of its apps. The catalogue has the system's own image, and since macOS 13 Safari comes in an image beside it. */
static NSArray<Choice *> *choices_of_full(NSString *v) {
    NSMutableArray<Choice *> *all = [NSMutableArray array];
    if (!full_gb(v)) return all;
    [all addObject:choice(@"desktop", @"The whole system, with its desktop", @"its screen in one window", full_was_tried(v) || full_alone(v) ? @"opens" : @"not tested")];
    NSString *how = full_alone(v) ? @"opens alone" : @"opens on the desktop";
    BOOL browser = NO;
    for (int part = 0; part < 2; part++)
        for (size_t i = 0; i < COUNT(known_full); i++) if ([known_full[i][0] isEqual:v] && [known_full[i][2] hasPrefix:@"/System/Library/"] == part) {
            [all addObject:choice(known_full[i][2], known_full[i][1], part ? @"part of the system" : how, seen_alone(v, known_full[i][1]) ? @"opens" : known_full[i][3])];
            browser |= [known_full[i][1] isEqual:@"Safari"];
        }
    if (all.count > 1 && !browser) [all insertObject:choice(@"/Applications/Safari.app", @"Safari", how, @"not tested") atIndex:1];
    if (all.count == 1) [all addObject:choice(@"", @"Its apps aren't listed yet: open them from its Dock", @"", @"")];
    return all;
}

- (void)fillApps {
    BOOL rest = NO, full = kind_of_system.selectedSegment == 1;
    NSInteger at = app_table.selectedRow;
    NSString *was = at >= 0 && at < (NSInteger)choices.count ? choices[(NSUInteger)at].what : nil, *part = search.stringValue.lowercaseString;
    NSMutableArray<Choice *> *kept = [NSMutableArray array];
    for (Choice *c in full ? choices_of_full(version) : choices_for(version, &rest))
        if (!part.length || [c.name.lowercaseString containsString:part]) [kept addObject:c];
    if (rest) [kept addObject:choice(@"", @"The others show once this version is here", @"", @"")];
    choices = kept;
    [app_table reloadData];
    NSUInteger row = 0;
    while (row + 1 < choices.count && !choices[row].what.length) row++;
    for (NSUInteger i = 0; i < choices.count; i++) if (was.length && [choices[i].what isEqual:was]) row = i;
    if (choices.count) [app_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self describe];
    /* A version from before 0.0.48 has no list yet. */
    if (full || !is_here(version) || has(version, @"apps-1.txt") || [asked containsObject:version]) return;
    [asked addObject:version];
    NSTask *t = asks = tool(@[@"apps", version]);
    t.standardOutput = t.standardError = [NSFileHandle fileHandleForWritingAtPath:@"/dev/null"];
    t.terminationHandler = ^(NSTask *ended) { dispatch_async(dispatch_get_main_queue(), ^{ [self fillApps]; }); };
    [t launchAndReturnError:nil];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return t == version_table ? (NSInteger)version_rows().count : (NSInteger)choices.count; }

- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    NSString *column = c.identifier, *says;
    if (t == version_table) {
        NSString *v = version_at(row);
        if (!v) return [column isEqual:@"version"] ? label([@"macOS " stringByAppendingString:version_rows()[(NSUInteger)row]], YES) : nil;
        if ([column isEqual:@"version"]) says = [@"macOS " stringByAppendingString:v];
        else if ([column isEqual:@"state"]) says = [self stateOf:v];
        else if ([column isEqual:@"download"] && kind_of_system.selectedSegment == 1) says = full_gb(v) ? gb(full_gb(v)) : @"";
        else if ([column isEqual:@"download"]) says = release_unopened(release_named(v), false) ? @"" : gb(recovery_gb(v));
        else {
            double here = takes[kind_of_system.selectedSegment == 1 ? full_name(v) : v].doubleValue;
            says = here > 0.05 ? gb(here) : @"";
        }
    } else {
        Choice *one = choices[(NSUInteger)row];
        says = [column isEqual:@"name"] ? one.name : [column isEqual:@"kind"] ? one.kind : one.tested;
    }
    NSTextField *l = [NSTextField labelWithString:says];
    l.toolTip = says;
    if ([says hasPrefix:@"not "]) l.textColor = NSColor.secondaryLabelColor;
    return l;
}

- (void)tableViewSelectionDidChange:(NSNotification *)n {
    if (n.object == app_table) return [self describe];
    if (filling || version_table.selectedRow < 0) return;
    version = version_at(version_table.selectedRow) ?: version;
    [self fillApps];
}

- (BOOL)tableView:(NSTableView *)t shouldSelectRow:(NSInteger)row { return t != version_table || version_at(row); }

- (void)pickSystem:(id)sender {
    [self fillVersions];
    [self fillApps];
}

- (void)show:(NSString *)s {
    NSDictionary *look = @{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular], NSForegroundColorAttributeName: NSColor.textColor};
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:look]];
}

- (void)showJob:(Job *)job {
    if (job != shown_job) {
        shown_job = job;
        text.string = @"";
        [self show:job.log ?: @""];
    }
    [logs.menu removeAllItems];
    for (Job *j in jobs.reverseObjectEnumerator) [logs.menu addItemWithTitle:[@"Log: " stringByAppendingFormat:j.ended ? @"%@ (ended)" : @"%@", j.title] action:nil keyEquivalent:@""];
    if (job) [logs selectItemAtIndex:(NSInteger)(jobs.count - 1 - [jobs indexOfObject:job])];
    logs.enabled = jobs.count > 0;
}

- (void)pickLog:(id)sender {
    NSInteger at = logs.indexOfSelectedItem;
    if (at >= 0 && at < (NSInteger)jobs.count) [self showJob:jobs[jobs.count - 1 - (NSUInteger)at]];
    [self update];
}

/* What the lines of a log say about where a job stands. */
static void hear(Job *j, NSString *s) {
    for (NSString *whole in [s componentsSeparatedByString:@"\n"]) {
        NSString *l = whole.length > STAMP_LENGTH && has_stamp(whole.UTF8String) ? [whole substringFromIndex:STAMP_LENGTH] : whole;
        NSArray<NSString *> *w = [l componentsSeparatedByString:@" "];
        if ([l hasPrefix:@"progress "] && w.count >= 4) j.doing = [w[1] isEqual:w[3]] ? @"unpacks" : [NSString stringWithFormat:j.stage ? @"%2$@, %1$d %%" : @"downloads, %d %%", (int)(w[1].doubleValue * 100 / fmax(w[3].doubleValue, 1)), j.stage];
        else if ([l hasPrefix:@"step "]) {
            NSString *name = [[l substringFromIndex:5] componentsSeparatedByString:@":"][0];
            j.doing = j.stage = name.intValue ? [@"step " stringByAppendingString:name] : name;
        }
        else if ([l hasPrefix:@"tests: "]) j.doing = [l substringFromIndex:7];
        else if ([l hasPrefix:@"waiting for room"]) j.doing = @"waits for room";
        else if ([l hasPrefix:@"another start is making"]) j.doing = @"waits for a start";
        else if ([l hasPrefix:@"Apple's parts are here"] || [l hasPrefix:@"part base"]) j.doing = @"makes its disk";
        else if ([l hasPrefix:@"the disk with our programs"]) j.doing = @"starts";
        else if ([l hasPrefix:@"first window"]) j.doing = @"runs", j.ready = YES;
        else if ([l hasPrefix:@"error: "] || [l hasPrefix:@"no window opened"]) j.wrong = j.wrong ?: l;
    }
}

- (void)add:(NSString *)s to:(Job *)job {
    NSString *before = job.doing;
    [job.log appendString:s];
    hear(job, s);
    if (job == shown_job) [self show:s];
    if (![before isEqual:job.doing]) [self fillVersions];
    [self update];
}

/* With the time in front of each line, that of its arrival if it has none. What isn't a whole line yet waits. */
static NSString *with_times(NSMutableString *waiting, NSString *new, BOOL all) {
    [waiting appendString:new];
    NSMutableString *s = [NSMutableString string];
    char head[STAMP_LENGTH + 1];
    for (NSRange end; (end = [waiting rangeOfString:@"\n"]).length || (all && waiting.length);) {
        NSUInteger n = end.length ? end.location + 1 : waiting.length;
        NSString *line = [waiting substringToIndex:n];
        [waiting deleteCharactersInRange:NSMakeRange(0, n)];
        if (line.length > 1 && !has_stamp(line.UTF8String)) stamp(head, wall_ms()), [s appendString:@(head)];
        [s appendString:line];
    }
    return s;
}

- (Job *)start:(NSArray<NSString *> *)arguments { return [self start:arguments title:nil version:nil]; }

/* TITLE and V come from the lists; a start from the menus has none. */
- (Job *)start:(NSArray<NSString *> *)arguments title:(NSString *)title version:(NSString *)v {
    double click = wall_ms(), launched = born_ms();
    set_click(click);
    NSString *kind = arguments[0], *plain = [kind hasPrefix:@"remote"] ? @"remote session" : [kind isEqual:@"lab"] ? @"experiments on this Mac" : [kind hasPrefix:@"tunnel"] ? @"tunnel" : [arguments componentsJoinedByString:@" "];
    Job *job = [Job new];
    job.arguments = arguments;
    job.title = title ?: plain;
    job.version = v ?: [kind isEqual:@"open"] && arguments.count > 2 ? arguments[2] : FIRST;
    job.doing = is_session(job) ? @"runs" : @"starts";
    job.log = [NSMutableString string];
    NSTask *t = job.task = tool(arguments);
    NSPipe *pipe = [NSPipe pipe];
    t.standardOutput = t.standardError = pipe;
    NSFileHandle *kept = nil;
    if (title || [@[@"check", @"report", @"open", @"compare"] containsObject:kind]) {
        NSString *name = title ? [[title.lowercaseString stringByReplacingOccurrencesOfString:@"," withString:@""] stringByReplacingOccurrencesOfString:@" " withString:@"-"] : [kind isEqual:@"compare"] ? kind : arguments.lastObject;
        NSString *file = in_caches([name stringByAppendingString:@".txt"]);
        [NSFileManager.defaultManager createFileAtPath:file contents:nil attributes:nil];
        kept = [NSFileHandle fileHandleForWritingAtPath:file];
    }
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"UVM_CLICK"] = [NSString stringWithFormat:@"%.3f", click];
    env[@"UVM_APP_START"] = [NSString stringWithFormat:@"%.3f", launched];
    env[@"UVM_STAMP"] = @"1";
    env[@"OLD_GRAPHICS"] = drivers_choice();
    env[@"UVM_SCREEN"] = [NSString stringWithFormat:@"%.0fx%.0f@%d", NSScreen.mainScreen.frame.size.width, NSScreen.mainScreen.frame.size.height, NSScreen.mainScreen.backingScaleFactor > 1 ? 2 : 1];
    if (title) env[@"UVM_SECONDS"] = @"0";
    t.environment = env;
    NSString *head = [NSString stringWithFormat:@"clicked: %@. It is start %d since macOS Boot Test was opened, %.1f s ago; its window was there after %.0f ms\n", plain, ++starts, (click - launched) / 1e3, shown - launched];
    NSMutableString *waiting = [NSMutableString string];
    head = with_times(waiting, head, NO);
    [kept writeData:[head dataUsingEncoding:NSUTF8StringEncoding]];
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (!d.length) h.readabilityHandler = nil;
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        s = with_times(waiting, s, !d.length);
        if (!s.length) return;
        [kept writeData:[s dataUsingEncoding:NSUTF8StringEncoding]];
        dispatch_async(dispatch_get_main_queue(), ^{ [self add:s to:job]; });
    };
    t.terminationHandler = ^(NSTask *ended) { dispatch_async(dispatch_get_main_queue(), ^{ [self ended:job]; }); };
    NSError *bad = nil;
    BOOL runs = [t launchAndReturnError:&bad];
    job.ended = !runs;
    [jobs addObject:job];
    /* The last starts' logs stay in the window. All are in files. */
    for (NSUInteger i = 0; jobs.count > 20 && i < jobs.count;) {
        if (jobs[i].ended && jobs[i] != shown_job) [jobs removeObjectAtIndex:i];
        else i++;
    }
    [self showJob:job];
    if (runs) [self addRow:job];
    [self add:runs ? head : bad.localizedDescription to:job];
    [self fillVersions];
    return job;
}

/* A line for each program at work, with a Stop of its own. */
- (void)addRow:(Job *)job {
    job.line = label(job.title, YES);
    [job.line setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *row = [NSStackView stackViewWithViews:@[]];
    [row addView:job.line inGravity:NSStackViewGravityLeading];
    [row addView:[self button:@"Show Log" action:@selector(logOfJob:)] inGravity:NSStackViewGravityTrailing];
    [row addView:[self button:is_session(job) ? @"End Session" : @"Stop" action:@selector(stopJob:)] inGravity:NSStackViewGravityTrailing];
    [running addView:row inGravity:NSStackViewGravityLeading];
    [row.widthAnchor constraintEqualToAnchor:running.widthAnchor constant:0].active = YES;
}

- (Job *)jobOf:(NSButton *)b {
    for (Job *j in jobs) if (j.line && j.line.superview == b.superview) return j;
    return nil;
}

- (void)end:(Job *)job {
    if (!job || job.ended) return;
    job.stopped = YES;
    [job.task terminate];
    [self update];
}

- (void)stopJob:(NSButton *)b { [self end:[self jobOf:b]]; }
- (void)logOfJob:(NSButton *)b {
    [self showJob:[self jobOf:b]];
    [self update];
}
- (void)endSession:(id)sender {
    for (Job *j in self.working) if (is_session(j)) [self end:j];
}

- (void)ended:(Job *)job {
    job.ended = YES;
    [job.line.superview removeFromSuperview];
    job.line = nil;
    [self showJob:shown_job];
    [self fillVersions];
    [self fillApps];
    [self refresh];
    [self update];
#ifdef LAB
    if ([job.arguments[0] isEqual:@"lab"] && job.task.terminationStatus == LAB_ASKED) return [self allow:job];
#endif
    /* Its last lines may still be on their way. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        if (job.wrong && !job.stopped && !is_session(job) && job.task.terminationStatus && !self->closed)
            [self say:[job.title stringByAppendingString:@" ended"] more:[job.wrong stringByAppendingString:@"\n\nThe log in the window has more."]];
    });
}

- (void)say:(NSString *)title more:(NSString *)more {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = more;
    [a addButtonWithTitle:@"OK"];
    [a runModal];
}

/* Asks before a start of this choice downloads anything, if the disk has room for it: 0 is to start, 1 only to download, -1 neither. */
- (NSInteger)mayFetch:(Choice *)c {
    if (kind_of_system.selectedSegment == 1) return [self mayFetchFull];
    BOOL here = is_here(version), more = ([c.what isEqual:@"safari"] || [c.what isEqual:@"calculator"]) && !has(version, @"safari.img");
    if (here && !more) return 0;
    double recovery = recovery_gb(version) ?: 1.6, has_gb = takes[version].doubleValue, room = free_gb();
    double fetches = (here ? 0 : recovery) + (more ? MORE_DOWNLOAD : 0), needs = (here ? 0 : fmax(1, recovery + DISK - has_gb)) + (more ? MORE_DOWNLOAD + MORE_DISK : 0);
    if (room < needs + STAYS_FREE) {
        [self say:@"There isn't enough room on the disk"
             more:[NSString stringWithFormat:@"This needs up to %@, and 16 GB of the disk stay free. The disk has %@ free, so %@ are missing.\n\nDelete a version that you don't need, or files of your own.", gb(needs), gb(room), gb(needs + STAYS_FREE - room)]];
        return -1;
    }
    NSAlert *a = [NSAlert new];
    a.messageText = here ? @"Download the full system's libraries for this app?" : [NSString stringWithFormat:@"Download macOS %@'s recovery?", version];
    a.informativeText = [NSString stringWithFormat:@"It downloads about %@ from Apple, once, and needs up to %@ of the disk, in ~/Library/Caches/macos-uvm-boot-test. The disk has %@ free, and 16 GB of it stay free. Nothing is uploaded.\n\n"
                                                    "You can stop it at any time, and the next start goes on from there.", gb(fetches), gb(needs), gb(room)];
    [a addButtonWithTitle:@"Download and Start"];
    [a addButtonWithTitle:@"Cancel"];
    if (!more) [a addButtonWithTitle:@"Only Download"];
    NSInteger pressed = [a runModal] - NSAlertFirstButtonReturn;
    return pressed == 0 ? 0 : pressed == 2 ? 1 : -1;
}

- (NSInteger)mayFetchFull {
    NSString *first = FIRST;
    if (full_is_here(version) && is_here(first)) return 0;
    BOOL tools = is_here(first);
    double here = takes[full_name(version)].doubleValue, room = free_gb(), fetches = full_gb(version) + (tools ? 0 : recovery_gb(FIRST)), needs = fmax(3, full_disk(version) + 11 - here) + (tools ? 0 : recovery_gb(FIRST) + DISK);
    if (room < needs + STAYS_FREE) {
        [self say:@"There isn't enough room on the disk"
             more:[NSString stringWithFormat:@"The full macOS %@ needs up to %@ while it is made, and about %@ later. 16 GB of the disk stay free. It has %@ free, so %@ are missing.\n\nDelete a version that you don't need, or files of your own.", version, gb(needs),
                                             gb(full_disk(version)), gb(room), gb(needs + STAYS_FREE - room)]];
        return -1;
    }
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"Download and make the full macOS %@?", version];
    a.informativeText = [NSString stringWithFormat:@"It downloads about %@ from Apple%@, once. The disk needs up to %@ while it is made, and about %@ later, in ~/Library/Caches/macos-uvm-boot-test. It has %@ free, and 16 GB of it stay free.\n\n"
                                                    "A VM of 27.3.1's recovery then makes the disk with Apple's own tools, about 10 minutes.%@ It gets a user \"tester\" with the password \"uvm-tester\". What you do in it is gone when it ends.\n\n"
                                                    "You can stop at any time, and the next start goes on after the last whole step.",
                                                   gb(fetches), tools ? @"" : @", with 27.3.1's recovery", gb(needs), gb(full_disk(version)), gb(room),
                                                   version.intValue > 12 ? @" Apple's signing service is asked once for a ticket, with a made-up number for the VM and nothing of this Mac or of you." : @""];
    [a addButtonWithTitle:@"Download and Start"];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Only Download and Make"];
    NSInteger pressed = [a runModal] - NSAlertFirstButtonReturn;
    return pressed == 0 ? 0 : pressed == 2 ? 1 : -1;
}

- (void)go:(id)sender {
    if (!go.enabled) return;
    Choice *c = choices[(NSUInteger)app_table.selectedRow];
    NSString *v = version;
    NSInteger how = [self mayFetch:c];
    if (kind_of_system.selectedSegment == 1) {
        NSArray *app = [c.what isEqual:@"desktop"] ? @[] : @[c.what];
        if (how == 0 && self.quick && full_is_here(v)) {
            [self start:@[@"quick", c.what] title:[NSString stringWithFormat:@"%@, full macOS %@ on Recovery's start", c.name, v] version:full_name(v)];
            return;
        }
        if (how == 0) [self start:[@[@"full", @"open", v] arrayByAddingObjectsFromArray:app] title:[NSString stringWithFormat:app.count ? @"%2$@, full macOS %1$@" : @"Full macOS %@", v, c.name] version:full_name(v)];
        if (how == 1) [self start:@[@"full", @"get", v] title:[NSString stringWithFormat:@"Download, full macOS %@", v] version:full_name(v)];
        return;
    }
    if (how == 0) [self start:@[@"open", c.what, v] title:[NSString stringWithFormat:@"%@, macOS %@", c.name, v] version:v];
    if (how == 1) [self start:@[@"get", v] title:[NSString stringWithFormat:@"Download, macOS %@", v] version:v];
}

- (void)deleteFiles:(id)sender {
    NSString *v = version, *name = self.picked;
    BOOL session = NO, full = kind_of_system.selectedSegment == 1;
    for (Job *j in self.working) session |= is_session(j);
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"Delete macOS %@'s files?", name];
    a.informativeText = [NSString stringWithFormat:@"This frees up to %@. The next start of this version downloads them again.%@", gb(takes[name].doubleValue),
                                                   session ? @"\n\nA remote session is open. Files that one of its programs uses right now stay, but its next steps may need the others." : @""];
    [a addButtonWithTitle:@"Delete"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] == NSAlertFirstButtonReturn) [self start:full ? @[@"full", @"delete", v] : @[@"delete", v, @"all"] title:[@"Delete, macOS " stringByAppendingString:name] version:name];
}

- (void)check:(id)sender { [self start:@[@"check"]]; }
- (void)testAll:(id)sender {
    if (!tests) {
        tests = [[TestsWindow alloc] initWithFolder:in_caches(@"tests") start:^(NSArray<NSString *> *arguments) { [self start:arguments title:@"Automatic tests" version:@"tests"]; }
                                               stop:^{ for (Job *j in self.working) if ([j.arguments[0] isEqual:@"tests"]) [self end:j]; }];
        [self update];
    }
    [tests show];
}
- (void)report:(id)sender { [self start:@[@"report"]]; }
#ifndef PREVIEW
/* Asks with one line of text to edit. The number of the button that was pressed, from 0. */
static NSInteger ask(NSString *title, NSString *more, NSArray<NSString *> *buttons, NSString *hint, NSString **line, NSString *choice, BOOL *chosen, NSUInteger usual) {
    NSAlert *a = [NSAlert new];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 420, 24)];
    a.messageText = title;
    a.informativeText = more;
    for (NSString *b in buttons) [a addButtonWithTitle:b];
    field.stringValue = *line;
    field.placeholderString = hint;
    a.accessoryView = field;
    NSButton *tick = choice ? [NSButton checkboxWithTitle:choice target:nil action:nil] : nil;
    for (NSUInteger i = 0; i < a.buttons.count && usual; i++) a.buttons[i].keyEquivalent = i == usual ? @"\r" : a.buttons[i].keyEquivalent.UTF8String[0] == '\r' ? @"" : a.buttons[i].keyEquivalent;
    if (tick) {
        tick.state = *chosen ? NSControlStateValueOn : NSControlStateValueOff;
        NSView *both = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 420, 54)];
        field.frame = NSMakeRect(0, 30, 420, 24);
        tick.frame = NSMakeRect(0, 0, 420, 22);
        [both addSubview:field];
        [both addSubview:tick];
        a.accessoryView = both;
    }
    a.window.initialFirstResponder = field;
    NSInteger pressed = [a runModal] - NSAlertFirstButtonReturn;
    if (tick) *chosen = tick.state == NSControlStateValueOn;
    *line = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return pressed;
}

- (void)openRemote:(BOOL)long_one {
    NSString *name = remote_name(), *line = name ? remote_key : @"";
    if (!name) {
        NSInteger pressed = ask(@"Set up a remote session",
            @"This makes a tunnel in your own Cloudflare account, on a new name of your domain, with Cloudflare's program cloudflared (18 MB from its makers' page on GitHub). "
             "Your browser opens Cloudflare's sign-in, where you pick the domain. Names that exist already are left alone. Nothing is open until you start a session.",
            @[@"Set Up in Browser", @"Cancel"], @"vm.example.com", &line, nil, NULL, 0);
        if (!pressed && line.length) [self start:@[@"tunnel-set-up", line]];
        return;
    }
    NSInteger pressed = ask(long_one ? @"Start a remote session for the night?" : @"Start a remote session?",
        [NSString stringWithFormat:@"The test VM starts, and whoever has the private half of this key can run commands inside it through %@. The VM has no network and sees no files of this Mac. "
                                    "Each command shows in the window here. End Session, quitting the app or %@", name, long_one ?
                                    @"twelve hours end it.\n\nFrom inside, two things more can be asked for, by fixed words: that the VM starts again, and pictures of the VM's own windows, "
                                     "which this app draws itself, without recording the screen. It also sees Apple's own files of Rosetta, if this Mac has it, on a disk made for it in the same cache folder. A VM that ends by itself comes back. While the Mac has power it doesn't go to sleep, but its display may." :
                                    @"two hours end it. From inside, a new start of the VM and pictures of the VM's own windows can be asked for."],
        @[@"Start Session", @"Cancel", @"Remove Tunnel"], @"ssh-ed25519 …", &line, nil, NULL, 0);
    if (!pressed) {
        [self start:@[long_one ? @"remote-night" : @"remote", line]].until = [NSDate dateWithTimeIntervalSinceNow:(long_one ? 12 : 2) * 3600];
        [self update];
    }
    else if (pressed == 2) [self start:@[@"tunnel-remove"]];
}

- (void)remote:(id)sender { [self openRemote:NO]; }
- (void)night:(id)sender { [self openRemote:YES]; }
#ifdef LAB
/* All other limits held, but some of what tells this Mac from others can be read. Goes on only with the user's word for just these. */
- (void)allow:(Job *)job {
    NSArray<NSString *> *arguments = job.arguments, *parts = [job.log componentsSeparatedByString:@LAB_ASKS];
    if (parts.count != 2 || arguments.count > 4) return;
    NSString *kinds = [parts[1] componentsSeparatedByString:@"\n"][0];
    NSAlert *a = [NSAlert new];
    a.messageText = @"Experiments could read some of this Mac's numbers";
    a.informativeText = [NSString stringWithFormat:@"All other limits hold, but macOS's sandbox doesn't hide: %@.\n\nNothing is open yet. With Open Anyway, programs of this session could read these. They aren't read on purpose, "
                                                    "and stay out of files, logs and messages.", [[kinds stringByReplacingOccurrencesOfString:@"-" withString:@" "] stringByReplacingOccurrencesOfString:@"," withString:@", "]];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Open Anyway"];
    if ([a runModal] == NSAlertFirstButtonReturn + 1) [self start:[arguments arrayByAddingObject:kinds]].until = job.until;
}

- (void)experiments:(id)sender {
    NSString *name = remote_name(), *line = remote_key;
    if (!name) return [self remote:sender];
    NSArray<NSNumber *> *hours = @[@1, @3, @6, @12];
    NSUserDefaults *kept = NSUserDefaults.standardUserDefaults;
    BOOL windows = [kept boolForKey:@"experimentsShowWindows"];
    NSUInteger usual = [hours indexOfObject:@([kept integerForKey:@"experimentsHours"])];
    NSInteger pressed = ask(@"Let experiments run on this Mac?",
        @"Whoever has the private half of this key can run programs on this Mac, not only in a VM, to try and time new versions of the VM.\n\n"
         "They run as your user without administrator rights, in a sandbox: they can write only to ~/Library/Caches/macos-uvm-boot-test/lab, up to 256 GB without what you download here, and nothing more while less than 16 GB of the disk are free, and can't read your files, keychain, clipboard, "
         "camera, microphone or screen, open apps, or reach your network or the internet, except a few of Apple's servers (downloads, recovery and signing).\n\n"
         "ONE GAP that macOS's sandbox can't close: they can read how your other open programs were started. That can include passwords or tokens that somebody gave a program on its command line or in its settings.\n\n"
         "They can use the hypervisor, the graphics card, "
         "and up to half of the memory: more than that ends what they run, and the session too if it happens again within a minute. The Mac stays awake meanwhile, on battery down to 20 %, and with windows its display stays on.\n\n"
         "KEEP THE LID OPEN: without power and an external display, a Mac with a closed lid goes to sleep, and this app can't stop that. The same goes for Sleep in the Apple menu and an empty battery. After such a sleep the session goes on by itself.\n\n"
         "Windows only open if the box is ticked. The box and the time are as you chose them last. Timing an app up to its picture needs them. With it they can open windows here, and they can see the names of the apps that run, which windows are open and where, not what is in them.\n\n"
         "The app tries these limits first and opens nothing if one doesn't hold. If only a number of this Mac can be read, like a serial number, it asks you first. Each command shows here, but not text that is sent to a command to read. End Session, quitting the app or the end of the time ends everything that was started. Your own VMs run beside it, don't count for its limits and don't end with it. The session only sees whether one runs, yes or no.",
        @[@"1 Hour", @"3 Hours", @"6 Hours", @"12 Hours", @"Cancel"], @"ssh-ed25519 …", &line, @"Let experiments show windows", &windows, usual == NSNotFound ? 0 : usual);
    if (pressed < 0 || pressed >= (NSInteger)hours.count) return;
    [kept setBool:windows forKey:@"experimentsShowWindows"];
    [kept setInteger:hours[pressed].integerValue forKey:@"experimentsHours"];
    [self start:@[@"lab", line, hours[pressed].stringValue, windows ? @"windows" : @"no-windows"]].until = [NSDate dateWithTimeIntervalSinceNow:hours[pressed].doubleValue * 3600];
    [self update];
}
#endif
#endif
- (void)clean:(id)sender {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Remove all files of this app?";
    a.informativeText = @"This deletes every version, the logs and the folder of the experiments. The tunnel stays.";
    [a addButtonWithTitle:@"Remove"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] == NSAlertFirstButtonReturn) [self start:@[@"clean"]];
}
- (void)compare:(id)sender { [self start:@[@"compare", @"terminal"]]; }
- (void)openApp:(NSMenuItem *)item { [self start:@[@"open", apps[item.tag][1]]]; }
- (void)openOlder:(NSMenuItem *)item { [self start:[@[@"open"] arrayByAddingObjectsFromArray:item.representedObject]]; }

- (void)explain:(id)sender {
    NSMutableString *all = [NSMutableString string];
    for (size_t i = 0; i < COUNT(facts); i++) [all appendFormat:@"%@: %@\n\n", facts[i][0], facts[i][1]];
    [self say:@"What this test does to your Mac" more:all];
}

- (void)copyReport:(id)sender {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text.string forType:NSPasteboardTypeString];
}

- (void)save:(id)sender {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"macos-uvm-report.txt";
    if ([panel runModal] != NSModalResponseOK) return;
    NSString *more = [shown_job.arguments[0] isEqual:@"check"] ? [NSString stringWithContentsOfFile:in_caches(@"check-whole.txt") encoding:NSUTF8StringEncoding error:nil] : nil;
    [[text.string stringByAppendingString:more ?: @""] writeToFile:panel.URL.path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSTextField *label(NSString *s, BOOL bold) {
    NSTextField *l = bold ? [NSTextField labelWithString:s] : [NSTextField wrappingLabelWithString:s];
    l.selectable = NO;
    if (bold) l.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    [l setContentCompressionResistancePriority:bold ? 1000 : 250 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return l;
}

- (NSButton *)button:(NSString *)title action:(SEL)action { return [NSButton buttonWithTitle:title target:self action:action]; }

static NSStackView *stack(NSArray<NSView *> *views, BOOL vertical) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    if (vertical) s.orientation = NSUserInterfaceLayoutOrientationVertical, s.alignment = NSLayoutAttributeLeading;
    s.distribution = NSStackViewDistributionFill;
    return s;
}

- (NSTableView *)table:(NSArray<NSArray *> *)columns {
    NSTableView *t = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    for (NSArray *c in columns) {
        NSTableColumn *one = [[NSTableColumn alloc] initWithIdentifier:c[0]];
        one.title = c[1];
        one.width = [c[2] doubleValue];
        [t addTableColumn:one];
    }
    t.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    t.usesAlternatingRowBackgroundColors = YES;
    t.allowsEmptySelection = NO;
    t.rowHeight = 18;
    t.dataSource = self;
    t.delegate = self;
    return t;
}

static NSScrollView *scrolled(NSTableView *t, double high) {
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, high)];
    s.documentView = t;
    s.hasVerticalScroller = YES;
    s.borderType = NSLineBorder;
    [s.heightAnchor constraintGreaterThanOrEqualToConstant:high].active = YES;
    return s;
}

/* The versions at the left, what can be started of the picked one at the right. */
- (NSView *)lists {
    version_table = [self table:@[@[@"version", @"Version", @140], @[@"state", @"State", @102], @[@"download", @"Download", @74], @[@"here", @"On This Mac", @74]]];
    app_table = [self table:@[@[@"name", @"Start", @260], @[@"kind", @"What It Is", @180], @[@"tested", @"Test", @90]]];
    app_table.target = self;
    app_table.doubleAction = @selector(go:);
    kind_of_system = [NSSegmentedControl segmentedControlWithLabels:@[@"Recovery", @"Full"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(pickSystem:)];
    kind_of_system.selectedSegment = 0;
    search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 200, 22)];
    search.placeholderString = @"Find an app";
    search.target = self;
    search.action = @selector(pickSystem:);
    NSScrollView *left = scrolled(version_table, 220), *right = scrolled(app_table, 190);
    quick_start = [NSButton checkboxWithTitle:@"Fast, on Recovery's start" target:self action:@selector(describe)];
    quick_start.hidden = YES;
    graphics = [NSButton checkboxWithTitle:@"On the graphics card" target:self action:@selector(pickGraphics:)];
    graphics.hidden = YES;
    NSStackView *top = stack(@[kind_of_system, quick_start, graphics, search], NO), *column = stack(@[top, right], YES);
    [left.widthAnchor constraintEqualToConstant:478].active = YES;
    [top.widthAnchor constraintEqualToAnchor:column.widthAnchor constant:0].active = YES;
    [right.widthAnchor constraintEqualToAnchor:column.widthAnchor constant:0].active = YES;
    NSStackView *both = stack(@[left, column], NO);
    both.alignment = NSLayoutAttributeTop;
    both.spacing = 12;
    return both;
}

- (NSView *)startRow {
    says_line = label(@"", NO);
    go = [self button:@"Start" action:@selector(go:)];
    go.keyEquivalent = @"\r";
    delete = [self button:@"Delete…" action:@selector(deleteFiles:)];
    NSStackView *row = stack(@[says_line, delete, go], NO);
    return row;
}

- (NSView *)controls {
    check = [self button:@"Test Drawing" action:@selector(check:)];
    report = [self button:@"Time Starts" action:@selector(report:)];
    NSButton *by_itself = [self button:@"Automatic Tests…" action:@selector(testAll:)];
#ifndef PREVIEW
    remote = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 0, 0) pullsDown:YES];
    [remote addItemWithTitle:@"Remote"];
    [remote.menu addItemWithTitle:@"Session in the VM…" action:@selector(remote:) keyEquivalent:@""].target = self;
    [remote.menu addItemWithTitle:@"Session in the VM for the Night…" action:@selector(night:) keyEquivalent:@""].target = self;
#ifdef LAB
    [remote.menu addItemWithTitle:@"Experiments on This Mac…" action:@selector(experiments:) keyEquivalent:@""].target = self;
#endif
#endif
    open = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 0, 0) pullsDown:YES];
    [open addItemWithTitle:@"Open in the VM"];
    for (size_t i = 0; i < COUNT(apps); i++) {
        NSMenuItem *item = [open.menu addItemWithTitle:apps[i][0] action:@selector(openApp:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)i;
    }
    NSMenu *older = [NSMenu new];
    for (NSString *v in @[@"27.0", @"26.6.2", @"26.0", @"15.6.1", @"15.0", @"14.6.1", @"14.0", @"13.6", @"13.0", @"12.6.1", @"12.0.1", @"11.7.11", @"11.3", @"11.0.1"]) {
        NSMenu *in = [NSMenu new];
        for (NSArray *a in @[@[@"Terminal", @"terminal"], @[@"Disk Utility", @"disk-utility"], @[v.intValue < 26 ? @"Safari" : @"Web Browser", @"web-browser"]]) {
            NSMenuItem *item = [in addItemWithTitle:a[0] action:@selector(openOlder:) keyEquivalent:@""];
            item.target = self;
            item.representedObject = @[a[1], v];
        }
        [older addItemWithTitle:[@"macOS " stringByAppendingString:v] action:nil keyEquivalent:@""].submenu = in;
    }
    [open.menu addItemWithTitle:@"In Another macOS (about 1 to 1.6 GB each, once)" action:nil keyEquivalent:@""].submenu = older;
    [open.menu addItem:NSMenuItem.separatorItem];
    [open.menu addItemWithTitle:@"Compare Ways to Start Terminal (3 minutes)" action:@selector(compare:) keyEquivalent:@""].target = self;
    copy = [self button:@"Copy Report" action:@selector(copyReport:)];
    save = [self button:@"Save Whole Report…" action:@selector(save:)];
    clean = [self button:@"Remove Files…" action:@selector(clean:)];
    NSButton *explain = [self button:@"What This Does to My Mac…" action:@selector(explain:)];
    NSStackView *row = [NSStackView stackViewWithViews:@[]];
    for (NSView *v in (remote ? @[by_itself, check, report, open, remote] : @[by_itself, check, report, open])) [row addView:v inGravity:NSStackViewGravityLeading];
    for (NSView *v in @[explain, copy, save, clean]) [row addView:v inGravity:NSStackViewGravityTrailing];
    return row;
}

- (NSView *)reportView {
    NSScrollView *scroll = [NSTextView scrollableTextView];
    text = (NSTextView *)scroll.documentView;
    text.editable = NO;
    text.textContainerInset = NSMakeSize(4, 8);
    scroll.borderType = NSLineBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:140].active = YES;
    return scroll;
}

- (void)makeWindow {
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1100, 760) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                           backing:NSBackingStoreBuffered defer:NO];
    window.title = @"macOS Boot Test @VERSION@";
    window.releasedWhenClosed = NO;
    window.delegate = self;
    window.contentMinSize = NSMakeSize(1000, 640);
    banner = label(@"", YES);
    banner.textColor = [NSColor colorWithSRGBRed:0.85 green:0.1 blue:0.1 alpha:1];
    banner_row = stack(@[banner, [self button:@"End Session" action:@selector(endSession:)]], NO);
    nothing = label(@"Nothing runs.", NO);
    nothing.textColor = NSColor.secondaryLabelColor;
    running = stack(@[], YES);
    [running addView:nothing inGravity:NSStackViewGravityLeading];
    logs = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 0, 0) pullsDown:NO];
    logs.target = self;
    logs.action = @selector(pickLog:);
    logs.enabled = NO;
    NSView *controls = [self controls];
    NSArray<NSView *> *parts = @[banner_row, label(about, NO), [self lists], [self startRow], running, controls, logs, [self reportView]];
    NSStackView *all = stack(parts, YES);
    all.spacing = 12;
    all.edgeInsets = (NSEdgeInsets){16, 16, 16, 16};
    window.contentView = all;
    for (NSView *v in parts) if (v != logs) [v.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-32].active = YES;
    [self fillVersions];
    [self fillApps];
    [self update];
    [window center];
}

static void make_menus(void) {
    NSMenu *bar = [NSMenu new], *app = [NSMenu new], *edit = [[NSMenu alloc] initWithTitle:@"Edit"], *view = [[NSMenu alloc] initWithTitle:@"Window"];
    [app addItemWithTitle:@"About macOS Boot Test" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItemWithTitle:@"Quit macOS Boot Test" action:@selector(terminate:) keyEquivalent:@"q"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [view addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [view addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    for (NSMenu *m in @[app, edit, view]) [bar addItemWithTitle:m.title action:nil keyEquivalent:@""].submenu = m;
    NSApp.mainMenu = bar;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    jobs = [NSMutableArray array];
    asked = [NSMutableSet set];
    version = FIRST;
    take_drivers();
    /* What an app that ended by force left behind. */
    [@"no\n" writeToFile:in_caches(@"disk-short") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    make_menus();
    [self makeWindow];
    NSArray<NSString *> *words = NSProcessInfo.processInfo.arguments;
    BOOL draws = words.count == 3 && [words[1] hasPrefix:@"--picture"];
    if (!draws) [window makeKeyAndOrderFront:nil], [NSApp activateIgnoringOtherApps:YES];
    shown = wall_ms();
    if (!draws) {
        [self refresh];
        [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) { if (self.working.count) [self refresh]; }];
        return;
    }
    [self show:@"uvm-boot-test, a line of the report\n"];
    NSWindow *of = window;
    if ([words[1] isEqual:@"--picture-tests"]) of = (tests = [[TestsWindow alloc] initWithFolder:in_caches(@"tests") start:nil stop:nil]).window, [tests openAll];
    /* It has to be there to draw its lists, but nobody sees it. */
    of.appearance = [NSAppearance appearanceNamed:@"NSAppearanceNameAqua"];
    of.alphaValue = 0;
    [of orderFront:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSView *v = of.contentView;
        NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
        exit([[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:words[2] atomically:YES] ? 0 : 1);
    });
}

/* VMs and sessions go on without the window; a click on the Dock brings it back. */
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return !self.working.count; }
- (void)windowWillClose:(NSNotification *)n { closed = YES; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)visible {
    closed = NO;
    [window makeKeyAndOrderFront:nil];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    NSUInteger n = self.working.count;
    if (!n) return NSTerminateNow;
    NSAlert *a = [NSAlert new];
    a.messageText = n == 1 ? @"Quit and end what runs?" : [NSString stringWithFormat:@"Quit and end all %lu that run?", (unsigned long)n];
    NSMutableString *all = [NSMutableString string];
    for (Job *j in self.working) [all appendFormat:@"%@\n", j.title];
    a.informativeText = all;
    [a addButtonWithTitle:@"Quit"];
    [a addButtonWithTitle:@"Cancel"];
    return [a runModal] == NSAlertFirstButtonReturn ? NSTerminateNow : NSTerminateCancel;
}

- (void)applicationWillTerminate:(NSNotification *)n {
    for (Job *j in self.working) [j.task terminate];
    tell_running(NO);
}
@end

int main(void) {
    @autoreleasepool {
        static BootTest *delegate;
        NSApplication.sharedApplication.delegate = delegate = [BootTest new];
        NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
        [NSApp run];
    }
}
