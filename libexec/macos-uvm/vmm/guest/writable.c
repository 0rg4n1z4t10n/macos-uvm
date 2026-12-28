/* uvm-init writable FOLDER...: makes each folder if it isn't there, and sees to it that files can be made in it.
 *
 * The Data volume is in memory, and some folders of the system disk lead into it (/opt -> System/Volumes/Data/opt): what is written
 * there would be gone at the next start. Such a link, where nothing is behind it yet, gives way to a folder on the system disk.
 *
 * The system disk is mounted read-only, since nearly no VM writes to it, and a start is quicker so. A VM's disk is its own, though,
 * with free space on it (hostfs.c): so the first folder that needs it makes the disk writable, and it stays so until the VM ends.
 * Where that can't be, as on a layer that several VMs share, a small volume in memory goes over the folder, through which what is
 * already there still shows. */
#include "uvm.h"

#include <errno.h>
#include <fcntl.h>
#include <dirent.h>
#include <limits.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

/* HFS+'s arguments to mount(2) that change nothing but the flags, as mount_hfs(8) has them for "mount -u" */
static bool update(const char *device, const char *place)
{
	enum { AS_IT_IS = -1 };
	struct {
		const char *device;
		uid_t uid;
		gid_t gid;
		mode_t mask;
		uint32_t encoding;
		struct timezone zone;
		int flags, journal_buffer, journal_flags, journal_disable;
	} args = {.device = device, .uid = (uid_t)AS_IT_IS, .gid = (gid_t)AS_IT_IS, .mask = (mode_t)AS_IT_IS, .encoding = (uint32_t)AS_IT_IS, .flags = AS_IT_IS};

	return mount("hfs", place, MNT_UPDATE | MNT_NOATIME, &args) == 0;
}

/* The bit that HFS+ takes away while a volume is in use, in the volume's header. With a journal that is no reason for a check. */
static bool in_use(const char *raw)
{
	enum { HEADER = 1024, UNMOUNTED = 1 << 8, JOURNALED = 1 << 13 };
	uint8_t block[4096] = {0};
	int fd = open(raw, O_RDONLY | O_CLOEXEC);
	bool read_it = fd >= 0 && pread(fd, block, sizeof block, 0) == sizeof block;

	if (fd >= 0)
		close(fd);
	return read_it && block[HEADER] == 'H' && !((block[HEADER + 6] << 8 | block[HEADER + 7]) & (UNMOUNTED | JOURNALED));
}

static bool check(const char *raw)
{
	posix_spawn_file_actions_t files;
	const char *argv[] = {"/sbin/fsck_hfs", "-fy", raw, NULL};
	int status;
	pid_t pid;

	posix_spawn_file_actions_init(&files);
	posix_spawn_file_actions_addopen(&files, 1, CHECK_LOG, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	posix_spawn_file_actions_adddup2(&files, 1, 2);
	int e = posix_spawn(&pid, argv[0], &files, NULL, (char **)(uintptr_t)argv, environ);
	posix_spawn_file_actions_destroy(&files);
	if (e)
		return false;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	/* Its status also tells that it changed a volume that is mounted. */
	return !in_use(raw);
}

/* The kernel calls the disk that it started from "root_device". */
static const char *device_of(const char *place)
{
	struct stat st;

	return stat(place, &st) ? NULL : devname(st.st_dev, S_IFBLK);
}

/* The first of its blocks on the disk, in blocks of BLOCK bytes, for a file whose SIZE bytes lie in one piece; 0 if there's no such place. */
static int lay_out(const char *path, off_t size, uint32_t block)
{
	fstore_t whole = {.fst_flags = F_ALLOCATECONTIG | F_ALLOCATEALL, .fst_posmode = F_PEOFPOSMODE, .fst_length = size};
	struct log2phys at = {0};
	int fd = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0400);

	if (fd < 0)
		return 0;
	/* F_SETSIZE doesn't fill the file with zeros. */
	bool ok = fcntl(fd, F_PREALLOCATE, &whole) == 0 && fcntl(fd, F_SETSIZE, &size) == 0 && fsync(fd) == 0 && fcntl(fd, F_LOG2PHYS, &at) == 0;
	close(fd);
	chflags(path, UF_HIDDEN);
	return ok ? (int)(at.l2p_devoffset / block) : 0;
}

/* From the first write on, the volume has a journal, as macOS's own disks do ("diskutil enableJournal" asks the kernel the same). If the VM
 * is stopped hard, the kernel completes or drops what was under way when it mounts the volume again. A volume that nobody writes to
 * does without one, whose opening would take time at each start. */
static void keep_journal(const struct statfs *fs)
{
	enum { ENABLE_JOURNALING = 0x082969, JOURNAL = 8 << 20 };
	int info, journal, here = open(".", O_RDONLY | O_CLOEXEC);
	struct vfsconf hfs;

	if ((fs->f_flags & MNT_JOURNALED) || getvfsbyname("hfs", &hfs) || chdir(fs->f_mntonname))
		goto out;
	if ((info = lay_out(".journal_info_block", fs->f_bsize, fs->f_bsize)) != 0 && (journal = lay_out(".journal", JOURNAL, fs->f_bsize)) != 0) {
		int name[] = {CTL_VFS, hfs.vfc_typenum, ENABLE_JOURNALING, info, journal, JOURNAL};

		if (sysctl(name, sizeof name / sizeof *name, NULL, NULL, NULL, 0) == 0)
			goto out;
	}
	fprintf(stderr, "%s has no journal: %s\n", fs->f_mntonname, strerror(errno));
out:
	if (here >= 0) {
		(void)!fchdir(here);
		close(here);
	}
}

static bool make_writable(const struct statfs *fs)
{
	const char *name;
	char device[64], raw[64];

	if (strcmp(fs->f_fstypename, "hfs") || (name = device_of(fs->f_mntonname)) == NULL)
		return false;
	snprintf(device, sizeof device, "/dev/%s", name);
	snprintf(raw, sizeof raw, "/dev/r%s", name);
	if ((in_use(raw) && !check(raw)) || !update(device, fs->f_mntonname))
		return false;
	keep_journal(fs);
	return true;
}

bool system_disk_check(void)
{
	const char *name = device_of("/");
	char raw[64];

	snprintf(raw, sizeof raw, "/dev/r%s", name ? name : "");
	return !name || !in_use(raw) || check(raw);
}

/* Through a volume mounted with MNT_UNION the names below show that it doesn't have itself. */
static bool cover(const char *path)
{
	uint64_t args[8] = {(64 << 20) / (uint64_t)getpagesize(), 100000};

	return mount("tmpfs", path, MNT_UNION, args) == 0;
}

static int make_folders(char *path)
{
	struct stat st;

	for (char *p = path + 1;; p++) {
		char was = *p;

		if (was != '/' && was != '\0')
			continue;
		*p = '\0';
		/* Over a volume of cover()'s mkdir() would hide a folder that is below it. */
		int e = stat(path, &st) == 0 ? S_ISDIR(st.st_mode) ? 0 : ENOTDIR : mkdir(path, 0755) == 0 ? 0 : errno;
		*p = was;
		if (e || was == '\0')
			return e;
	}
}

/* The deepest folder of PATH that is there */
static void deepest(const char *path, char *there, size_t size)
{
	struct stat st;

	snprintf(there, size, "%s", path);
	while (stat(there, &st) || !S_ISDIR(st.st_mode)) {
		char *slash = strrchr(there, '/');

		slash[slash == there] = '\0';
	}
}

static bool empty(const char *path)
{
	DIR *d = opendir(path);
	struct dirent *e;
	bool none = true;

	if (d == NULL)
		return errno == ENOENT;
	while (none && (e = readdir(d)) != NULL)
		none = !strcmp(e->d_name, ".") || !strcmp(e->d_name, "..");
	closedir(d);
	return none;
}

/* Whether LINK, a symbolic link, leads into a volume in memory where nothing is yet */
static bool in_memory(const char *link)
{
	char to[PATH_MAX], at[PATH_MAX], there[PATH_MAX];
	struct statfs fs;
	ssize_t n = readlink(link, to, sizeof to - 1);

	if (n <= 0)
		return false;
	to[n] = '\0';
	if (to[0] == '/')
		snprintf(at, sizeof at, "%s", to);
	else
		snprintf(at, sizeof at, "%.*s/%s", (int)(strrchr(link, '/') - link), link, to);
	deepest(at, there, sizeof there);
	return statfs(there, &fs) == 0 && !strcmp(fs.f_fstypename, "tmpfs") && empty(at);
}

/* A link of the system disk on the way to PATH that leads into memory becomes a folder of the system disk. */
static void on_the_disk(const char *path)
{
	char part[PATH_MAX];
	struct statfs root;
	struct stat st, top;

	if (stat("/", &top))
		return;
	for (const char *p = path + 1;; p++) {
		if (*p != '/' && *p != '\0')
			continue;
		snprintf(part, sizeof part, "%.*s", (int)(p - path), path);
		if (!lstat(part, &st) && S_ISLNK(st.st_mode) && st.st_dev == top.st_dev && in_memory(part) && !statfs("/", &root)
		    && (!(root.f_flags & MNT_RDONLY) || make_writable(&root)) && !unlink(part))
			mkdir(part, 0755);
		if (*p == '\0')
			return;
	}
}

int writable(const char *folder)
{
	char path[PATH_MAX], there[PATH_MAX];
	struct statfs fs;
	bool covered = false;

	if (folder[0] != '/' || strlen(folder) >= sizeof path)
		return EINVAL;
	snprintf(path, sizeof path, "%s", folder);
	on_the_disk(path);
	for (;;) {
		int e = make_folders(path);

		if (e == 0 && access(path, W_OK) == 0)
			return 0;
		e = e ? e : errno;
		deepest(path, there, sizeof there);
		if (e != EROFS || covered || statfs(there, &fs))
			return e;
		if (!(fs.f_flags & MNT_RDONLY) || !make_writable(&fs)) {
			if (!strcmp(there, "/") || !cover(there))
				return EROFS;
			covered = true;
		}
	}
}

int writable_main(int argc, char **argv)
{
	int bad = 0;

	for (int i = 1; i < argc; i++) {
		int e = writable(argv[i]);

		if (e) {
			fprintf(stderr, "%s: %s\n", argv[i], strerror(e));
			bad = 1;
		}
	}
	return bad;
}
