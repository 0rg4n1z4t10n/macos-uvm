/* Mounts the VM's extra disks (layers, data) under /Volumes by name, without
 * diskarbitrationd: every HFS+ and APFS volume that isn't in the boot disk's
 * container. Ends when no new disk has appeared for a while. */
#define _DARWIN_C_SOURCE
#include "uvm.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define LIST "/private/var/run/uvm-disks.txt"
#define LOG "/private/var/run/uvm-disks.log"
#define TRIES 20
#define MAX_DISKS 128
#define QUIET_MS 5000
#define DKIOCISWRITABLE _IOR('d', 29, uint32_t)

extern char **environ;

static struct seen {
	char name[16];
	int tries;
} seen[MAX_DISKS];
static int nseen;

static void say(const char *fmt, ...)
{
	char line[512];
	va_list ap;
	int n = snprintf(line, sizeof line, "%.3f ", (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9);
	va_start(ap, fmt);
	vsnprintf(line + n, sizeof line - (size_t)n, fmt, ap);
	va_end(ap);
	fprintf(stderr, "disks: %s\n", line);
	int fd = open(LOG, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
	if (fd >= 0) {
		dprintf(fd, "%s\n", line);
		close(fd);
	}
}

static uint32_t be32(const uint8_t *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static uint16_t be16(const uint8_t *p)
{
	return (uint16_t)(p[0] << 8 | p[1]);
}

/* A volume's name becomes a folder in /Volumes. */
static bool clean_name(char *name)
{
	for (char *p = name; *p; p++)
		if (*p == '/' || iscntrl((unsigned char)*p))
			*p = '_';
	return *name && *name != '.';
}

/* The catalog's first leaf record belongs to the root folder, whose name is the
 * volume's. Only plain ASCII names are taken from here. */
static bool hfs_name(int fd, const uint8_t *vh, char *name, size_t size)
{
	uint8_t sector[4096], *node = NULL;
	off_t catalog = (off_t)be32(vh + 288) * be32(vh + 40);
	bool ok = false;
	if (pread(fd, sector, sizeof sector, catalog) != sizeof sector)
		return false;
	uint32_t leaf = be32(sector + 14 + 10), node_size = be16(sector + 14 + 18);
	if (node_size < 512 || node_size > 32768 || node_size % 512 || !(node = malloc(32768)))
		return false;
	size_t want = node_size < 4096 ? 4096 : node_size;
	off_t at = catalog + (off_t)leaf * node_size, skip = at % 4096;
	if (pread(fd, node, want, at - skip) == (ssize_t)want && (size_t)skip + 512 <= want) {
		const uint8_t *key = node + skip + 14;
		uint16_t len = be16(key + 6);
		if (be32(key + 2) == 1 && len && len < size && 22 + 2 * (size_t)len <= 512) {
			ok = true;
			for (uint16_t i = 0; i < len; i++) {
				uint16_t c = be16(key + 8 + 2 * i);
				ok &= c < 128;
				name[i] = (char)c;
			}
			name[len] = 0;
		}
	}
	free(node);
	return ok && clean_name(name);
}

static bool mounted_name(const char *path, char *name, size_t size)
{
	struct attrlist want = {.bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_NAME};
	struct {
		uint32_t length;
		attrreference_t name;
		char text[1024];
	} __attribute__((packed)) got;
	if (getattrlist(path, &want, &got, sizeof got, 0) < 0)
		return false;
	snprintf(name, size, "%s", (char *)&got.name + got.name.attr_dataoffset);
	return clean_name(name);
}

static bool run(const char *program, const char *disk, const char *path)
{
	posix_spawn_file_actions_t files;
	int status = -1;
	pid_t pid;
	char *argv[] = {(char *)program, (char *)disk, (char *)path, NULL};
	posix_spawn_file_actions_init(&files);
	posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0);
	int err = posix_spawn(&pid, program, &files, NULL, argv, environ);
	posix_spawn_file_actions_destroy(&files);
	if (err)
		return false;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return status == 0;
}

/* What /sbin/mount_hfs does in the end, but first that waits about 5 s for a service of launchd's. */
static bool mount_hfs(const char *dev, const char *path, int flags)
{
	struct {
		const char *device;
		uid_t uid;
		gid_t gid;
		mode_t mask;
		uint32_t encoding;
		struct timezone zone;
		int flags, journal_buffer, journal_flags, journal_disable;
	} args = {.device = dev, .mask = 0755};
	return mount("hfs", path, flags, &args) == 0;
}

/* macOS mounts an HFS+ volume that wasn't unmounted, as when its VM was stopped hard, only after a check, or to read. */
static bool mount_unclean(const char *raw, const char *dev, const char *path)
{
	bool checked = run("/sbin/fsck_hfs", "-p", raw), writable = checked && mount_hfs(dev, path, 0);
	say("%s wasn't unmounted: %s", dev, writable ? "checked" : checked ? "read-only" : "the check failed, read-only");
	return writable || mount_hfs(dev, path, MNT_RDONLY);
}

static void record(const char *disk, const char *path)
{
	double at = (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
	char line[512];
	int n = snprintf(line, sizeof line, "%s %s %.3f\n", disk, path, at);
	int fd = open(LIST, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
	if (fd >= 0) {
		(void)!write(fd, line, (size_t)n);
		close(fd);
	}
	say("%s on %s", disk, path);
}

/* False if DISK should be tried again: a disk that has just come up can't always be read yet. */
static bool mount_disk(const char *disk)
{
	char raw[32], dev[32], name[256], path[320];
	uint8_t head[4096];
	snprintf(raw, sizeof raw, "/dev/r%s", disk);
	snprintf(dev, sizeof dev, "/dev/%s", disk);
	uint32_t writable = 1;
	int fd = open(raw, O_RDONLY | O_CLOEXEC);
	bool readable = fd >= 0 && pread(fd, head, sizeof head, 0) == sizeof head;
	bool hfs = readable && (!memcmp(head + 1024, "H+", 2) || !memcmp(head + 1024, "HX", 2));
	bool container = readable && !memcmp(head + 32, "NXSB", 4);
	bool fat = readable && head[510] == 0x55 && head[511] == 0xaa;
	bool named = hfs && hfs_name(fd, head + 1024, name, sizeof name);
	if (!readable) {
		say("can't read %s: %s", raw, strerror(errno));
		if (fd >= 0)
			close(fd);
		return false;
	}
	ioctl(fd, DKIOCISWRITABLE, &writable);
	close(fd);
	if (container || fat)
		return true;
	const char *program = hfs ? "/sbin/mount_hfs" : "/sbin/mount_apfs";
	if (!named) {
		snprintf(path, sizeof path, "/Volumes/.%s", disk);
		mkdir(path, 0755);
		named = run(program, dev, path) && mounted_name(path, name, sizeof name);
		unmount(path, MNT_FORCE);
		rmdir(path);
		if (!named) {
			say("can't mount %s", disk);
			return !hfs;
		}
	}
	snprintf(path, sizeof path, "/Volumes/%s", name);
	for (int i = 1; mkdir(path, 0755) < 0 && errno == EEXIST && i < 100; i++)
		snprintf(path, sizeof path, "/Volumes/%s %d", name, i);
	if ((hfs && (mount_hfs(dev, path, writable ? 0 : MNT_RDONLY) || mount_unclean(raw, dev, path))) || run(program, dev, path)) {
		const char *place = hfs ? layer_place(path) : NULL;
		if (place && unmount(path, MNT_FORCE))
			say("can't move %s to %s: %s", disk, place, strerror(errno));
		else if (place) {
			if (mount_hfs(dev, place, MNT_RDONLY)) {
				rmdir(path);
				snprintf(path, sizeof path, "%s", place);
			} else {
				say("can't mount %s on %s: %s", disk, place, strerror(errno));
				mount_hfs(dev, path, MNT_RDONLY);
			}
		}
		layer_found(path);
		record(disk, path);
		return true;
	}
	rmdir(path);
	say("can't mount %s on %s", disk, path);
	return false;
}

static struct seen *look_up(const char *disk)
{
	for (int i = 0; i < nseen; i++)
		if (!strcmp(seen[i].name, disk))
			return &seen[i];
	if (nseen == MAX_DISKS || strlen(disk) >= sizeof seen[0].name)
		return NULL;
	strcpy(seen[nseen].name, disk);
	return &seen[nseen++];
}

int disks_main(int argc, char **argv)
{
	struct statfs root;
	struct stat root_folder, node;
	int boot = -1;
	(void)argc;
	(void)argv;
	if (stat("/", &root_folder) < 0)
		root_folder.st_dev = 0;
	if (statfs("/", &root) == 0)
		sscanf(root.f_mntfromname, "/dev/disk%d", &boot);
	for (int quiet = 0, nap = 2; quiet < QUIET_MS; quiet += nap) {
		DIR *d = opendir("/dev");
		for (struct dirent *e; d && (e = readdir(d));) {
			int disk, slice, end = 0;
			char path[32];
			struct seen *new;
			if (sscanf(e->d_name, "disk%ds%d%n", &disk, &slice, &end) != 2 || e->d_name[end] ||
			    disk == boot || !(new = look_up(e->d_name)) || new->tries >= TRIES)
				continue;
			/* An HFS+ root is mounted from "root_device", not from /dev/diskN. */
			snprintf(path, sizeof path, "/dev/%s", e->d_name);
			if ((stat(path, &node) == 0 && node.st_rdev == root_folder.st_dev) || mount_disk(e->d_name))
				new->tries = TRIES;
			else
				new->tries++;
			quiet = 0;
			if (new->tries == 1 || new->tries == TRIES)
				nap = 2;
		}
		if (d)
			closedir(d);
		usleep((useconds_t)nap * 1000);
		nap = nap < 100 ? nap * 2 : 100;
	}
	return 0;
}
