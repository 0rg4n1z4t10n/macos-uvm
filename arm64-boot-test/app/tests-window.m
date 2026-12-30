#import "tests-window.h"
#import "releases.h"
#include <sys/mount.h>

#define STAYS_FREE 35 /* GB, as in full/tests.m */

@interface Group : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSArray<NSDictionary *> *releases;
@end
@implementation Group
@end

@implementation TestsWindow {
    NSString *folder, *doing;
    void (^start)(NSArray<NSString *> *);
    void (^stop)(void);
    NSArray<Group *> *groups;
    NSMutableSet<NSString *> *picked;
    NSOutlineView *list;
    NSSegmentedControl *kind;
    NSTextField *sum, *state;
    NSButton *run, *go_on, *results, *keep, *both;
}

static NSString *gb(double n) { return [NSString stringWithFormat:n < 9.95 ? @"%.1f GB" : @"%.0f GB", n]; }
static NSUserDefaults *kept(void) { return NSUserDefaults.standardUserDefaults; }

- (instancetype)initWithFolder:(NSString *)f start:(void (^)(NSArray<NSString *> *))s stop:(void (^)(void))e {
    if (!(self = [super init])) return nil;
    folder = f, start = s, stop = e;
    NSMutableArray *all = [NSMutableArray array];
    for (NSDictionary *r in releases_all()) {
        Group *g = all.lastObject;
        if (![g.name isEqual:release_major(r)]) {
            g = [Group new];
            g.name = release_major(r), g.releases = @[];
            [all addObject:g];
        }
        g.releases = [g.releases arrayByAddingObject:r];
    }
    groups = all;
    picked = [NSMutableSet setWithArray:[kept() stringArrayForKey:@"testsVersions"] ?: @[]];
    [self make];
    return self;
}

- (BOOL)recovery { return kind.selectedSegment != 1; }
- (BOOL)full { return kind.selectedSegment != 0; }
/* Why a release can't be tested in the way that is picked, or nil. */
- (NSString *)lacks:(NSDictionary *)r {
    NSString *first = self.recovery ? release_lacks(r, false) : nil, *second = self.full ? release_lacks(r, true) : nil;
    if (!self.full) return first;
    if (!self.recovery) return second;
    return first && second ? first : nil;
}

- (NSArray<NSString *> *)parts {
    NSMutableArray *chosen = [NSMutableArray array], *parts = [NSMutableArray array];
    for (NSDictionary *r in releases_all()) if ([picked containsObject:release_name(r)]) [chosen addObject:r];
    for (NSDictionary *r in releases_in_turn(chosen)) if (self.recovery && !release_lacks(r, false))
        for (NSString *how in both.state == NSControlStateValueOn && [release_major(r) isEqual:@"11"] && !release_is_intel(r) ? @[@"graphics:", @"plain:", @"turns:"] : @[@"recovery:"]) [parts addObject:[how stringByAppendingString:release_name(r)]];
    for (NSDictionary *r in releases_in_turn(chosen)) if (self.full && !release_lacks(r, true)) [parts addObject:[@"full:" stringByAppendingString:release_name(r)]];
    return parts;
}

static BOOL there(NSString *file) { return !access(file.fileSystemRepresentation, R_OK); }

- (void)update {
    double download = 0, most = 0, minutes = 0;
    int recoveries = 0, fulls = 0;
    bool tools = false;
    for (NSString *p in self.parts) {
        const bool full = [p hasPrefix:@"full:"];
        NSDictionary *r = release_named([p componentsSeparatedByString:@":"][1]);
        const bool again = [p hasPrefix:@"plain:"] || [p hasPrefix:@"turns:"];
        full ? fulls++ : again ? 0 : recoveries++, tools = tools || (full && !release_is_intel(r));
        download += again ? 0 : release_download(r, full), most = MAX(most, release_disk(r, full)), minutes += release_minutes(r, full);
    }
    if (tools) most += 7;
    struct statfs s;
    double room = statfs(NSHomeDirectory().fileSystemRepresentation, &s) ? 0 : (double)s.f_bavail * s.f_bsize / 1e9;
    NSString *time = minutes < 90 ? [NSString stringWithFormat:@"%.0f minutes", minutes] : [NSString stringWithFormat:@"%.0f hours", minutes / 60];
    sum.stringValue = !recoveries && !fulls ? @"Nothing is picked." :
        [NSString stringWithFormat:@"%d %@ and %d full. Downloads %@ from Apple in all, one version after the other. Takes up to %@ of the disk at one time, and %d GB stay free: %@ now. Runs about %@, more on a slow connection.",
                                   recoveries, recoveries == 1 ? @"Recovery" : @"Recoveries", fulls, gb(download), gb(most), STAYS_FREE, [gb(room) stringByAppendingString:@" are free"], time];
    const BOOL tight = (recoveries || fulls) && room < most + STAYS_FREE;
    if (tight) sum.stringValue = [sum.stringValue stringByAppendingFormat:@" That is too little for the largest of them: %@ more would do. The run leaves those out, and Go On tests them when there is more room.", gb(most + STAYS_FREE - room)];
    sum.textColor = tight ? NSColor.systemOrangeColor : NSColor.labelColor;
    const BOOL begun = there([folder stringByAppendingPathComponent:@"parts.txt"]), through = there([folder stringByAppendingPathComponent:@"through.txt"]);
    const int skipped = through && !doing ? parts_skipped(folder) : 0;
    run.title = doing ? @"Stop" : begun ? @"Start Anew" : @"Start";
    run.enabled = doing || recoveries || fulls;
    go_on.hidden = doing || !begun || (through && !skipped);
    results.enabled = there([folder stringByAppendingPathComponent:@"report.md"]);
    keep.enabled = there([folder stringByAppendingPathComponent:@"macos-boot-test-results.zip"]);
    state.stringValue = doing ? [@"Now: " stringByAppendingString:doing] : skipped ? [NSString stringWithFormat:@"The last run is through but for %d %@ the disk had no room for. Go On tests %@.", skipped, skipped == 1 ? @"version that" : @"versions that", skipped == 1 ? @"it" : @"them"] : through ? @"The last run is through." : begun ? @"The last run was stopped. Go On takes it up where it was." : @"";
    kind.enabled = list.enabled = both.enabled = !doing;
}

- (void)changed {
    [kept() setObject:picked.allObjects forKey:@"testsVersions"];
    [kept() setInteger:kind.selectedSegment forKey:@"testsKind"];
    [kept() setBool:both.state == NSControlStateValueOn forKey:@"testsBoth"];
    [list reloadData];
    [self update];
}

- (void)runs:(NSString *)now {
    doing = now;
    [self update];
}

- (void)pickKind:(id)sender { [self changed]; }
- (void)pick:(NSButton *)b {
    id item = [list itemAtRow:[list rowForView:b]];
    if ([item isKindOfClass:[Group class]]) {
        BOOL all = YES;
        for (NSDictionary *r in ((Group *)item).releases) all = all && ([picked containsObject:release_name(r)] || [self lacks:r]);
        for (NSDictionary *r in ((Group *)item).releases) all || [self lacks:r] ? [picked removeObject:release_name(r)] : [picked addObject:release_name(r)];
    } else if (item) [picked containsObject:release_name(item)] ? [picked removeObject:release_name(item)] : [picked addObject:release_name(item)];
    [self changed];
}
- (void)quick:(NSButton *)b {
    [picked removeAllObjects];
    for (Group *g in groups)
        for (NSDictionary *r in g.releases) {
            if (b.tag == 0 || [self lacks:r]) continue;
            [picked addObject:release_name(r)];
            if (b.tag == 1) break;
        }
    [self changed];
}

/* Those that take their graphics drivers from another release. */
- (void)pickBorrowers:(id)sender {
    [picked removeAllObjects];
    for (NSDictionary *r in releases_all())
        if ([release_major(r) isEqual:@"11"] && !release_is_intel(r) && [(NSString *)r[@"version"] componentsSeparatedByString:@"."][1].intValue < 4) [picked addObject:release_name(r)];
    kind.selectedSegment = 0, both.state = NSControlStateValueOn;
    [self changed];
    for (Group *g in groups) if ([g.name isEqual:@"11"]) [list expandItem:g];
}

- (void)start:(id)sender {
    if (doing) return stop();
    NSArray *parts = self.parts;
    if (there([folder stringByAppendingPathComponent:@"parts.txt"]) && !there([folder stringByAppendingPathComponent:@"through.txt"])) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Start anew?";
        a.informativeText = @"The last run was stopped before its end. A new one compares its results with that one's, and doesn't go on with it.";
        [a addButtonWithTitle:@"Start Anew"], [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
    }
    start([@[@"tests", folder, @"--new"] arrayByAddingObjectsFromArray:parts]);
}
- (void)goOn:(id)sender { start(@[@"tests", folder, @"--go-on"]); }
- (void)open:(id)sender { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"report.html"]]]; }
- (void)keep:(id)sender {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = @"macos-boot-test-results.zip";
    if ([p runModal] != NSModalResponseOK) return;
    [NSFileManager.defaultManager removeItemAtURL:(NSURL *)p.URL error:nil];
    NSError *bad = nil;
    if (![NSFileManager.defaultManager copyItemAtURL:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"macos-boot-test-results.zip"]] toURL:(NSURL *)p.URL error:&bad]) [[NSAlert alertWithError:bad] runModal];
}

- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(id)item { return (NSInteger)(item ? [item isKindOfClass:[Group class]] ? ((Group *)item).releases.count : 0 : groups.count); }
- (id)outlineView:(NSOutlineView *)v child:(NSInteger)i ofItem:(id)item { return item ? ((Group *)item).releases[(NSUInteger)i] : groups[(NSUInteger)i]; }
- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(id)item { return [item isKindOfClass:[Group class]]; }
- (BOOL)outlineView:(NSOutlineView *)v shouldSelectItem:(id)item { return NO; }

- (NSView *)outlineView:(NSOutlineView *)v viewForTableColumn:(NSTableColumn *)c item:(id)item {
    Group *g = [item isKindOfClass:[Group class]] ? item : nil;
    NSDictionary *r = g ? nil : item;
    NSString *lacks = r ? [self lacks:r] : nil;
    if ([c.identifier isEqual:@"version"]) {
        NSButton *b = [NSButton checkboxWithTitle:g ? [@"macOS " stringByAppendingString:g.name] : [NSString stringWithFormat:release_is_intel(r) ? @"%@ (%@), Intel" : @"%@ (%@)", r[@"version"], r[@"build"]] target:self action:@selector(pick:)];
        int on = 0, can = 0;
        for (NSDictionary *one in g.releases) if (![self lacks:one]) can++, on += [picked containsObject:release_name(one)];
        b.allowsMixedState = g && on && on < can;
        b.state = g ? !on ? NSControlStateValueOff : on < can ? NSControlStateValueMixed : NSControlStateValueOn : !lacks && [picked containsObject:release_name(r)] ? NSControlStateValueOn : NSControlStateValueOff;
        b.enabled = !doing && (g ? can > 0 : !lacks);
        if (g) b.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
        b.toolTip = lacks;
        return b;
    }
    NSString *says = @"";
    if (r && [c.identifier isEqual:@"recovery"]) says = release_lacks(r, false) ? @"" : gb(release_download(r, false));
    if (r && [c.identifier isEqual:@"full"]) says = release_lacks(r, true) ? @"" : gb(release_download(r, true));
    if ([c.identifier isEqual:@"note"]) {
        if (g) says = [NSString stringWithFormat:g.releases.count == 1 ? @"%lu release" : @"%lu releases", (unsigned long)g.releases.count];
        else says = lacks ?: self.full && release_lacks(r, true) ? [@"Recovery only: " stringByAppendingString:release_lacks(r, true)] : [r[@"recovery"][@"from"] isEqual:@"update"] ? @"out of Apple's update" : @"";
        if (lacks) says = lacks;
    }
    NSTextField *l = [NSTextField labelWithString:says];
    l.textColor = NSColor.secondaryLabelColor;
    l.toolTip = says;
    return l;
}

- (NSButton *)button:(NSString *)title action:(SEL)action tag:(NSInteger)tag {
    NSButton *b = [NSButton buttonWithTitle:title target:self action:action];
    b.tag = tag;
    return b;
}
static NSTextField *words(NSString *s) {
    NSTextField *l = [NSTextField wrappingLabelWithString:s];
    l.selectable = NO;
    [l setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return l;
}
static NSStackView *row(NSArray<NSView *> *left, NSArray<NSView *> *right) {
    NSStackView *s = [NSStackView stackViewWithViews:@[]];
    for (NSView *v in left) [s addView:v inGravity:NSStackViewGravityLeading];
    for (NSView *v in right) [s addView:v inGravity:NSStackViewGravityTrailing];
    return s;
}

- (void)make {
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 760, 700) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"Automatic Tests";
    _window.releasedWhenClosed = NO;
    _window.contentMinSize = NSMakeSize(640, 460);
    list = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 700, 400)];
    for (NSArray *c in @[@[@"version", @"Version", @210], @[@"recovery", @"Recovery", @80], @[@"full", @"Full", @70], @[@"note", @"", @330]]) {
        NSTableColumn *one = [[NSTableColumn alloc] initWithIdentifier:c[0]];
        one.title = c[1], one.width = [(NSNumber *)c[2] doubleValue];
        [list addTableColumn:one];
    }
    list.outlineTableColumn = list.tableColumns[0];
    list.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    list.rowHeight = 20;
    list.dataSource = self, list.delegate = self;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 700, 400)];
    scroll.documentView = list, scroll.hasVerticalScroller = YES, scroll.borderType = NSLineBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:220].active = YES;
    kind = [NSSegmentedControl segmentedControlWithLabels:@[@"Recovery", @"Full", @"Both"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(pickKind:)];
    kind.selectedSegment = MAX(0, MIN(2, [kept() integerForKey:@"testsKind"]));
    both = [NSButton checkboxWithTitle:@"macOS 11 with and without its graphics drivers, and both in turns" target:self action:@selector(pickKind:)];
    both.state = [kept() boolForKey:@"testsBoth"] ? NSControlStateValueOn : NSControlStateValueOff;
    sum = words(@""), state = words(@"");
    run = [self button:@"Start" action:@selector(start:) tag:0];
    go_on = [self button:@"Go On" action:@selector(goOn:) tag:0];
    results = [self button:@"Show Results" action:@selector(open:) tag:0];
    keep = [self button:@"Save Results…" action:@selector(keep:) tag:0];
    NSArray<NSView *> *all = @[
        words(@"Starts each version that you pick, opens each of its apps, lets some do a small job, and writes down what works. It needs nobody and shows no windows. The Mac stays awake meanwhile. "
               "Each version's files are deleted after its turn, unless they were here before. Go On takes up a run that was stopped, and tests what the disk had no room for."),
        row(@[kind], @[[self button:@"Newest of Each Major Release" action:@selector(quick:) tag:1], [self button:@"All" action:@selector(quick:) tag:2], [self button:@"None" action:@selector(quick:) tag:0]]), row(@[both], @[[self button:@"11.0.1 to 11.3.1" action:@selector(pickBorrowers:) tag:0]]), scroll, sum, state,
        row(@[results, keep], @[go_on, run])];
    NSStackView *whole = [NSStackView stackViewWithViews:all];
    whole.orientation = NSUserInterfaceLayoutOrientationVertical, whole.alignment = NSLayoutAttributeLeading, whole.spacing = 12;
    whole.edgeInsets = (NSEdgeInsets){16, 16, 16, 16};
    whole.distribution = NSStackViewDistributionFill;
    _window.contentView = whole;
    for (NSView *v in all) [v.widthAnchor constraintEqualToAnchor:whole.widthAnchor constant:-32].active = YES;
    [self update];
    [_window center];
}

- (void)openAll { for (Group *g in groups) if (g == groups[1]) [list expandItem:g]; }

- (void)show {
    [self update];
    [_window makeKeyAndOrderFront:nil];
}
@end
