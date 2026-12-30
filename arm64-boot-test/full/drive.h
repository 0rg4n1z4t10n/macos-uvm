#pragma once
/* Runs this program's own commands and works in the VMs that they start: for the tests (tests.m) and for the quick disks (quick.m). Each has its own copy. */
#import "../src/base.h"
#include "../src/ask.h"
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>

#define SHARED static __attribute__((unused))
SHARED volatile sig_atomic_t stopped;
SHARED volatile pid_t child;
SHARED void stop(int s) { (void)s, stopped = 1; if (child > 0) kill(child, SIGTERM); }
SHARED double now(void) { return CFAbsoluteTimeGetCurrent(); }

/* One of this program's own commands, with its output in a file that grows. */
@interface Run : NSObject
@property NSTask *task;
@property NSString *log;
@property double from;
@end

SHARED Run *start_with(NSString *program, NSArray<NSString *> *args, NSDictionary *more, NSString *log) {
    Run *r = [Run new];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    [env removeObjectForKey:@"BASH_ENV"]; /* a script of ours would run it first */
    env[@"OLD_GRAPHICS"] = getenv("OLD_GRAPHICS") ? @(getenv("OLD_GRAPHICS")) : nil;
    [env addEntriesFromDictionary:more];
    r.task = [NSTask new], r.log = log, r.from = now();
    r.task.executableURL = [NSURL fileURLWithPath:program];
    r.task.arguments = args, r.task.environment = env;
    [NSFileManager.defaultManager createFileAtPath:log contents:nil attributes:nil];
    r.task.standardOutput = r.task.standardError = [NSFileHandle fileHandleForWritingAtPath:log];
    if (stopped || ![r.task launchAndReturnError:nil]) return nil;
    child = r.task.processIdentifier;
    return r;
}
SHARED Run *start(NSArray<NSString *> *args, NSDictionary *more, NSString *log) { return start_with(beside(@"uvm-boot-test"), args, more, log); }
SHARED NSString *said(Run *r) { return [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:r.log] ?: [NSData data] encoding:NSISOLatin1StringEncoding] ?: @""; }
SHARED NSString *line_with(Run *r, NSString *what) {
    for (NSString *l in [said(r) componentsSeparatedByString:@"\n"]) if ([l containsString:what]) return l;
    return nil;
}
/* The program asks its VM to end when it is asked itself. */
SHARED void end(Run *r) {
    if (!r) return;
    for (int s = 0; s < 3 && r.task.running; s++) {
        kill(r.task.processIdentifier, s < 2 ? SIGTERM : SIGKILL);
        for (int i = 0; i < 200 && r.task.running; i++) usleep(100000);
    }
    [r.task waitUntilExit];
    child = 0;
}
SHARED bool wait_for(Run *r, double seconds) {
    double until = now() + seconds;
    while (r.task.running && now() < until && !stopped) usleep(100000);
    if (r.task.running) return false;
    child = 0;
    return true;
}

enum { LOST = -1, LATE = -2 };
/* A line of shell in the VM, with a limit for all of it. */
SHARED int inside(NSString *vm, NSString *line, NSData *input, double seconds, NSMutableData *out) {
    static char piece[1 << 20];
    NSData *ask = [NSJSONSerialization dataWithJSONObject:@{@"op": @"exec", @"argv": @[@"/bin/sh", @"-c", line]} options:0 error:nil];
    char kind = 0, dir[200];
    snprintf(dir, sizeof dir, "%s/vsock", vm.fileSystemRepresentation);
    int fd = ask_open(dir, 3, 7070, [[NSString alloc] initWithData:ask encoding:NSUTF8StringEncoding].UTF8String), status = LOST;
    if (fd < 0) return LOST;
    double until = now() + seconds;
    struct timeval t = {.tv_sec = 1};
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &(struct timeval){.tv_sec = 20}, sizeof t);
    for (NSUInteger o = 0; o < input.length; o += 32768) if (ask_send(fd, (const char *)input.bytes + o, (unsigned)MIN(32768, input.length - o))) return close(fd), LOST;
    if (input) ask_send(fd, piece, 0);
    while (!stopped) {
        fd_set ready;
        FD_ZERO(&ready), FD_SET(fd, &ready);
        t = (struct timeval){.tv_sec = 0, .tv_usec = 200000};
        int is = select(fd + 1, &ready, NULL, NULL, &t);
        if (now() > until) { status = LATE; break; }
        if (is <= 0) continue;
        int n = ask_next(fd, &kind, piece, sizeof piece);
        if (n < 0) break;
        const char *s = kind == ASK_EXIT ? strstr(piece, "\"status\":") : NULL;
        if (s) status = atoi(s + 9);
        if (kind == ASK_EXIT) break;
        [out appendBytes:piece length:(NSUInteger)n];
    }
    close(fd);
    return status;
}
SHARED bool put(NSString *vm, NSData *d, NSString *path, NSString *mode) {
    return d && !inside(vm, [NSString stringWithFormat:@"head -c %lu > %@ && chmod %@ %@", (unsigned long)d.length, path, mode, path], d, 60, nil);
}
