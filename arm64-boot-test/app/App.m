/* The window: explains what the test does, starts uvm-boot-test and shows what it prints. BootTest --picture FILE draws the window into a PNG and ends. */
#import <AppKit/AppKit.h>
#include "stamp.h"
#ifdef LAB
#include "lab.h"
#endif

static NSString *const facts[][2] = {
    {@"Downloads", @"@DOWNLOAD@ from Apple's download server, once, and the keys for two parts from Apple's key server. Safari and Calculator download 2.5 GB more, once. Another macOS downloads about 1 to 1.6 GB, once for each version. Nothing is uploaded."},
    {@"Disk", @"@DISK@ in ~/Library/Caches/macos-uvm-boot-test, and @SAFARI@ more with Safari or Calculator, which need 20 GB free while their disks are made. Another macOS takes about 4 to 6 GB for each version. Remove Files deletes it."},
    {@"Permissions", @"None. No administrator password and no change to system settings. The virtual machine sees no files of this Mac but a copy of its Calculator. It opens captive.apple.com and www.apple.com, and the pages you visit in a browser there, through this Mac's connection."},
    {@"Load", @"Up to 8 GB of memory and four processor cores, for 12 minutes at most after the download, about 2 for Test Drawing. An app opened in the VM ends when you quit it, when you press Stop, or by itself after 20 minutes."},
    {@"Report", @"Chip, macOS version, timings and the test kernel's log. No names, serial numbers or files."}};
static NSString *const about = @"Starts macOS in a small virtual machine. Test Drawing checks the pictures it draws. Time Starts times each stage up to the first command answered inside it. Open in the VM shows an app of the virtual machine in windows of this Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser or Safari. If no window opens within a minute, it says so and stops.";
static NSString *const apps[][2] = {{@"Terminal", @"terminal"}, {@"Calculator (with Safari's files)", @"calculator"}, {@"Disk Utility", @"disk-utility"}, {@"Startup Disk", @"startup-disk"}, {@"RepairAssistant", @"repair-assistant"}, {@"Web Browser", @"web-browser"}, {@"Safari (2.5 GB more)", @"safari"}};
#ifndef PREVIEW
static NSString *const remote_key = @"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLbX6/YFC10rb+chUPq0CfEEqzHklSRnNPiMUGryLED uvm-remote"; /* its private half is only on the machine that Claude works on */
#endif
#define COUNT(a) (sizeof(a) / sizeof *(a))

@interface BootTest : NSObject <NSApplicationDelegate>
@end

@implementation BootTest {
    NSWindow *window;
    NSButton *check, *report, *stop, *copy, *save, *clean;
    NSTextField *banner;
    NSPopUpButton *open, *remote;
    NSProgressIndicator *busy;
    NSTextView *text;
    NSTask *task;
    NSString *last;
    double shown; /* when this app's window was there */
    int starts;
    NSDate *until; /* when a remote session ends by itself */
}

static NSString *in_caches(NSString *name) {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return [folder stringByAppendingPathComponent:name];
}

#ifndef PREVIEW
static NSString *remote_name(void) {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
    if (![NSFileManager.defaultManager fileExistsAtPath:[folder stringByAppendingPathComponent:@"tunnel"]]) return nil;
    return [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"name"] encoding:NSUTF8StringEncoding error:nil];
}

#endif

- (void)update {
    BOOL running = task != nil, empty = !text.string.length;
    check.enabled = report.enabled = remote.enabled = open.enabled = clean.enabled = !running;
    BOOL here = [last isEqual:@"lab"], session = running && (here || [last hasPrefix:@"remote"]);
    NSString *says = [NSString stringWithFormat:here ? @"Remote experiments on this Mac until %@" : @"Remote session open until %@", [NSDateFormatter localizedStringFromDate:until ?: NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle]];
    banner.hidden = !session;
    banner.stringValue = session ? [says stringByAppendingString:@" at the latest. Stop ends it."] : @"";
    window.title = session ? [@"macOS Boot Test @VERSION@: r" stringByAppendingString:[says substringFromIndex:1]] : @"macOS Boot Test @VERSION@";
    stop.enabled = running;
    copy.enabled = !empty;
    save.enabled = !empty && !running;
    if (running) [busy startAnimation:nil];
    else [busy stopAnimation:nil];
}

- (void)add:(NSString *)s {
    NSDictionary *look = @{NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular], NSForegroundColorAttributeName: NSColor.textColor};
    [text.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:look]];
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

- (void)start:(NSArray<NSString *> *)arguments {
    if (task) return;
    double click = wall_ms(), launched = born_ms();
    set_click(click);
    NSTask *t = [NSTask new];
    NSPipe *pipe = [NSPipe pipe];
    t.executableURL = [NSURL fileURLWithPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Helpers/uvm-boot-test"]];
    t.arguments = arguments;
    t.standardOutput = t.standardError = pipe;
    text.string = @"";
    last = arguments[0];
    NSFileHandle *kept = nil;
    if ([@[@"check", @"report", @"open", @"compare"] containsObject:last]) {
        NSString *file = in_caches([([last isEqual:@"compare"] ? last : arguments.lastObject) stringByAppendingString:@".txt"]);
        [NSFileManager.defaultManager createFileAtPath:file contents:nil attributes:nil];
        kept = [NSFileHandle fileHandleForWritingAtPath:file];
    }
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"UVM_CLICK"] = [NSString stringWithFormat:@"%.3f", click];
    env[@"UVM_APP_START"] = [NSString stringWithFormat:@"%.3f", launched];
    env[@"UVM_STAMP"] = @"1";
    env[@"UVM_SCREEN"] = [NSString stringWithFormat:@"%.0fx%.0f@%d", NSScreen.mainScreen.frame.size.width, NSScreen.mainScreen.frame.size.height, NSScreen.mainScreen.backingScaleFactor > 1 ? 2 : 1];
    t.environment = env;
    NSString *head = [NSString stringWithFormat:@"clicked: %@. It is start %d since macOS Boot Test was opened, %.1f s ago; its window was there after %.0f ms\n",
                                                [arguments[0] hasPrefix:@"remote"] ? @"remote session" : [arguments[0] isEqual:@"lab"] ? @"experiments on this Mac" : [arguments[0] hasPrefix:@"tunnel"] ? @"tunnel" : [arguments componentsJoinedByString:@" "],
                                                ++starts, (click - launched) / 1e3, shown - launched];
    NSMutableString *waiting = [NSMutableString string];
    head = with_times(waiting, head, NO);
    [kept writeData:[head dataUsingEncoding:NSUTF8StringEncoding]];
    [self add:head];
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (!d.length) h.readabilityHandler = nil;
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        s = with_times(waiting, s, !d.length);
        if (!s.length) return;
        [kept writeData:[s dataUsingEncoding:NSUTF8StringEncoding]];
        dispatch_async(dispatch_get_main_queue(), ^{ [self add:s]; });
    };
    t.terminationHandler = ^(NSTask *ended) { dispatch_async(dispatch_get_main_queue(), ^{ self->task = nil; [self update]; }); [self after:ended arguments:arguments]; };
    NSError *bad = nil;
    if ([t launchAndReturnError:&bad]) task = t;
    else [self add:bad.localizedDescription];
    [self update];
}

- (void)after:(NSTask *)ended arguments:(NSArray<NSString *> *)arguments {
#ifdef LAB
    if (![arguments[0] isEqual:@"lab"] || ended.terminationStatus != LAB_ASKED) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ if (!self->task) [self allow:arguments]; });
#endif
}

- (void)check:(id)sender { [self start:@[@"check"]]; }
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
                                    "Each command shows in the window here. Stop, quitting the app or %@", name, long_one ?
                                    @"twelve hours end it.\n\nFrom inside, two things more can be asked for, by fixed words: that the VM starts again, and pictures of the VM's own windows, "
                                     "which this app draws itself, without recording the screen. It also sees Apple's own files of Rosetta, if this Mac has it, on a disk made for it in the same cache folder. A VM that ends by itself comes back. While the Mac has power it doesn't go to sleep, but its display may." :
                                    @"two hours end it. From inside, a new start of the VM and pictures of the VM's own windows can be asked for."],
        @[@"Start Session", @"Cancel", @"Remove Tunnel"], @"ssh-ed25519 …", &line, nil, NULL, 0);
    if (!pressed) {
        until = [NSDate dateWithTimeIntervalSinceNow:(long_one ? 12 : 2) * 3600];
        [self start:@[long_one ? @"remote-night" : @"remote", line]];
    }
    else if (pressed == 2) [self start:@[@"tunnel-remove"]];
}

- (void)remote:(id)sender { [self openRemote:NO]; }
- (void)night:(id)sender { [self openRemote:YES]; }
#ifdef LAB
/* All other limits held, but some of what tells this Mac from others can be read. Goes on only with the user's word for just these. */
- (void)allow:(NSArray<NSString *> *)arguments {
    NSArray<NSString *> *parts = [text.string componentsSeparatedByString:@LAB_ASKS];
    if (parts.count != 2 || arguments.count > 4) return;
    NSString *kinds = [parts[1] componentsSeparatedByString:@"\n"][0];
    NSAlert *a = [NSAlert new];
    a.messageText = @"Experiments could read some of this Mac's numbers";
    a.informativeText = [NSString stringWithFormat:@"All other limits hold, but macOS's sandbox doesn't hide: %@.\n\nNothing is open yet. With Open Anyway, programs of this session could read these. They aren't read on purpose, "
                                                    "and stay out of files, logs and messages.", [[kinds stringByReplacingOccurrencesOfString:@"-" withString:@" "] stringByReplacingOccurrencesOfString:@"," withString:@", "]];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Open Anyway"];
    if ([a runModal] == NSAlertFirstButtonReturn + 1) [self start:[arguments arrayByAddingObject:kinds]];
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
         "They run as your user without administrator rights, in a sandbox: they can write only to ~/Library/Caches/macos-uvm-boot-test/lab, up to 256 GB while 16 GB of the disk stay free, and can't read your files, keychain, clipboard, "
         "camera, microphone or screen, open apps, or reach your network or the internet, except a few of Apple's servers (downloads, recovery and signing).\n\n"
         "ONE GAP that macOS's sandbox can't close: they can read how your other open programs were started. That can include passwords or tokens that somebody gave a program on its command line or in its settings.\n\n"
         "They can use the hypervisor, the graphics card, "
         "and up to half of the memory. The Mac stays awake meanwhile, on battery down to 20 %, and with windows its display stays on.\n\n"
         "KEEP THE LID OPEN: without power and an external display, a Mac with a closed lid goes to sleep, and this app can't stop that. The same goes for Sleep in the Apple menu and an empty battery. After such a sleep the session goes on by itself.\n\n"
         "Windows only open if the box is ticked. The box and the time are as you chose them last. Timing an app up to its picture needs them. With it they can open windows here, and they can see the names of the apps that run, which windows are open and where, not what is in them.\n\n"
         "The app tries these limits first and opens nothing if one doesn't hold. If only a number of this Mac can be read, like a serial number, it asks you first. Each command shows here, but not text that is sent to a command to read. Stop, quitting the app or the end of the time ends everything that was started.",
        @[@"1 Hour", @"3 Hours", @"6 Hours", @"12 Hours", @"Cancel"], @"ssh-ed25519 …", &line, @"Let experiments show windows", &windows, usual == NSNotFound ? 0 : usual);
    if (pressed < 0 || pressed >= (NSInteger)hours.count) return;
    [kept setBool:windows forKey:@"experimentsShowWindows"];
    [kept setInteger:hours[pressed].integerValue forKey:@"experimentsHours"];
    until = [NSDate dateWithTimeIntervalSinceNow:hours[pressed].doubleValue * 3600];
    [self start:@[@"lab", line, hours[pressed].stringValue, windows ? @"windows" : @"no-windows"]];
}
#endif
#endif
- (void)clean:(id)sender { [self start:@[@"clean"]]; }
- (void)compare:(id)sender { [self start:@[@"compare", @"terminal"]]; }
- (void)openApp:(NSMenuItem *)item { [self start:@[@"open", apps[item.tag][1]]]; }
- (void)openOlder:(NSMenuItem *)item { [self start:[@[@"open"] arrayByAddingObjectsFromArray:item.representedObject]]; }
- (void)stop:(id)sender { [task terminate]; }

- (void)copyReport:(id)sender {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text.string forType:NSPasteboardTypeString];
}

- (void)save:(id)sender {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"macos-uvm-report.txt";
    if ([panel runModal] != NSModalResponseOK) return;
    NSString *more = [last isEqual:@"check"] ? [NSString stringWithContentsOfFile:in_caches(@"check-whole.txt") encoding:NSUTF8StringEncoding error:nil] : nil;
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

- (NSView *)controls {
    check = [self button:@"Test Drawing" action:@selector(check:)];
    check.keyEquivalent = @"\r";
    report = [self button:@"Time Starts" action:@selector(report:)];
#ifndef PREVIEW
    remote = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 0, 0) pullsDown:YES];
    [remote addItemWithTitle:@"Remote"];
    [remote.menu addItemWithTitle:@"Session in the VM…" action:@selector(remote:) keyEquivalent:@""].target = self;
    [remote.menu addItemWithTitle:@"Session in the VM for the Night…" action:@selector(night:) keyEquivalent:@""].target = self;
#ifdef LAB
    [remote.menu addItemWithTitle:@"Experiments on This Mac…" action:@selector(experiments:) keyEquivalent:@""].target = self;
#endif
#endif
    banner = label(@"", YES);
    banner.textColor = [NSColor colorWithSRGBRed:0.85 green:0.1 blue:0.1 alpha:1];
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
    stop = [self button:@"Stop" action:@selector(stop:)];
    busy = [NSProgressIndicator new];
    busy.style = NSProgressIndicatorStyleSpinning;
    busy.controlSize = NSControlSizeSmall;
    busy.displayedWhenStopped = NO;
    copy = [self button:@"Copy Report" action:@selector(copyReport:)];
    save = [self button:@"Save Whole Report…" action:@selector(save:)];
    clean = [self button:@"Remove Files" action:@selector(clean:)];
    NSStackView *row = [NSStackView stackViewWithViews:@[]];
    for (NSView *v in (remote ? @[check, report, open, remote, stop, busy] : @[check, report, open, stop, busy])) [row addView:v inGravity:NSStackViewGravityLeading];
    for (NSView *v in @[copy, save, clean]) [row addView:v inGravity:NSStackViewGravityTrailing];
    return row;
}

- (NSView *)reportView {
    NSScrollView *scroll = [NSTextView scrollableTextView];
    text = (NSTextView *)scroll.documentView;
    text.editable = NO;
    text.textContainerInset = NSMakeSize(4, 8);
    scroll.borderType = NSLineBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:180].active = YES;
    return scroll;
}

- (void)makeWindow {
    window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1100, 660) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                           backing:NSBackingStoreBuffered defer:NO];
    window.title = @"macOS Boot Test @VERSION@";
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(1000, 580);
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    for (size_t i = 0; i < COUNT(facts); i++) [grid addRowWithViews:@[label(facts[i][0], YES), label(facts[i][1], NO)]];
    grid.columnSpacing = 12;
    NSArray<NSView *> *parts = @[label(about, NO), grid, [self controls], banner, [self reportView]];
    NSStackView *all = [NSStackView stackViewWithViews:parts];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeLeading;
    all.distribution = NSStackViewDistributionFill;
    all.spacing = 12;
    all.edgeInsets = (NSEdgeInsets){16, 16, 16, 16};
    window.contentView = all;
    for (NSView *v in parts) [v.widthAnchor constraintEqualToAnchor:all.widthAnchor constant:-32].active = YES;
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
    make_menus();
    [self makeWindow];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    shown = wall_ms();
    NSArray<NSString *> *words = NSProcessInfo.processInfo.arguments;
    if (words.count != 3 || ![words[1] isEqual:@"--picture"]) return;
    [self add:@"uvm-boot-test, a line of the report\n"];
    [window layoutIfNeeded];
    NSView *v = window.contentView;
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    exit([[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:words[2] atomically:YES] ? 0 : 1);
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
- (void)applicationWillTerminate:(NSNotification *)n { [task terminate]; }
@end

int main(void) {
    @autoreleasepool {
        static BootTest *delegate;
        NSApplication.sharedApplication.delegate = delegate = [BootTest new];
        NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
        [NSApp run];
    }
}
