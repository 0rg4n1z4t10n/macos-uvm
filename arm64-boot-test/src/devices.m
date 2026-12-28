#import "base.h"
#include "../pci/pci.h"
#include "devices.h"
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <unistd.h>

#define MAX_DISKS 12

static struct { char path[PATH_MAX]; bool read_only; const char *writes; } disks[MAX_DISKS];
static int ndisks;
static char net[2][PATH_MAX];
static uint8_t mac[6];

int device_disk(const char *path, bool read_only) {
    if (ndisks == MAX_DISKS || !realpath(path, disks[ndisks].path)) return -1;
    disks[ndisks++].read_only = read_only;
    return 0;
}

int device_kept_disk(const char *path, const char *writes) {
    if (device_disk(path, false)) return -1;
    disks[ndisks - 1].writes = writes;
    return 0;
}

int device_count(void) { return ndisks; }

/* The shell ends the switch when this process is gone, however it ended. */
static int start_switch(const char *dir) {
    int alive[2];
    if (pipe(alive)) return -1;
    fcntl(alive[0], F_SETFD, FD_CLOEXEC);
    fcntl(alive[1], F_SETFD, FD_CLOEXEC);
    char at[PATH_MAX + 16], log[PATH_MAX];
    snprintf(at, sizeof at, "unixgram://%s", net[0]);
    snprintf(log, sizeof log, "%s/net.log", dir);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, alive[0], 0);
    posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    posix_spawn_file_actions_adddup2(&fa, 1, 2);
    char *argv[] = {"sh", "-c", "\"$0\" -listen-vfkit \"$1\" -ssh-port -1 < /dev/null & read gone; kill $!",
                    (char *)beside(@"gvproxy").fileSystemRepresentation, at, NULL};
    extern char **environ;
    pid_t pid;
    unlink(net[0]);
    int bad = posix_spawn(&pid, "/bin/sh", &fa, NULL, argv, environ);
    close(alive[0]);
    return bad;
}

int device_network(const char *dir, uint64_t machine_id) {
    snprintf(net[0], sizeof net[0], "%s/net.sock", dir);
    snprintf(net[1], sizeof net[1], "%s/card.sock", dir);
    mac[0] = 0x52;
    for (int i = 1; i < 6; i++) mac[i] = (uint8_t)(machine_id >> 8 * i);
    return start_switch(dir);
}

int devices_add(void) {
    for (int i = 0; i < ndisks; i++)
        if (disks[i].writes ? pci_add_kept_disk(disks[i].path, disks[i].writes) : pci_add_disk(disks[i].path, disks[i].read_only)) return -1;
    return net[0][0] ? pci_add_net_at(net[0], net[1], mac) : 0;
}
