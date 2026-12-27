#import "remote.h"
#import "base.h"
#import "fetch.h"
#include "bridge.h"
#ifdef LAB
#include "lab.h"
#endif
#include <CommonCrypto/CommonDigest.h>
#include <IOKit/ps/IOPowerSources.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

/* Starts it again when it ends by itself, as after a long time without a network. */
#define REMOTE_KEEPS "(trap 'kill $c; wait $c; exit' TERM; while :; do \"$0\" \"$@\" & c=$!; wait $c; sleep 10 & c=$!; wait $c; done) & p=$!; read x; kill $p; wait $p"
#define CLOUDFLARED "2026.12.2"
#define CHECKSUM "9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3"

static NSString *mine(NSString *name) {
    static NSString *folder;
    if (!folder) {
        folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"macos-uvm-boot-test"];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        chmod(folder.fileSystemRepresentation, 0700);
    }
    return [folder stringByAppendingPathComponent:name];
}

static NSString *text_of(NSString *name) {
    return [[NSString stringWithContentsOfFile:mine(name) encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static bool keep(NSString *name, NSString *text) {
    return [text writeToFile:mine(name) atomically:YES encoding:NSUTF8StringEncoding error:nil] && !chmod(mine(name).fileSystemRepresentation, 0600);
}

NSString *remote_name(void) { return text_of(@"name").length && text_of(@"tunnel").length ? text_of(@"name") : nil; }

/* cloudflared as its makers built it, from their release page. */
static int get_cloudflared(void) {
    if (!access(mine(@"cloudflared").fileSystemRepresentation, X_OK) && [text_of(@"cloudflared.version") isEqual:@CLOUDFLARED]) return 0;
    NSString *file = mine(@"cloudflared.tgz");
    printf("fetching cloudflared " CLOUDFLARED " from github.com/cloudflare/cloudflared\n");
    if (run_tool(@[@"/usr/bin/curl", @"-fsSL", @"--retry", @"3", @"-o", file, @"https://github.com/cloudflare/cloudflared/releases/download/" CLOUDFLARED "/cloudflared-darwin-arm64.tgz"], NULL))
        return printf("error: cloudflared couldn't be fetched\n"), -1;
    NSData *d = [NSData dataWithContentsOfFile:file];
    uint8_t sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, sum);
    char hex[2 * sizeof sum + 1];
    for (size_t i = 0; i < sizeof sum; i++) snprintf(hex + 2 * i, 3, "%02x", sum[i]);
    if (strcmp(hex, CHECKSUM)) return printf("error: cloudflared isn't the file that this app expects, its checksum is %s\n", hex), unlink(file.fileSystemRepresentation), -1;
    if (run_tool(@[@"/usr/bin/tar", @"-xzf", file, @"-C", mine(@"."), @"cloudflared"], NULL)) return printf("error: cloudflared couldn't be unpacked\n"), -1;
    unlink(file.fileSystemRepresentation);
    return keep(@"cloudflared.version", @CLOUDFLARED) ? 0 : -1;
}

static NSString *certificate(void) { return mine(@".cloudflared/cert.pem"); }

/* cloudflared keeps its files in the home folder, so for it that's our folder. What it says shows here and goes to SAID. */
static int cloudflared(NSArray<NSString *> *args, NSString **said) {
    NSTask *t = [NSTask new];
    NSPipe *p = [NSPipe pipe];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    NSMutableData *all = [NSMutableData data];
    env[@"HOME"] = mine(@"");
    t.environment = env;
    t.executableURL = [NSURL fileURLWithPath:mine(@"cloudflared")];
    t.arguments = [@[@"tunnel", @"--no-autoupdate", @"--origincert", certificate()] arrayByAddingObjectsFromArray:args];
    t.standardOutput = t.standardError = p;
    if (![t launchAndReturnError:nil]) return -1;
    for (NSData *d; (d = p.fileHandleForReading.availableData).length;) {
        fwrite(d.bytes, 1, d.length, stdout);
        fflush(stdout);
        [all appendData:d];
    }
    [t waitUntilExit];
    if (said) *said = [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding];
    return t.terminationStatus;
}

static int log_in(void) {
    if (get_cloudflared()) return -1;
    unlink(certificate().fileSystemRepresentation);
    printf("your browser opens Cloudflare's page: sign in there and pick the domain. This waits for it.\n");
    fflush(stdout);
    if (cloudflared(@[@"login"], NULL) || access(certificate().fileSystemRepresentation, R_OK)) return printf("error: the sign-in at Cloudflare didn't finish. If your browser saved a cert.pem in its place, delete it\n"), -1;
    return 0;
}

static int log_out(int result) {
    unlink(certificate().fileSystemRepresentation);
    printf("the certificate of the sign-in is deleted again\n");
    return result;
}

static bool good_name(NSString *name) {
    NSCharacterSet *wrong = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-."].invertedSet;
    return name.length > 3 && name.length < 254 && [name rangeOfCharacterFromSet:wrong].location == NSNotFound && [name containsString:@"."] && ![name hasPrefix:@"-"] && ![name hasPrefix:@"."];
}

int remote_set_up(NSString *name) {
    if (!good_name(name)) return printf("error: that isn't a name like vm.example.com, in small letters\n"), -1;
    if (remote_name()) return printf("a tunnel is set up already. Remove it first to use another name\n"), -1;
    if (log_in()) return -1;
    NSString *file = mine(@"tunnel.json"), *label = [NSString stringWithFormat:@"macos-uvm-boot-test-%08x", arc4random()];
    unlink(file.fileSystemRepresentation);
    if (cloudflared(@[@"create", @"--credentials-file", file, label], NULL)) return printf("error: Cloudflare didn't make the tunnel\n"), log_out(-1);
    chmod(file.fileSystemRepresentation, 0600);
    NSDictionary *made = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] ?: [NSData data] options:0 error:nil];
    NSString *tunnel = [made isKindOfClass:NSDictionary.class] ? made[@"TunnelID"] : nil;
    if (!tunnel.length) return printf("error: the tunnel %s has no credentials here. Delete it in Cloudflare's dashboard\n", label.UTF8String), log_out(-1);
    /* Without --overwrite-dns this fails for a name that exists already. */
    NSString *said = nil;
    int status = cloudflared(@[@"route", @"dns", tunnel, name], &said);
    /* With another domain picked at the sign-in, cloudflared makes NAME.THAT-DOMAIN. */
    bool other = !status && ![said containsString:[NSString stringWithFormat:@"CNAME %@ which", name]];
    if (other) printf("error: Cloudflare made another name than %s, perhaps because another domain was picked. Remove the entry it names above under DNS in its dashboard\n", name.UTF8String);
    if (status) printf("error: the name wasn't made, perhaps because it exists. Nothing there was changed\n");
    if (status || other) {
        printf("%s\n", cloudflared(@[@"delete", tunnel], NULL) ? "the new tunnel couldn't be deleted either: do that in the dashboard too" : "the new tunnel is deleted again");
        unlink(file.fileSystemRepresentation);
        return log_out(-1);
    }
    if (!keep(@"tunnel", tunnel) || !keep(@"name", name)) return log_out(-1);
    printf("the tunnel is set up. Nothing is open until you start a remote session\n");
    return log_out(0);
}

int remote_remove(void) {
    NSString *tunnel = text_of(@"tunnel"), *name = text_of(@"name");
    if (!tunnel.length) return printf("no tunnel is set up\n"), 0;
    if (log_in()) return -1;
    if (cloudflared(@[@"delete", @"-f", tunnel], NULL)) return printf("error: Cloudflare didn't delete the tunnel\n"), log_out(-1);
    for (NSString *n in @[@"tunnel", @"name", @"tunnel.json", @"tunnel.yml"]) unlink(mine(n).fileSystemRepresentation);
    printf("the tunnel is deleted. cloudflared can't delete the DNS entry: remove %s under DNS in Cloudflare's dashboard. It leads nowhere now\n", name.UTF8String);
    return log_out(0);
}

static int listener = -1, held = -1;
static pid_t tunnel_pid;

static bool good_key(NSString *key) {
    NSCharacterSet *wrong = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/=-_.@ "].invertedSet;
    if ([key hasPrefix:@"ssh-ed25519 "] && [key rangeOfCharacterFromSet:wrong].location == NSNotFound) return true;
    printf("error: the key has to be a public one that starts with ssh-ed25519\n");
    return false;
}

int remote_open(const char *dir, NSString *key) {
    if (!good_key(key)) return -1;
    const char *request = strdup([NSString stringWithFormat:@"{\"op\":\"exec\",\"argv\":[\"/Volumes/layer-1/bin/uvm-remote\",\"%@\"]}", key].UTF8String);
    bridge_vm(dir);
    int port = 0;
    if ((listener = bridge_open(request, &port)) < 0) return printf("error: no port for the tunnel\n"), -1;
    if (remote_to_port(port)) return -1;
    printf("REMOTE SESSION OPEN: whoever has the private key of\n  %s\ncan run commands inside the VM. Stop ends it.\n", key.UTF8String);
    return 0;
}

int remote_to_port(int port) {
    extern char **environ;
    NSString *name = remote_name();
    if (!name) return printf("error: set the tunnel up first\n"), -1;
    NSString *rules = [NSString stringWithFormat:@"tunnel: %@\ncredentials-file: \"%@\"\ningress:\n  - hostname: %@\n    service: ssh://127.0.0.1:%d\n  - service: http_status:404\n",
                                                 text_of(@"tunnel"), mine(@"tunnel.json"), name, port];
    if (!keep(@"tunnel.yml", rules)) return -1;
    /* The shell ends cloudflared when our end of the pipe closes, so also when this program is killed. */
    int hold[2];
    posix_spawn_file_actions_t fa;
    if (pipe(hold)) return -1;
    fcntl(hold[1], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, hold[0], 0);
    char *argv[] = {"/bin/sh", "-c", REMOTE_KEEPS, (char *)mine(@"cloudflared").fileSystemRepresentation, "tunnel", "--no-autoupdate", "--metrics", "127.0.0.1:0", "--loglevel", "warn", "--grace-period", "1s",
                    "--config", (char *)mine(@"tunnel.yml").fileSystemRepresentation, "run", NULL};
    int failed = posix_spawn(&tunnel_pid, argv[0], &fa, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    close(hold[0]);
    held = hold[1];
    return failed ? printf("error: cloudflared didn't start\n"), -1 : 0;
}

void remote_close(void) {
    static dispatch_once_t once;
    if (tunnel_pid <= 0) return;
    dispatch_once(&once, ^{
        if (listener >= 0) close(listener);
        close(held);
        waitpid(tunnel_pid, NULL, 0);
        printf("the remote session is closed\n");
    });
}

#ifdef LAB
static volatile sig_atomic_t lab_stops;
static void stop_lab(int s) { (void)s, lab_stops = 1; }
static void lab_over(const char *why) { (void)why, lab_stops = 2; }

/* While the Mac has power it doesn't sleep, and with windows its display stays on, since nothing is drawn on a dark one. caffeinate ends with this program too, however it ends. */
static void keep_awake(bool on, bool display) {
    static pid_t runs;
    char me[16], *argv[] = {"/usr/bin/caffeinate", display ? "-ds" : "-s", "-w", me, NULL};
    extern char **environ;
    CFTypeRef facts = on ? IOPSCopyPowerSourcesInfo() : NULL;
    CFStringRef from = facts ? IOPSGetProvidingPowerSourceType(facts) : NULL;
    on = on && [(__bridge NSString *)from isEqual:@kIOPMACPowerKey];
    if (facts) CFRelease(facts);
    snprintf(me, sizeof me, "%d", getpid());
    if (runs && waitpid(runs, NULL, WNOHANG)) runs = 0;
    if (on && !runs && posix_spawn(&runs, argv[0], NULL, NULL, argv, environ)) runs = 0;
    if (!on && runs) kill(runs, SIGTERM), waitpid(runs, NULL, 0), runs = 0;
}

int lab_session(NSString *key, int hours, bool windows, const char *known) {
    time_t end = time(NULL) + MIN(MAX(hours, 1), 12) * 3600;
    if (!good_key(key) || !remote_name()) return printf("error: set the tunnel up first\n"), -1;
    NSString *log = in_cache(@"lab-log.txt"), *app = [beside(@"x").stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Helpers"];
    lab l = {.folder = strdup(in_cache(@"lab").fileSystemRepresentation), .ours = strdup(cache_dir().fileSystemRepresentation), .app = strdup(app.fileSystemRepresentation),
             .home = strdup(getenv("HOME") ?: "/var/empty"), .server = strdup(beside(@"uvm-remote").fileSystemRepresentation), .key = strdup(key.UTF8String),
             .log = fopen(log.fileSystemRepresentation, "a"), .most_bytes = 40ll << 30, .keep_free = 20ll << 30, .most_vms = 2, .most_memory = (long long)NSProcessInfo.processInfo.physicalMemory / 2, .windows = windows, .known = known, .over = lab_over};
    signal(SIGTERM, stop_lab), signal(SIGINT, stop_lab), signal(SIGHUP, stop_lab), signal(SIGPIPE, SIG_IGN);
    printf("the limits are tried first. If one doesn't hold, nothing is opened\n");
    int bad = lab_limits(&l), port;
    if (bad || lab_stops || lab_open(&l, &port) < 0 || remote_to_port(port)) {
        printf(bad ? "%d of the limits don't hold on this Mac, so the session isn't opened\n" : "the session isn't opened\n", bad);
        lab_close(), remote_close();
        const char *names = lab_stops ? NULL : lab_only_names(bad);
        if (names) printf(LAB_ASKS "%s\n", names);
        return names ? LAB_ASKED : 1;
    }
    printf("EXPERIMENTS ON THIS MAC: whoever has the private key of\n  %s\ncan run commands in the sandbox%s. Stop ends it and all that it started. Each command shows here and in %s, but not what is sent to it to read\n", key.UTF8String, windows ? " and show windows" : "", log.UTF8String);
    for (unsigned i = 0; !lab_stops && time(NULL) < end && getppid() != 1; i++, usleep(200000)) if (i % 50 == 0) keep_awake(true, windows);
    keep_awake(false, false);
    if (time(NULL) >= end) printf("the session's time is up\n");
    remote_close();
    lab_close();
    return 0;
}
#endif
