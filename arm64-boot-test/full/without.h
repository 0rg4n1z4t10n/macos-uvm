/* The full system without a window and without a login, and without some of Apple's services if UVM_LEAVE_OUT names them. Part of full.m. */

static const struct { const char *name, *jobs; } OPTIONAL[] = {
    {"runningboardd", "system/com.apple.runningboardd"},
    {"tccd", "system/com.apple.tccd.system user/501/com.apple.tccd"},
    {"sandboxd", "system/com.apple.sandboxd"},
    {"powerd", "system/com.apple.powerd"},
};
enum { OPTIONALS = sizeof OPTIONAL / sizeof *OPTIONAL, EVERY_ONE = (1 << OPTIONALS) - 1 };

/* "tccd,powerd", "all", or nothing, as one bit for each service. -1 for a name that isn't in the list. */
static int left_out(const char *names) {
    int set = 0;
    for (const char *p = names ?: ""; *(p += strspn(p, ", "));) {
        const size_t n = strcspn(p, ", ");
        int bit = n == 3 && !strncmp(p, "all", 3) ? EVERY_ONE : 0;
        for (int i = 0; i < OPTIONALS; i++) if (strlen(OPTIONAL[i].name) == n && !strncmp(p, OPTIONAL[i].name, n)) bit = 1 << i;
        if (!bit) return -1;
        set |= bit, p += n;
    }
    return set;
}

static NSString *set_name(int set) {
    if (!set) return @"normal";
    if (set == EVERY_ONE) return @"all four";
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < OPTIONALS; i++) if (set >> i & 1) [a addObject:@(OPTIONAL[i].name)];
    return [a componentsJoinedByString:@"+"];
}

/* A disk for each set, out of the desktop's, with which it shares its blocks. The number before the set goes up with what bare in without.sh writes. */
static NSString *bare_disk(int set) { return [NSString stringWithFormat:@"bare-1-%d.img", set]; }
static bool make_bare(int set, NSString *compiler, NSString *writes, NSString *helper) {
    if (there(bare_disk(set))) return true;
    step([@"a disk for starts without a window, services: " stringByAppendingString:set ? [@"without " stringByAppendingString:set_name(set)] : @"all of Apple's"]);
    NSMutableString *off = [NSMutableString stringWithString:@"OFF='"];
    for (int i = 0; i < OPTIONALS; i++) if (set >> i & 1) [off appendFormat:@" %s", OPTIONAL[i].jobs];
    [off appendString:@"'"];
    int making = use_making(folder.fileSystemRepresentation);
    bool good = room_for(2, 2, @"The disk") && copies_of(@"user.img", writes, helper) && vm_start(at(@"base.img"), settings(writes, helper, @{@"SECONDS": @"240"}), 90000) &&
                (!compiler || bring(compiler, @"compiler.zip")) && do_inside(@"bare", off, nil);
    if (vm_pid) vm_end(good ? 60 : 0);
    good = good && !rename(writes.fileSystemRepresentation, at(bare_disk(set)).fileSystemRepresentation);
    use_made(making);
    return good;
}

static char bare_copies[NEW_FOLDER];
static bool bare_folder(NSString **writes, NSString **helper) {
    if (!new_folder(bare_copies)) return false;
    *writes = [@(bare_copies) stringByAppendingPathComponent:@"writes"], *helper = [@(bare_copies) stringByAppendingPathComponent:@"helper.img"];
    left[0] = strdup((*writes).fileSystemRepresentation), left[1] = strdup((*helper).fileSystemRepresentation);
    return true;
}

/* Seconds until the first command's answer, or a negative number. */
static double bare_start(int set, NSString *writes, NSString *helper) {
    if (!copies_of(bare_disk(set), writes, helper)) return wrong(@"the disks can't be copied");
    const CFAbsoluteTime from = CFAbsoluteTimeGetCurrent();
    if (!vm_start(at(@"base.img"), settings(writes, helper, @{@"SECONDS": @(getenv("UVM_SECONDS") ?: "1200")}), 90000)) return wrong(@"the full system didn't answer");
    return CFAbsoluteTimeGetCurrent() - from;
}

int full_run(NSString *version, NSString *first, NSString *command) {
    const int set = left_out(getenv("UVM_LEAVE_OUT"));
    if (set < 0) return wrong(@"UVM_LEAVE_OUT knows runningboardd, tccd, sandboxd, powerd and all"), 2;
    int bad = full_make(version, first);
    if (bad) return bad;
    NSString *writes, *helper;
    if (!bare_folder(&writes, &helper)) return 1;
    int status = 1;
    if (make_bare(set, nil, writes, helper)) {
        const double s = bare_start(set, writes, helper);
        if (s >= 0) printf("the full system answers after %.2f s, services: %s%s\n", s, set ? "without " : "", set ? set_name(set).UTF8String : "all of Apple's"), status = say(command, nil, nil);
        if (vm_pid) vm_end(0);
    } else wrong(@"the disk for starts without a window couldn't be made");
    [NSFileManager.defaultManager removeItemAtPath:@(bare_copies) error:nil];
    return status;
}

static NSString *middle(NSArray<NSNumber *> *all, int digits) {
    if (!all.count) return @"–";
    NSArray<NSNumber *> *s = [all sortedArrayUsingSelector:@selector(compare:)];
    return [NSString stringWithFormat:@"%.*f (%.*f to %.*f)", digits, s[s.count / 2].doubleValue, digits, s[0].doubleValue, digits, s[s.count - 1].doubleValue];
}

/* Starts in turns with Apple's services, without each one, and without all four. What came goes to trial.tsv line by line, and a table to trial.md. */
int full_trial(NSString *version, NSString *first, int rounds) {
    static const int sets[] = {0, 1, 2, 4, 8, EVERY_ONE};
    enum { SETS = sizeof sets / sizeof *sets };
    int bad = full_make(version, first);
    if (bad) return bad;
    NSString *writes, *helper;
    if (!bare_folder(&writes, &helper)) return 1;
    bool made[SETS];
    for (int i = 0; i < SETS; i++) drop(bare_disk(sets[i])); /* one from full run has no compiler */
    for (int i = 0; i < SETS; i++) if (!(made[i] = make_bare(sets[i], getenv("UVM_TRIAL_COMPILER") ? @(getenv("UVM_TRIAL_COMPILER")) : nil, writes, helper))) wrong([@"no disk without " stringByAppendingString:set_name(sets[i])]);
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *got = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *good = [NSMutableDictionary dictionary], *tried = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *tries = [NSMutableArray array];
    NSMutableArray<NSCountedSet *> *reports = [NSMutableArray array];
    for (int i = 0; i < SETS; i++) [reports addObject:[NSCountedSet set]];
    FILE *log = fopen(at(@"trial.tsv").fileSystemRepresentation, "w");
    void (^add)(int, NSString *, double) = ^(int i, NSString *what, double v) {
        NSString *k = [NSString stringWithFormat:@"%d %@", i, what];
        if (!got[k]) got[k] = [NSMutableArray array];
        [got[k] addObject:@(v)];
        if (log) fprintf(log, "%s\t%s\t%.2f\n", set_name(sets[i]).UTF8String, what.UTF8String, v), fflush(log);
    };
    const int quiet = atoi(getenv("UVM_TRIAL_QUIET") ?: "30");
    NSString *site = [NSString stringWithFormat:@"SITE='%s'", getenv("UVM_TRIAL_SITE") ?: ""];
    for (int r = 0; r < rounds; r++)
        for (int k = 0; k < SETS; k++) {
            const int i = (k + r) % SETS;
            if (!made[i]) continue;
            step([NSString stringWithFormat:@"round %d of %d, %@", r + 1, rounds, set_name(sets[i])]);
            const double s = bare_start(sets[i], writes, helper);
            if (s < 0) { add(i, @"no start", 1); if (vm_pid) vm_end(0); continue; }
            add(i, @"first command", s);
            sleep((unsigned)quiet);
            NSMutableString *said = [NSMutableString string];
            if (!do_inside(@"count", site, said)) add(i, @"no count", 1);
            for (NSString *l in [said componentsSeparatedByString:@"\n"]) {
                NSArray<NSString *> *w = [l componentsSeparatedByString:@" "];
                if ([l hasPrefix:@"COUNT "] && w.count == 3) add(i, w[1], w[2].doubleValue);
                if ([l hasPrefix:@"REPORT "] && w.count == 3) [reports[(NSUInteger)i] addObject:w[1]];
                if (![l hasPrefix:@"TRY "] || w.count < 4) continue;
                NSString *one = [NSString stringWithFormat:@"%d %@", i, w[1]];
                if (![tries containsObject:w[1]]) [tries addObject:w[1]];
                tried[one] = @(tried[one].intValue + 1), good[one] = @(good[one].intValue + [w[2] isEqual:@"good"]);
                if (log) fprintf(log, "%s\t%s\n", set_name(sets[i]).UTF8String, l.UTF8String), fflush(log);
            }
            const CFAbsoluteTime from = CFAbsoluteTimeGetCurrent();
            say(@"(sleep 0.2; shutdown -h now) > /dev/null 2>&1 &", nil, nil);
            for (int t = 0; t < 600 && vm.running; t++) usleep(100000);
            add(i, vm.running ? @"no shutdown" : @"shutdown", vm.running ? 1 : CFAbsoluteTimeGetCurrent() - from);
            vm_end(0);
        }
    if (log) fclose(log);
    NSMutableString *t = [NSMutableString stringWithFormat:@"macOS %@ without a window, %d rounds, %d s after the first command. Middle (lowest to highest).\n\n| |", now->version, rounds, quiet];
    for (int i = 0; i < SETS; i++) [t appendFormat:@" %@%@ |", sets[i] ? @"without " : @"", set_name(sets[i])];
    [t appendString:@"\n|---|"];
    for (int i = 0; i < SETS; i++) [t appendString:@"---|"];
    const struct { NSString *key, *title; int digits; } rows[] = {{@"first command", @"First command, s", 2}, {@"processes", @"Processes", 0}, {@"memory", @"Memory in use, MB", 0}, {@"shutdown", @"Shutdown, s", 1}};
    for (size_t n = 0; n < sizeof rows / sizeof *rows; n++) {
        [t appendFormat:@"\n| %@ |", rows[n].title];
        for (int i = 0; i < SETS; i++) [t appendFormat:@" %@ |", middle(got[[NSString stringWithFormat:@"%d %@", i, rows[n].key]], rows[n].digits)];
    }
    for (int s = 0; s < OPTIONALS; s++) {
        [t appendFormat:@"\n| %s runs |", OPTIONAL[s].name];
        for (int i = 0; i < SETS; i++) { NSArray *a = got[[NSString stringWithFormat:@"%d %s", i, OPTIONAL[s].name]]; [t appendFormat:@" %d of %lu |", [[a valueForKeyPath:@"@sum.self"] intValue], (unsigned long)a.count]; }
    }
    for (NSString *w in tries) {
        [t appendFormat:@"\n| %@ works |", w];
        for (int i = 0; i < SETS; i++) { NSString *k = [NSString stringWithFormat:@"%d %@", i, w]; [t appendFormat:@" %d of %d |", good[k].intValue, tried[k].intValue]; }
    }
    [t appendString:@"\n| starts that failed |"];
    for (int i = 0; i < SETS; i++) [t appendFormat:@" %@ |", !made[i] ? @"no disk" : @(got[[NSString stringWithFormat:@"%d no start", i]].count)];
    [t appendString:@"\n| crash reports in |"];
    for (int i = 0; i < SETS; i++) { NSArray *a = [reports[(NSUInteger)i].allObjects sortedArrayUsingSelector:@selector(compare:)]; [t appendFormat:@" %@ |", a.count ? [a componentsJoinedByString:@", "] : @"none"]; }
    [t appendString:@"\n"];
    [t writeToFile:at(@"trial.md") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    for (int i = 0; i < SETS; i++) drop(bare_disk(sets[i]));
    [NSFileManager.defaultManager removeItemAtPath:@(bare_copies) error:nil];
    printf("\n%sThe table is in %s, each single value in trial.tsv beside it.\n", t.UTF8String, at(@"trial.md").fileSystemRepresentation);
    return 0;
}
