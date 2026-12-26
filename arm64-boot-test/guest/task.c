/* Stands in the guest for a program that Apple's launchd runs once before its first service, one after the other. The original lies beside it, as NAME.apple.
 * The kernel's argument uvm.tasks=N says which ones are left out: 1 "mount -P 1", which finds nothing to mount here, 2 auearlyboot, for the firmware of accessories; and with 4
 * init_featureflags runs beside what comes next. Without it each runs as Apple meant it. */
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>

int main(int argc, char **argv) {
    char args[1024] = "", path[1024], real[1100];
    size_t n = sizeof args - 1;
    uint32_t room = sizeof path;
    sysctlbyname("kern.bootargs", args, &n, NULL, 0);
    const char *at = strstr(args, "uvm.tasks=");
    int out = at ? atoi(at + 10) : 0;
    if (_NSGetExecutablePath(path, &room)) return 1;
    const char *name = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
    if (out & 1 && !strcmp(name, "mount") && argc == 3 && !strcmp(argv[1], "-P") && !strcmp(argv[2], "1")) return 0;
    if (out & 2 && !strcmp(name, "auearlyboot")) return 0;
    if (out & 4 && !strcmp(name, "init_featureflags") && fork() > 0) return 0;
    snprintf(real, sizeof real, "%s.apple", path);
    execv(real, argv);
    perror(real);
    return 1;
}
