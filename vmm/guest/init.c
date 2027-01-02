/* Process 1 in place of launchd, or on Intel its only child (pid1.c).
 *
 * It makes the writable Data volume (RAM), starts the base's services and
 * restarts any that end, and reaps orphans. Boot arguments:
 *   uvm.net=0        no network and no name lookups
 *   uvm.disks=0      don't mount extra disks (disks.c)
 *   uvm.layers=N     commands wait until N extra disks are mounted (layers.c)
 *   uvm.shell=1      also run the serial console shell (shell.sh)
 *   uvm.hostname=X   the host name (default uvm)
 *   uvm.data=N       size limit of the Data volume in MB (default 1024)
 *   uvm.look=1       (dns.c) a name lookup right after the start, so that the first real one is quicker
 *   uvm.later=MS     network, names and disks start MS milliseconds after the agent
 *   uvm.fork=0       start the services as programs of their own, not as copies of this one
 *   uvm.warm=0       (pid1.c) no reading ahead of what the next programs need; other values: README.md
 *   uvm.clock=MS     the time at the VM's start, in milliseconds since 1970, for a kernel that didn't wait for its clock
 *   uvm.line=DEVICE  the agent has no vsock and serves this device, or "disk" (agent_line.c)
 *   uvm.aslr=0       commands, and what they start, get the same addresses each time (weakens a protection)
 *   uvm.launchd=1    hand process 1 over to Apple's launchd as soon as our services run
 *   uvm.etc=copy     copy all of /etc instead of linking to the read-only template
 * SIGUSR1 to process 1 hands it over to Apple's launchd (sbin/launchd.apple).
 *
 * Times are nanoseconds of kernel uptime, so they don't depend on how fast the
 * console is. They end up in /var/run/uvm-init.txt. */
#define _DARWIN_C_SOURCE
#include "uvm.h"

#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define SELF "/usr/local/uvm/uvm-init"
#define NET_SELF "/usr/local/uvm/uvm-net"
#define DATA "/System/Volumes/Data"
#define TEMPLATE "/System/Library/Templates/Data"
#define LAUNCHD "/sbin/launchd.apple"
#define AS_RECOVERY "/private/var/run/uvm-as-recovery"
#define READY_PORT "7071"
#define GATE_FD "9"
#if UVM_OLD
/* Up to macOS 10.14 the writable folders are in the system volume itself. */
static const char *data_at = DATA;
#else
#define data_at DATA
#endif
#define AGENT_SOCKET "/private/var/run/uvm-agent.sock"

int reboot(int);
#define RB_HALT 0x08

static char bootargs[1024];
static char marks[2048];
static size_t marks_len;
static volatile sig_atomic_t want_launchd, want_halt;

static uint64_t now_ns(void)
{
	return uptime_ns();
}

static void mark_at(const char *name, uint64_t us)
{
	int n = snprintf(marks + marks_len, sizeof marks - marks_len, "%s %llu.%06llu\n", name,
	    us / 1000000, us % 1000000);
	if (n > 0 && marks_len + (size_t)n < sizeof marks)
		marks_len += (size_t)n;
}

static void mark(const char *name)
{
	mark_at(name, now_ns() / 1000);
}

/* When process PID was made. For process 1 that is when the kernel turned to starting it. */
static void mark_process(const char *name, pid_t pid)
{
	int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
	struct kinfo_proc info;
	struct timeval now;
	size_t size = sizeof info;
	if (sysctl(mib, 4, &info, &size, NULL, 0) || !size || gettimeofday(&now, NULL))
		return;
	struct timeval made = info.kp_proc.p_starttime;
	mark_at(name, now_ns() / 1000 - (uint64_t)((now.tv_sec - made.tv_sec) * 1000000LL + now.tv_usec - made.tv_usec));
}

/* The console is opened for each message: a session leader that had it as its
 * terminal revokes everyone's descriptors when it exits. Without O_NONBLOCK a
 * stopped console (^S) would stop process 1. */
static void say(const char *fmt, ...)
{
	char line[512];
	va_list ap;
	va_start(ap, fmt);
	int n = vsnprintf(line, sizeof line, fmt, ap);
	va_end(ap);
	int fd = open("/dev/console", O_WRONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return;
	if (n > 0)
		(void)!write(fd, line, (size_t)n < sizeof line ? (size_t)n : sizeof line - 1);
	close(fd);
}

static const char *bootarg(const char *name, char *out, size_t size)
{
	size_t len = strlen(name);
	for (const char *p = bootargs; *p; p += strcspn(p, " ")) {
		p += strspn(p, " ");
		if (!strncmp(p, name, len) && p[len] == '=') {
			p += len + 1;
			snprintf(out, size, "%.*s", (int)strcspn(p, " "), p);
			return out;
		}
	}
	return NULL;
}

static bool on(const char *name, bool otherwise)
{
	char v[16];
	return bootarg(name, v, sizeof v) ? atoi(v) != 0 : otherwise;
}

/* While it is open, the services load but don't go on (main.c). */
static int gate = -1, gate_end = -1;
static char gate_env[] = "UVM_GATE=" GATE_FD;

static char *own_args;
static size_t own_args_size;

/* Our own services go on from this process in place of a new program: dyld would need 0.1 s and more for each.
 * ps shows their names, as they are written over process 1's arguments. */
static pid_t branch(int (*run)(int, char **), char *const argv[], char *const env[])
{
	pid_t pid = fork();
	if (pid)
		return pid;
	setsid();
	for (int sig = 1; sig < NSIG; sig++)
		signal(sig, SIG_DFL);
	sigset_t none;
	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	/* Without O_NONBLOCK this waits for somebody at the other end, and macOS 12, 13.0 and 15 believe that nobody is there. */
	int fd = open("/dev/console", O_RDWR | O_NOCTTY | O_NONBLOCK);
	for (int i = 0; fd >= 0 && i < 3; i++)
		dup2(fd, i);
	int argc = 0;
	size_t used = 0;
	for (; argv[argc]; argc++)
		if (argc && used < own_args_size)
			used += (size_t)snprintf(own_args + used, own_args_size - used, "%s%s", used ? " " : "", argv[argc]);
	if (gate >= 0) {
		char c;
		close(gate_end);
		while (read(gate, &c, 1) < 0 && errno == EINTR)
			;
	}
	for (int i = 3, n = getdtablesize(); i < (n < 64 ? n : 64); i++)
		if (run != dns_main || i != dns_listener)
			close(i);
	environ = (char **)env;
	if (!run) {
		execve(argv[0], argv, env);
		_exit(127);
	}
	exit(run(argc - 1, (char **)argv + 1));
}

static pid_t spawn(int (*run)(int, char **), char *const argv[])
{
	char *env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/var/root", "USER=root",
	    "LOGNAME=root", "SHELL=/bin/bash", "TERM=vt100", gate >= 0 ? gate_env : NULL, NULL};
	/* Older ones' posix_spawn can't make a session. */
	if (UVM_OLD || (run && on("uvm.fork", true)))
		return branch(run, argv, env);
	posix_spawnattr_t attr;
	posix_spawn_file_actions_t files;
	sigset_t none, all;
	pid_t pid = -1;
	sigemptyset(&none);
	sigfillset(&all);
	posix_spawnattr_init(&attr);
	posix_spawnattr_setsigmask(&attr, &none);
	posix_spawnattr_setsigdefault(&attr, &all);
	posix_spawnattr_setflags(&attr,
	    POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSID);
	posix_spawn_file_actions_init(&files);
	posix_spawn_file_actions_addopen(&files, 0, "/dev/console", O_RDWR | O_NOCTTY, 0);
	posix_spawn_file_actions_adddup2(&files, 0, 1);
	posix_spawn_file_actions_adddup2(&files, 0, 2);
	if (gate >= 0)
		posix_spawn_file_actions_adddup2(&files, gate, atoi(GATE_FD));
	int err = posix_spawn(&pid, argv[0], &files, &attr, argv, env);
	posix_spawn_file_actions_destroy(&files);
	posix_spawnattr_destroy(&attr);
	if (err) {
		say("UVM-PID1 can't start %s: %s\n", argv[0], strerror(err));
		return -1;
	}
	return pid;
}

static bool copy_file(const char *from, const char *to, mode_t mode)
{
	char buf[65536];
	int in = open(from, O_RDONLY), out = -1;
	ssize_t n = -1;
	if (in >= 0 && (out = open(to, O_WRONLY | O_CREAT | O_EXCL, 0600)) >= 0) {
		while ((n = read(in, buf, sizeof buf)) > 0)
			if (write(out, buf, (size_t)n) != n) {
				n = -1;
				break;
			}
		fchmod(out, mode & 07777);
	}
	if (in >= 0)
		close(in);
	if (out >= 0)
		close(out);
	return n == 0;
}

static void copy_tree(const char *from, const char *to)
{
	struct stat st;
	if (lstat(from, &st) < 0)
		return;
	if (S_ISLNK(st.st_mode)) {
		char target[1024];
		ssize_t n = readlink(from, target, sizeof target - 1);
		if (n > 0) {
			target[n] = 0;
			symlink(target, to);
		}
	} else if (S_ISREG(st.st_mode)) {
		copy_file(from, to, st.st_mode);
	} else if (S_ISDIR(st.st_mode)) {
		mkdir(to, 0755);
		DIR *d = opendir(from);
		for (struct dirent *e; d && (e = readdir(d));) {
			char a[1024], b[1024];
			if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
				continue;
			snprintf(a, sizeof a, "%s/%s", from, e->d_name);
			snprintf(b, sizeof b, "%s/%s", to, e->d_name);
			copy_tree(a, b);
		}
		if (d)
			closedir(d);
		chmod(to, st.st_mode & 07777);
	}
}

/* A folder of its own, where files can be added, with links to the template's files. */
static void link_folder(const char *from, const char *to)
{
	mkdir(to, 0755);
	DIR *d = opendir(from);
	for (struct dirent *e; d && (e = readdir(d));) {
		char a[1024], b[1024];
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
			continue;
		snprintf(a, sizeof a, "%s/%s", from, e->d_name);
		snprintf(b, sizeof b, "%s/%s", to, e->d_name);
		if (e->d_type == DT_LNK)
			copy_tree(a, b);
		else
			symlink(a, b);
	}
	if (d)
		closedir(d);
}

static void link_etc(void)
{
	static const char *const own[] = {"passwd", "master.passwd", "group", "hosts", "shells"};
	mkdir(DATA "/private/etc", 0755);
	DIR *d = opendir(TEMPLATE "/private/etc");
	for (struct dirent *e; d && (e = readdir(d));) {
		char a[1024], b[1024];
		/* A relative link would lead into the template. */
		bool copy = e->d_type == DT_LNK;
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
			continue;
		for (size_t i = 0; i < sizeof own / sizeof *own; i++)
			copy |= !strcmp(e->d_name, own[i]);
		snprintf(a, sizeof a, TEMPLATE "/private/etc/%s", e->d_name);
		snprintf(b, sizeof b, DATA "/private/etc/%s", e->d_name);
		if (copy)
			copy_tree(a, b);
		else if (!strcmp(e->d_name, "ssh"))
			link_folder(a, b);
		else
			symlink(a, b);
	}
	if (d)
		closedir(d);
}

/* What mount_tmpfs(8) passes to mount(2). */
static bool mount_tmpfs(const char *path, uint64_t bytes, uint64_t nodes)
{
	uint64_t args[8] = {bytes / (uint64_t)getpagesize(), nodes};
	if (mount("tmpfs", path, 0, args) == 0)
		return true;
	say("UVM-PID1 no RAM volume on %s: %s\n", path, strerror(errno));
	return false;
}

#ifdef __arm64__
/* macOS 14.6.1 (not 14.0) notes the start disk and Preboot in every program that may not
 * ask coreservicesd, and ends the program if both are one disk. On a Mac Preboot is a
 * volume of its own. macOS 15 leaves this out in recovery. */
static void mount_preboot(void)
{
	static const char path[] = "/System/Volumes/Preboot";
	char release[16] = "";
	size_t n = sizeof release - 1;
	uint64_t args[8] = {16, 16};
	struct stat root, st;

	sysctlbyname("kern.osrelease", release, &n, NULL, 0);
	if (atoi(release) == 23 && !stat("/", &root) && !stat(path, &st) && root.st_dev == st.st_dev
	    && mount("tmpfs", path, MNT_DONTBROWSE, args))
		say("UVM-PID1 Preboot isn't a volume of its own: %s\n", strerror(errno));
}
#endif

/* "mount -u" for the system disk, as mount_hfs(8) does it, with nothing but the flags changed */
static bool remount_root(int flags)
{
	enum { AS_IT_IS = -1 };
	char device[64];
	struct {
		const char *device;
		uid_t uid;
		gid_t gid;
		mode_t mask;
		uint32_t encoding;
		struct timezone zone;
		int flags, journal_buffer, journal_flags, journal_disable;
	} args = {.device = device, .uid = (uid_t)AS_IT_IS, .gid = (gid_t)AS_IT_IS, .mask = (mode_t)AS_IT_IS, .encoding = (uint32_t)AS_IT_IS, .flags = AS_IT_IS};

#if UVM_OLD /* what mount -uw / passes on the old releases */
	args.device = NULL;
	args.zone = (struct timezone){-1, -1};
	args.flags = 0;
	(void)device;
#else
	struct stat st;
	const char *name = stat("/", &st) ? NULL : devname(st.st_dev, S_IFBLK);
	snprintf(device, sizeof device, "/dev/%s", name ? name : "");
#endif
	return mount("hfs", "/", MNT_UPDATE | MNT_NOATIME | flags, &args) == 0;
}

#if UVM_OLD
/* The VM's disk has to be a copy of its own. */
static bool root_writable(void)
{
	if (remount_root(0))
		return true;
	say("UVM-PID1 the system volume stays read-only: %s\n", strerror(errno));
	return false;
}
#endif

#ifdef __arm64__
/*
 * Recovery's /private is a link into the data volume. Where that is only a
 * folder, paths come out with it in front, and the sandbox of the program that
 * keeps apps' containers knows /private/var alone.
 */
static void private_folder(void)
{
	if (unlink("/private"))
		return;
	if (rename(DATA "/private", "/private"))
		mkdir("/private", 0755);
	symlink("/private", DATA "/private");
}

/*
 * With uvm.folders=1, and a system disk that takes writes: /private, /Library and
 * /Users are folders of their own, and the data volume links to them. In a full
 * macOS these places' own names never have the data volume in front, and the
 * sandbox rules of its programs count on that.
 */
static void real_folders(void)
{
	static const char *const names[] = {"private", "Library", "Users"};
	char v[8], at[32], data[64];
	if (!bootarg("uvm.folders", v, sizeof v) || *v != '1' || !remount_root(0))
		return;
	for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
		snprintf(at, sizeof at, "/%s", names[i]);
		snprintf(data, sizeof data, DATA "/%s", names[i]);
		if (unlink(at) || mkdir(at, 0755) || !mount_tmpfs(at, 1024ULL << 20, 1000000))
			say("UVM-PID1 %s stays a link: %s\n", at, strerror(errno));
		else
			symlink(at, data);
	}
}
#endif

static int run_script(const char *path)
{
	char *argv[] = {"/bin/sh", (char *)path, NULL};
	posix_spawnattr_t attr;
	sigset_t none;
	pid_t pid;
	int status = -1;
	sigemptyset(&none);
	posix_spawnattr_init(&attr);
	posix_spawnattr_setsigmask(&attr, &none);
	posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGMASK);
	if (access(path, R_OK) || posix_spawn(&pid, argv[0], NULL, &attr, argv, environ))
		return -1;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

/*
 * uvm.system=1 puts another macOS's system volume in the place of the disk that
 * the kernel started from, before launchd starts. Apple's own first process does
 * the same with pivot_root, which the kernel allows to process 1 alone. A script
 * on the first disk mounts the volume, a second one gets its folders ready.
 */
#define OTHER "/System/Volumes/FieldService"
#define FIRST "System/Volumes/FieldService"
#define SCRIPTS "/usr/local/uvm/system"
static const char *launchd = LAUNCHD;
static bool other;

static void other_system(void)
{
	int r = run_script(SCRIPTS "/mount.sh");
	if (r) {
		say("UVM-PID1 no other system: %d\n", r);
		return;
	}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	if (syscall(537, OTHER, FIRST)) {
#pragma clang diagnostic pop
		say("UVM-PID1 pivot_root: %s\n", strerror(errno));
		return;
	}
	chdir("/");
	launchd = "/sbin/launchd";
	other = true;
	mark("other");
}

static void other_folders(void)
{
	int one = 1, r = run_script("/" FIRST SCRIPTS "/folders.sh");
	if (r)
		say("UVM-PID1 the other system's folders: %d\n", r);
	if (sysctlbyname("vm.shared_region_pivot", NULL, NULL, &one, sizeof one))
		say("UVM-PID1 the other system's libraries: %s\n", strerror(errno));
	mark("folders");
}

static void mount_data(void)
{
	char v[16];
	unsigned long long mb = bootarg("uvm.data", v, sizeof v) ? strtoull(v, NULL, 10) : 0;
#if UVM_OLD
	struct stat private;
	if (lstat("/private", &private) == 0 && !S_ISLNK(private.st_mode))
		data_at = "";
	if (!*data_at || !mount_tmpfs(DATA, (mb ? mb : 1024) << 20, 1000000)) {
		root_writable();
		mark("writable");
		return;
	}
	mount_tmpfs("/Volumes", 32 << 20, 1000);
#elif defined(__arm64__)
	if (mount_tmpfs(DATA, (mb ? mb : 1024) << 20, 1000000))
		mount_tmpfs("/Volumes", 32 << 20, 1000);
	else if (remount_root(0)) { /* recovery's kernel of macOS 11 has no volumes in memory */
		say("UVM-PID1 the system disk takes what the VM writes\n");
		private_folder();
	}
	real_folders();
	mount_preboot();
#else
	mount_tmpfs(DATA, (mb ? mb : 1024) << 20, 1000000);
	mount_tmpfs("/Volumes", 32 << 20, 1000);
#endif
	mark("mounted");
}

static void fill_data(void)
{
	static const struct {
		const char *path;
		mode_t mode;
	} dirs[] = {
		{"private", 0755}, {"private/tmp", 01777}, {"private/var", 0755},
		{"private/var/tmp", 01777}, {"private/var/run", 0775}, {"private/var/db", 0755},
		{"private/var/log", 0755}, {"private/var/root", 0750}, {"private/var/folders", 0755},
		{"private/var/empty", 0755}, {"private/var/db/mds", 01777}, {"private/var/select", 0755}, {"Users", 0755},
		{"Users/Shared", 01777}, {"Library", 0755}, {"Applications", 0755}, {"usr", 0755},
		{"usr/local", 0755}, {"opt", 0755},
	};
	char v[16];
	for (size_t i = 0; i < sizeof dirs / sizeof *dirs; i++) {
		char p[256];
		snprintf(p, sizeof p, "%s/%s", data_at, dirs[i].path);
		mkdir(p, dirs[i].mode);
		if (dirs[i].mode & 01022)
			chmod(p, dirs[i].mode);
	}
	if (!*data_at) {
		mark("data");
		return;
	}
	if (bootarg("uvm.etc", v, sizeof v) && !strcmp(v, "copy"))
		copy_tree(TEMPLATE "/private/etc", DATA "/private/etc");
	else
		link_etc();
	copy_tree(TEMPLATE "/private/var/select", DATA "/private/var/select");
	mark("data");
}

static struct service {
	int (*run)(int, char **);
	char *argv[14];
	bool enabled, once;
	pid_t pid;
	uint64_t started, wait_until;
	unsigned fast_ends;
} services[] = {
	{agent_main, {SELF, "agent", "--ready", READY_PORT, "--take-over", AGENT_SOCKET}, .enabled = true},
	{dns_main, {SELF, "dns"}, .enabled = false},
#if UVM_OLD	/* They have no check for its entitlement. */
	{.run = net_main, .argv = {SELF, "net", "en0"}},
#else
	{.argv = {NET_SELF, "net", "en0"}},
#endif
	{disks_main, {SELF, "disks"}, .once = true},
	{.argv = {"/bin/bash", "/usr/local/uvm/shell.sh"}},
};
enum { AGENT, DNS, NET, DISKS, SHELL, SERVICES };

static void add_arg(struct service *s, char *arg)
{
	int n = 0;
	while (s->argv[n])
		n++;
	s->argv[n] = arg;
}

static void start(struct service *s)
{
	s->started = now_ns();
	s->pid = spawn(s->run, s->argv);
	if (s->pid < 0)
		s->wait_until = s->started + 1000000000ull;
}

static void start_all(void)
{
	uint64_t now = now_ns();
	for (int i = 0; i < SERVICES; i++)
		if (services[i].enabled && (gate < 0 || i != SHELL) && services[i].pid <= 0 && services[i].wait_until <= now)
			start(&services[i]);
}

/* A new program, so a thread may start it. A copy of this process made beside another thread could wait for a lock for good. */
static void *start_net(void *unused)
{
	start(&services[NET]);
	return unused;
}

static void ended(struct service *s, int status)
{
	uint64_t now = now_ns();
	if (s->once && status == 0) {
		s->pid = 0;
		s->enabled = false;
		return;
	}
	s->fast_ends = now - s->started < 5000000000ull ? s->fast_ends + 1 : 0;
	uint64_t wait = s->fast_ends ? 10000000ull << (s->fast_ends < 9 ? s->fast_ends : 9) : 0;
	s->pid = 0;
	s->wait_until = now + wait;
	/* A kernel that doesn't accept its entitlement kills it; the program without one works through configd. */
	if (WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL && !strcmp(s->argv[0], NET_SELF))
		s->argv[0] = SELF, s->run = net_main;
	say("UVM-PID1 %s ended (%s %d)\n", s->argv[1],
	    WIFSIGNALED(status) ? "signal" : "exit",
	    WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status));
}

static void reap(void)
{
	int status;
	pid_t pid;
	while ((pid = waitpid(-1, &status, WNOHANG)) > 0)
		for (int i = 0; i < SERVICES; i++)
			if (services[i].pid == pid)
				ended(&services[i], status);
}

static void on_signal(int sig)
{
	if (sig == SIGUSR1)
		want_launchd = 1;
	else if (sig == SIGTERM || sig == SIGINT)
		want_halt = 1;
}

static void hold_low_fds(void)
{
	int fd;
	while ((fd = open("/dev/null", O_RDWR)) >= 0 && fd < 3)
		;
	if (fd > 2)
		close(fd);
}

/* With the kernel's setup of most memory put off (UVM_VMM_PAGES_LATER), the memory that isn't set up yet counts as wired,
 * and nobody may wire any more. Until it is there, the limit is higher by as much. The kernel itself takes less
 * than KERNEL_OWN at its start, which never counts as set up. */
#define KERNEL_OWN (320ull << 20)
#define LIMIT_EVERY_NS 500000000ull
static uint64_t limit_at;

static bool raise_limit(void)
{
	static uint64_t memory, first;
	uint64_t limit = 0;
	unsigned pages = 0;
	size_t a = sizeof memory, b = sizeof limit, c = sizeof pages;
	if ((!memory && sysctlbyname("hw.memsize", &memory, &a, NULL, 0) < 0) || sysctlbyname("vm.pages", &pages, &c, NULL, 0) < 0)
		return false;
	uint64_t there = (uint64_t)pages * (uint64_t)getpagesize() + KERNEL_OWN, missing = memory > there ? memory - there : 0;
	if (!first && (!missing || sysctlbyname("vm.global_user_wire_limit", &first, &b, NULL, 0) < 0))
		return false;
	limit = first + missing;
	if (sysctlbyname("vm.global_user_wire_limit", NULL, NULL, &limit, sizeof limit) < 0) {
		say("UVM-PID1 the limit for wired memory stays: %s\n", strerror(errno));
		return false;
	}
	return missing != 0;
}

/* The VMM starts the kernel with few disk buffers (nbuf), whose headers it would all write at once. The kernel makes more
 * when it needs them, up to this limit; here it gets the number that it would have chosen itself. */
static void raise_buffers(void)
{
	uint64_t memory = 0;
	int now = 0, all = 16384;
	size_t a = sizeof memory, b = sizeof now;
	if (sysctlbyname("hw.memsize", &memory, &a, NULL, 0) < 0 || sysctlbyname("kern.maxnbuf", &now, &b, NULL, 0) < 0)
		return;
	if (memory / 50 / 4096 < (uint64_t)all)
		all = (int)(memory / 50 / 4096);
	if (now < all && sysctlbyname("kern.maxnbuf", NULL, NULL, &all, sizeof all) < 0)
		say("UVM-PID1 the limit for disk buffers stays: %s\n", strerror(errno));
}

/* A kernel that reads no clock chip starts in 1970. The host passes the time of the start then, in milliseconds. */
static void set_clock(void)
{
	char v[24];
	struct timeval now;
	if (!bootarg("uvm.clock", v, sizeof v))
		return;
	long long start = strtoll(v, NULL, 10), ms = start + (long long)(now_ns() / 1000000);
	if (gettimeofday(&now, NULL) == 0 && now.tv_sec >= start / 1000 - 1)
		return;
	now.tv_sec = ms / 1000;
	now.tv_usec = (int)(ms % 1000) * 1000;
	if (settimeofday(&now, NULL) < 0)
		say("UVM-PID1 the time stays: %s\n", strerror(errno));
}

static void keep_limit(void)
{
	uint64_t now = now_ns();
	if (limit_at && now >= limit_at)
		limit_at = raise_limit() ? now + LIMIT_EVERY_NS : 0;
}

/* CACHE_HASHES=later in hostbase/hostfs.c. */
static bool in_parts;

static bool signature_in_parts(void)
{
	uint64_t head[8] = {0};
	int fd = open(CACHE "h", O_RDONLY);
	if (fd < 0 && (fd = open(CACHE, O_RDONLY)) < 0)
		return false;
	bool parts = pread(fd, head, sizeof head, 0) == sizeof head && head[6] == 4096;
	close(fd);
	return parts;
}

/* launchd counts a service as macOS's own only if its list lies on a protected disk.
 * Sandbox of macOS 12 to 14 protects none in a restore system, which our loader says
 * that this is, but for a disk with this mark. launchd marks the Data volume the same
 * way. From macOS 15 the start disk is protected in a restore system too. */
static void protect_root(void)
{
	char release[16] = "";
	size_t n = sizeof release - 1;
	int (*allowed)(uint32_t) = (int (*)(uint32_t))dlsym(RTLD_DEFAULT, "csr_check");
	int (*mark)(const char *) = (int (*)(const char *))dlsym(RTLD_DEFAULT, "sandbox_enable_root_translation");

	sysctlbyname("kern.osrelease", release, &n, NULL, 0);
	if (atoi(release) > 23 || !allowed || allowed(1 << 1 /* CSR_ALLOW_UNRESTRICTED_FS */) == 0)
		return;
	if (!mark || mark("/"))
		say("UVM-PID1 the start disk isn't protected: %s\n", mark ? strerror(errno) : "no such call");
}

/* launchd takes over the services. Those it has a job for run on until that job's
 * program relieves them (agent --take-over, follow), the others have to stop for
 * Apple's own. If the exec fails, everything starts again; process 1 must never exit. */
static void to_launchd(void)
{
	if (in_parts && !signature_wait())
		say("UVM-PID1 the signature of macOS's libraries didn't get to the kernel\n");
	char count[8];
	if (services[DISKS].enabled && bootarg("uvm.layers", count, sizeof count))
		layers_wait(atoi(count), now_ns());
	/* What starts from now on looks for Apple's libraries again and finds the layer's. */
	if (layers_bring_libraries() && sysctlbyname("vm.shared_region_pivot", NULL, NULL, &(int){1}, sizeof(int)))
		say("UVM-PID1 the libraries of a layer can't be used: %s\n", strerror(errno));
	protect_root();
	say("UVM-PID1 starting launchd at %.3f s\n", (double)now_ns() / 1e9);
	for (int i = 0; i < SERVICES; i++) {
		char p[128], pid[16];
		if (services[i].pid <= 0)
			continue;
		snprintf(p, sizeof p, "/System/Library/LaunchDaemons/com.github.uvm.%s.plist", services[i].argv[1]);
		if (access(p, F_OK)) {
			kill(services[i].pid, SIGTERM);
			continue;
		}
		snprintf(p, sizeof p, RUN_PID, services[i].argv[1]);
		int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644);
		(void)!write(fd, pid, (size_t)snprintf(pid, sizeof pid, "%d", services[i].pid));
		close(fd);
	}
	/* With a whole macOS's files launchd would check and mount disks as at a Mac's start and stop the VM when that fails. A base made of them has
	 * a link here that says "recovery's system" from now on (hostbase/base-spec.sh), so launchd starts as it does with recovery's. */
	close(open(AS_RECOVERY, O_WRONLY | O_CREAT, 0644));
#ifdef __arm64__
	/* Those without a job end at once, and process 1 has to pick them up. */
	for (int ms = 0, left = 1; left && ms < 20; ms++) {
		usleep(500);
		reap();
		left = 0;
		for (int i = 0; i < SERVICES; i++) {
			char p[128];
			snprintf(p, sizeof p, "/System/Library/LaunchDaemons/com.github.uvm.%s.plist", services[i].argv[1]);
			left |= services[i].pid > 0 && access(p, F_OK) != 0;
		}
	}
#else
	usleep(20000);
	reap();
#endif
	if (limit_at && fork() == 0) {
		setsid();
		while (raise_limit())
			usleep(LIMIT_EVERY_NS / 1000);
		_exit(0);
	}
	if (getpid() != 1)
		exit(EXIT_FOR_LAUNCHD);
	sigset_t none;
	sigemptyset(&none);
	/* Ignoring a signal drops one that is pending, which would end process 1 now. */
	for (int sig = 1; sig < NSIG; sig++) {
		signal(sig, SIG_IGN);
		signal(sig, SIG_DFL);
	}
	sigprocmask(SIG_SETMASK, &none, NULL);
	chdir("/");
	for (int fd = 0; fd < 3; fd++)
		close(fd);
	execve(launchd, (char *[]){"/sbin/launchd", NULL}, (char *[]){NULL});
	hold_low_fds();
	say("UVM-PID1 can't start launchd: %s\n", strerror(errno));
}

/* A signal whose default is to end process 1 would panic the kernel. */
static void catch_signals(sigset_t *blocked)
{
	static const int caught[] = {SIGCHLD, SIGUSR1, SIGTERM, SIGINT};
	static const int faults[] = {SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS};
	for (int sig = 1; sig < NSIG; sig++)
		signal(sig, SIG_IGN);
	for (size_t i = 0; i < sizeof faults / sizeof *faults; i++)
		signal(faults[i], SIG_DFL);
	sigemptyset(blocked);
	for (size_t i = 0; i < sizeof caught / sizeof *caught; i++) {
		struct sigaction sa = {.sa_handler = on_signal};
		sigaction(caught[i], &sa, NULL);
		sigaddset(blocked, caught[i]);
	}
	sigprocmask(SIG_BLOCK, blocked, NULL);
}

/* All others end, disks that take writes go away, the system disk goes back to read-only, which leaves it as after a proper stop, and the kernel halts without a second look. Its own way
 * waits up to 10 s for every program that doesn't end at once, and on macOS 12 and 13 for a driver that never finishes starting in a VM (AppleImage4: 30 s). Even a quick halt first waits
 * up to 10 s for a sleep that isn't under way, but not where another halt has begun, so a second process begins one. Comes back if the system disk isn't such a one, or can't go back. */
void halt_at_once(void)
{
#ifdef __APPLE__
	enum { AT_ONCE = 0x400 };
	struct statfs *all, root;
	int begun[2];
	char none;

	if (statfs("/", &root) || strcmp(root.f_fstypename, "hfs"))
		return;
	kill(-1, SIGKILL);
	usleep(10000);
	for (int n = getmntinfo(&all, MNT_NOWAIT); n-- > 0;)
		if (!strncmp(all[n].f_mntfromname, "/dev/", 5) && strcmp(all[n].f_mntonname, "/") && !(all[n].f_flags & MNT_RDONLY) && unmount(all[n].f_mntonname, MNT_FORCE)) {
			say("UVM-PID1 %s stays: %s\n", all[n].f_mntonname, strerror(errno));
			return;
		}
	if (!(root.f_flags & MNT_RDONLY) && !remount_root(MNT_RDONLY | MNT_FORCE)) {
		say("UVM-PID1 the system disk doesn't go back to read-only: %s\n", strerror(errno));
		return;
	}
	if (pipe(begun))
		return;
	if (fork() == 0) {
		close(begun[0]);
		close(begun[1]);
		reboot(RB_HALT);
		_exit(0);
	}
	close(begun[1]);
	read(begun[0], &none, 1);
	usleep(5000);
	reboot(RB_HALT | AT_ONCE);
#endif
}

static void halt(void)
{
	sync();
#ifdef __arm64__
	halt_at_once();
	if (reboot(RB_HALT) == 0 || errno == EBUSY)
		while (1)
			pause();
#else
	int busy = reboot(RB_HALT) && errno == EBUSY;
	/* The kernel waits for whoever catches SIGTERM: 3 s, up to macOS 10.10 for 30. */
	if (busy && getpid() != 1)
		_exit(0);
	while (busy)
		pause();
#endif
	say("UVM-PID1 can't halt: %s\n", strerror(errno));
}

static void wait_for_events(void)
{
	uint64_t next = limit_at ? limit_at : UINT64_MAX, now = now_ns();
	for (int i = 0; i < SERVICES; i++)
		if (services[i].enabled && (gate < 0 || i != SHELL) && services[i].pid <= 0 && services[i].wait_until < next)
			next = services[i].wait_until;
	struct timespec ts = {.tv_sec = 3600};
	if (next != UINT64_MAX) {
		uint64_t d = next > now ? next - now : 0;
		ts = (struct timespec){(time_t)(d / 1000000000), (long)(d % 1000000000)};
	}
	sigset_t none;
	sigemptyset(&none);
	pselect(0, NULL, NULL, NULL, &ts, &none);
}

int init_main(int argc, char **argv)
{
	if (argc > 1) {
		own_args = argv[0];
		own_args_size = (size_t)(argv[argc - 1] + strlen(argv[argc - 1]) - argv[0]);
	}
	mark("start");
	mark_process("process-1", 1);
	mark_process("init", getpid());
	if (getpid() != 1 && getppid() != 1) {
		fputs("init: only as process 1 or its child\n", stderr);
		return 64;
	}
	sigset_t block;
	catch_signals(&block);
	hold_low_fds();
	size_t len = sizeof bootargs - 1;
	if (sysctlbyname("kern.bootargs", bootargs, &len, NULL, 0) < 0)
		bootargs[0] = 0;
	char name[64];
	if (!bootarg("uvm.hostname", name, sizeof name))
		strcpy(name, "uvm");
	sethostname(name, (int)strlen(name));
	if (getpid() == 1) {
		os_version(name, sizeof name);
		sysctlbyname("kern.osproductversion", NULL, NULL, name, strlen(name));
	}
	limit_at = 1;
	set_clock();
	keep_limit();
	raise_buffers();
	if (on("uvm.system", false))
		other_system();
	mount_data();
	if (other)
		other_folders();
	if (on("uvm.check", false)) {
		bool good = system_disk_check();
		if (!good)
			say("UVM-PID1 the system disk needs a repair that fsck_hfs can't make, see %s\n", CHECK_LOG);
		mark(good ? "checked" : "damaged");
	}
	services[NET].enabled = services[DNS].enabled = on("uvm.net", true);
	if (!services[NET].enabled)
		net_loopback_up();
	if (on("uvm.look", false))
		services[DNS].argv[2] = "--look";
	services[DISKS].enabled = on("uvm.disks", true);
	static char layers[8], line[64];
	if (bootarg("uvm.line", line, sizeof line))
		services[AGENT] = (struct service){agent_main, {SELF, "agent", "--no-vsock", "--mux", line}, .enabled = true};
	if (services[DISKS].enabled && bootarg("uvm.layers", layers, sizeof layers)) {
		add_arg(&services[AGENT], "--layers");
		add_arg(&services[AGENT], layers);
	}
	in_parts = signature_in_parts();
	if (in_parts && on("uvm.hold", true))
		add_arg(&services[AGENT], "--signature");
	if (!on("uvm.aslr", true))
		add_arg(&services[AGENT], "--fixed-addresses");
	services[SHELL].enabled = on("uvm.shell", false);
	char later[16];
	uint64_t wait = bootarg("uvm.later", later, sizeof later) ? now_ns() + strtoull(later, NULL, 10) * 1000000 : 0;
	services[NET].wait_until = services[DNS].wait_until = services[DISKS].wait_until = wait;
	int ends[2];
	if (pipe(ends) == 0) {
		gate = ends[0];
		gate_end = ends[1];
		fcntl(ends[0], F_SETFD, FD_CLOEXEC);
		fcntl(ends[1], F_SETFD, FD_CLOEXEC);
		/* The network's program starts beside the folders' setup, and the name service after it,
		 * whose socket is there before any command. */
		start(&services[AGENT]);
		if (!wait && services[DISKS].enabled)
			start(&services[DISKS]);
		mark("services");
	}
	pthread_t rest;
	bool beside = gate >= 0 && !wait && services[NET].enabled && !services[NET].run && on("uvm.beside", true) && pthread_create(&rest, NULL, start_net, NULL) == 0;
	if (gate >= 0 && !beside)
		start_all();
	fill_data();
	if (services[DNS].enabled && services[DNS].pid <= 0 && on("uvm.fork", true))
		dns_listen();
	if (beside) {
		close(ends[1]);
		pthread_join(rest, NULL);
	}
	if (gate >= 0) {
		close(ends[0]);
		if (!beside)
			close(ends[1]);
		gate = -1;
	}
	bool written = false;
	while (1) {
		reap();
		keep_limit();
		if (want_halt) {
			want_halt = 0;
			halt();
		}
		if (want_launchd) {
			want_launchd = 0;
			to_launchd();
			catch_signals(&block);
		}
		start_all();
		if (!written) {
			char report[64];
			snprintf(report, sizeof report, "%s/private/var/run/uvm-init.txt", data_at);
			int f = open(report, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			if (f >= 0) {
				(void)!write(f, marks, marks_len);
				close(f);
			}
			for (char *p = marks; *p; p++)
				if (*p == '\n')
					*p = ' ';
			say("UVM-PID1 up: %s\n", marks);
			written = true;
			want_launchd = on("uvm.launchd", false);
		}
		if (!want_launchd)
			wait_for_events();
	}
}
