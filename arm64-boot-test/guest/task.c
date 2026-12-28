/* Stands in the guest for programs that Apple's launchd runs before its first service, one after the other. The original of each lies beside it, as NAME.apple.
 * The kernel's argument uvm.tasks=N says what is left out or done otherwise: 1 "mount -P 1", which finds nothing to mount here, and 2 auearlyboot, for the firmware of accessories, are left
 * out; 4 init_featureflags runs beside what comes next; 8 leaves out init_data_protection (there is no Secure Enclave), cc_fips_test (the self-test that a certificate asks for),
 * BootCacheControl (it plays back what the last start read, and nothing is left from one) and aidearlyboot (firmware of accessories, of which it finds none). Without it each runs as Apple meant it.
 * As rc.temporaryDataVolume it makes the folders of the data volume, for which recovery has a script. */
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

static char data[1 << 18];

static ssize_t whole(const char *path) {
    int fd = open(path, O_RDONLY);
    ssize_t n = fd < 0 ? -1 : read(fd, data, sizeof data);
    if (fd >= 0) close(fd);
    return n;
}

static void folder(char *path) {
    if (!mkdir(path, 0755) || errno != ENOENT) return;
    for (char *p = path; (p = strchr(p, '/')); p++) *p = 0, mkdir(path, 0755), *p = '/';
    mkdir(path, 0755);
}

static int data_volume(void) {
    static char more[][64] = {"private/tmp", "private/var/root/Library/Keychains", "private/var/root/Library/Containers", "private/var/root/Library/Preferences", "private/var/db/mds",
                              /* trustd may not make this folder from its sandbox, and that of 11.2.3 ends without it. Terminal waits for trustd. */
                              "Library/Keychains/SupplementalsAssets"};
    if (chdir("/System/Volumes/Data")) return perror("the data volume"), 1;
    umask(0);
    ssize_t n = whole("/usr/local/uvm/folders");
    if (n <= 0 || n == sizeof data || data[n - 1]) return perror("the list of folders"), 1;
    for (char *p = data; p < data + n; p += strlen(p) + 1) if (*p) folder(p);
    for (size_t i = 0; i < sizeof more / sizeof *more; i++) folder(more[i]);
    chmod(more[4], 01777), chmod(more[0], 01777);
    /* The window server runs as a user of its own and writes here what it has to say. */
    int fd = open("private/tmp/window-server", O_WRONLY | O_CREAT | O_TRUNC, 0666);
    close(fd);
    n = whole("/usr/local/uvm/preferences.plist");
    fd = open("private/var/root/Library/Preferences/.GlobalPreferences.plist", O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0 || n <= 0 || write(fd, data, (size_t)n) != n) perror("the preferences");
    close(fd);
    if ((n = whole("/usr/local/uvm/all-preferences.plist")) > 0) {
        fd = open("Library/Preferences/.GlobalPreferences.plist", O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0 || write(fd, data, (size_t)n) != n) perror("everyone's preferences");
        close(fd);
    }
    /* Until this is done the root is mounted from "root_device", which Disk Utility can't match with a disk. Nothing before the first app asks. */
    struct statfs root;
    bool writable = !statfs("/", &root) && !(root.f_flags & MNT_RDONLY);
    if (!fork()) execv("/sbin/mount", (char *[]){"mount", writable ? "-uw" : "-ur", "/", NULL}), _exit(127);
    return 0;
}

int main(int argc, char **argv) {
    static const char *const needless[] = {"init_data_protection", "cc_fips_test", "BootCacheControl", "aidearlyboot"};
    char args[1024] = "", path[1024], real[1100];
    size_t n = sizeof args - 1;
    uint32_t room = sizeof path;
    sysctlbyname("kern.bootargs", args, &n, NULL, 0);
    const char *at = strstr(args, "uvm.tasks=");
    int out = at ? atoi(at + 10) : 0;
    if (_NSGetExecutablePath(path, &room)) return 1;
    const char *name = strrchr(path, '/') ? strrchr(path, '/') + 1 : path;
    if (!strcmp(name, "rc.temporaryDataVolume")) return data_volume();
    if (out & 1 && !strcmp(name, "mount") && argc == 3 && !strcmp(argv[1], "-P") && !strcmp(argv[2], "1")) return 0;
    if (out & 2 && !strcmp(name, "auearlyboot")) return 0;
    for (int i = 0; i < 4; i++) if (out & 8 && !strcmp(name, needless[i])) return 0;
    if (out & 4 && !strcmp(name, "init_featureflags") && fork() > 0) return 0;
    strcat(strcpy(real, path), ".apple");
    execv(real, argv);
    perror(real);
    return 1;
}
