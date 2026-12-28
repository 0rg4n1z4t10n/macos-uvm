#import <Foundation/Foundation.h>
#include "awake.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* A full battery's percent, or 100 with power from the wall. */
static int charge_left(bool *wall) {
    CFTypeRef facts = IOPSCopyPowerSourcesInfo();
    CFArrayRef list = facts ? IOPSCopyPowerSourcesList(facts) : NULL;
    int left = 100;
    *wall = !facts || [(__bridge NSString *)IOPSGetProvidingPowerSourceType(facts) isEqual:@kIOPMACPowerKey];
    for (id one in (__bridge NSArray *)list) {
        NSDictionary *d = (__bridge NSDictionary *)IOPSGetPowerSourceDescription(facts, (__bridge CFTypeRef)one);
        if (!*wall && [d[@kIOPSMaxCapacityKey] intValue]) left = 100 * [d[@kIOPSCurrentCapacityKey] intValue] / [d[@kIOPSMaxCapacityKey] intValue];
    }
    if (list) CFRelease(list);
    if (facts) CFRelease(facts);
    return left;
}

static NSString *sleep_reason(void) {
    io_service_t root = IOServiceGetMatchingService(0, IOServiceMatching("IOPMrootDomain"));
    NSString *why = root ? CFBridgingRelease(IORegistryEntryCreateCFProperty(root, (__bridge CFStringRef)@"Last Sleep Reason", NULL, 0)) : nil;
    if (root) IOObjectRelease(root);
    if (![why isKindOfClass:NSString.class]) return @"macOS doesn't say why";
    return [why isEqual:@"Clamshell Sleep"] ? @"its lid was closed" : [why isEqual:@"Low Power Sleep"] ? @"its battery was nearly empty" : [why isEqual:@"Software Sleep"] ? @"it was told to" : [why isEqual:@"Idle Sleep"] ? @"nobody used it" : why;
}

/* caffeinate ends with this program too, however it ends. Below 20 % the battery is left to macOS. No program can stop the sleep of a closed lid without power and an external display, of the Apple menu or of an empty battery. */
void keep_awake(bool on, bool display) {
    static pid_t runs;
    static int told = -1;
    static uint64_t asleep;
    char me[16], *argv[] = {"/usr/bin/caffeinate", display ? "-dis" : "-is", "-w", me, NULL};
    extern char **environ;
    bool wall = true;
    int left = on ? charge_left(&wall) : 100, now = wall ? 0 : left > 20 ? 1 : 2;
    uint64_t gone = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (on && asleep && gone > asleep + 5000000000ull) printf("this Mac slept for %llu minutes: %s\n", (gone - asleep + 30000000000ull) / 60000000000ull, sleep_reason().UTF8String);
    asleep = gone;
    if (on && now != told && (now || told > 0)) printf(now == 0 ? "back on power, this Mac stays awake\n" : now == 1 ? "on battery (%d %%), this Mac stays awake down to 20 %%\n" : "on battery (%d %%), this Mac may go to sleep now\n", left);
    if (on) told = now;
    on = on && now < 2;
    snprintf(me, sizeof me, "%d", getpid());
    if (runs && waitpid(runs, NULL, WNOHANG)) runs = 0;
    if (on && !runs && posix_spawn(&runs, argv[0], NULL, NULL, argv, environ)) runs = 0, printf("this Mac may go to sleep, since caffeinate didn't start\n");
    if (!on && runs) kill(runs, SIGTERM), waitpid(runs, NULL, 0), runs = 0;
}
