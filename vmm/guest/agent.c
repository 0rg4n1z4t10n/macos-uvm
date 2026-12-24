/* The guest's control service: runs commands and moves files for the host.
 *
 * One operation per connection. A frame is a type byte, a big-endian 32-bit
 * length and the payload. The first is a request: {"op": "ping" | "exec" |
 * "put" | "get" | "shutdown", ...}. Names not known here are ignored.
 *
 * exec: argv, env, user (a name or a number, with an optional :GID), cwd, tty,
 *   rows, cols, started. The host then sends stdin, stdinClose, resize {"rows",
 *   "cols"} and signal {"signal"}; the agent sends stdout and stderr, and exit
 *   {"status"} last (128+N for signal N). If the command can't be started there
 *   is an error frame first, and the status is 126 or 127. With "started": true
 *   a response frame {"pid", "startedNs"} comes before any output. If the host
 *   closes the connection, or just its sending side, before the exit frame,
 *   the command and all of its session are killed.
 * put: path, mode, user. The host sends stdin frames, then stdinClose; the
 *   answer is a response {"bytes"} or an error. Closing before that leaves
 *   whatever was at the path as it was.
 * get: path. The answer is a response {"size", "mode"}, stdout frames, and exit
 *   {"status": 0}; or an error at any point.
 *
 * Times ending in Ns are nanoseconds on the guest's monotonic clock (on macOS
 * mach_absolute_time). agent_mux.c describes the framing on a serial line. */
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#else
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#endif
#include "agent_int.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <mach/mach.h>
#include <sys/sysctl.h>
#else
#include <sys/utsname.h>
#endif

#ifdef __APPLE__
#ifndef RB_HALT
#define RB_HALT 0x08
int reboot(int);
#endif
#endif

#ifndef AF_VSOCK
#define AF_VSOCK 40
#endif
#define CID_ANY 0xffffffffu
#define CID_HOST 2
#define VSOCK_WAIT_MS 60000
#define READY_WAIT_MS 2000
#define BACKLOG 128
#define WANT_FILES 4096

struct vsock_addr {
#ifdef __APPLE__
	uint8_t len, family;
#else
	uint16_t family;
#endif
	uint16_t reserved;
	uint32_t port, cid;
#ifndef __APPLE__
	uint8_t zero[4];
#endif
};

struct agent_times agent_times;
static const char *ready_to;
static unsigned vsock_port = 7070;

/* --- small things --- */

void agent_log(const char *fmt, ...)
{
	char b[512];
	va_list ap;
	int n = snprintf(b, sizeof(b), "uvm-agent: ");
	va_start(ap, fmt);
	int r = vsnprintf(b + n, sizeof(b) - (size_t)n - 1, fmt, ap);
	va_end(ap);
	n += r < 0 ? 0 : r;
	if (n > (int)sizeof(b) - 2)
		n = (int)sizeof(b) - 2;
	b[n++] = '\n';
	if (write(2, b, (size_t)n) < 0)
		return;
}

uint64_t now_ns(void)
{
#ifdef __APPLE__
	return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#else
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (uint64_t)ts.tv_sec * 1000000000 + (uint64_t)ts.tv_nsec;
#endif
}

static double wall(void)
{
	struct timeval tv;
	gettimeofday(&tv, NULL);
	return (double)tv.tv_sec + (double)tv.tv_usec / 1e6;
}

void sleep_ms(int ms)
{
	struct timespec ts = { ms / 1000, ms % 1000 * 1000000L };
	nanosleep(&ts, NULL);
}

void put_be32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v >> 24);
	p[1] = (uint8_t)(v >> 16);
	p[2] = (uint8_t)(v >> 8);
	p[3] = (uint8_t)v;
}

uint32_t get_be32(const uint8_t *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

int set_flag(int fd, int nonblock)
{
	int f = fcntl(fd, F_GETFL);
	return f < 0 ? -1 : fcntl(fd, F_SETFL, nonblock ? f | O_NONBLOCK : f & ~O_NONBLOCK);
}

int set_cloexec(int fd)
{
	return fcntl(fd, F_SETFD, FD_CLOEXEC);
}

int start_thread(pthread_t *t, void *(*fn)(void *), void *arg)
{
	pthread_t ignored;
	pthread_attr_t a;
	sigset_t all, old;
	pthread_attr_init(&a);
	pthread_attr_setstacksize(&a, 512 * 1024);
	if (!t)
		pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
	sigfillset(&all);
	pthread_sigmask(SIG_SETMASK, &all, &old);
	int err = pthread_create(t ? t : &ignored, &a, fn, arg);
	pthread_sigmask(SIG_SETMASK, &old, NULL);
	pthread_attr_destroy(&a);
	return err;
}

/* --- ping and ready --- */

int agent_ready_json(char *out, size_t cap)
{
	return snprintf(out, cap, "{\"event\":\"ready\",\"version\":%d,\"pid\":%d,\"startNs\":%llu,\"listenNs\":%llu,"
			"\"nowNs\":%llu}", AGENT_VERSION, (int)getpid(), (unsigned long long)agent_times.start_ns,
			(unsigned long long)__atomic_load_n(&agent_times.listen_ns, __ATOMIC_RELAXED), (unsigned long long)now_ns());
}

static void os_version(char *out, size_t cap)
{
#ifdef __APPLE__
	/* The sysctl is filled in by launchd, so it may be empty. */
	size_t n = cap;
	if (!sysctlbyname("kern.osproductversion", out, &n, NULL, 0) && *out)
		return;
	char b[4096];
	int fd = open("/System/Library/CoreServices/SystemVersion.plist", O_RDONLY | O_CLOEXEC);
	ssize_t r = fd < 0 ? 0 : read(fd, b, sizeof(b) - 1);
	if (fd >= 0)
		close(fd);
	b[r > 0 ? r : 0] = 0;
	char *p = strstr(b, "<key>ProductVersion</key>");
	p = p ? strstr(p, "<string>") : NULL;
	snprintf(out, cap, "%.*s", p ? (int)strcspn(p + 8, "<") : 0, p ? p + 8 : "");
#else
	struct utsname u;
	snprintf(out, cap, "%s", uname(&u) ? "" : u.release);
#endif
}

int agent_info_json(char *out, size_t cap)
{
	char version[128] = "", host[256] = "", qversion[300], qhost[600], boot[64] = "";
	os_version(version, sizeof(version));
	gethostname(host, sizeof(host) - 1);
	json_quote(qversion, sizeof(qversion), version);
	json_quote(qhost, sizeof(qhost), *host ? host : "localhost");
#ifdef __APPLE__
	struct timeval tv;
	size_t n = sizeof(tv);
	if (!sysctlbyname("kern.boottime", &tv, &n, NULL, 0))
		snprintf(boot, sizeof(boot), "\"kernelBootTime\":%.6f,",
			 (double)tv.tv_sec + (double)tv.tv_usec / 1e6);
#endif
	return snprintf(out, cap, "{\"version\":%d,\"osVersion\":%s,\"hostname\":%s,%s\"agentStartTime\":%.6f,"
			"\"pid\":%d,\"startNs\":%llu,\"listenNs\":%llu,\"nowNs\":%llu,\"features\":[\"put\",\"get\","
			"\"started\"]}", AGENT_VERSION, qversion, qhost, boot, agent_times.start_wall, (int)getpid(),
			(unsigned long long)agent_times.start_ns, (unsigned long long)__atomic_load_n(&agent_times.listen_ns, __ATOMIC_RELAXED),
			(unsigned long long)now_ns());
}

static int connect_host(const char *to)
{
	struct vsock_addr v = { .family = AF_VSOCK, .cid = CID_HOST };
	struct sockaddr_un u = { .sun_family = AF_UNIX };
	struct sockaddr *a = (struct sockaddr *)&v;
	socklen_t len = sizeof(v);
	if (*to == '/') {
		snprintf(u.sun_path, sizeof(u.sun_path), "%s", to);
		a = (struct sockaddr *)&u;
		len = sizeof(u);
	} else {
		v.port = (uint32_t)strtoul(to, NULL, 10);
#ifdef __APPLE__
		v.len = sizeof(v);
#endif
	}
	int fd = socket(a->sa_family, SOCK_STREAM, 0), err = 0;
	if (fd < 0)
		return -1;
	set_cloexec(fd);
	/* A blocking connect never returns if the host doesn't answer. */
	set_flag(fd, 1);
	if (connect(fd, a, len)) {
		struct pollfd p = { fd, POLLOUT, 0 };
		socklen_t n = sizeof(err);
		if (errno != EINPROGRESS && errno != EWOULDBLOCK)
			err = errno;
		if (!err && (poll(&p, 1, READY_WAIT_MS) != 1 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &n)))
			err = ETIMEDOUT;
	}
	if (err) {
		close(fd);
		errno = err;
		return -1;
	}
	set_flag(fd, 0);
	return fd;
}

static void *ready_thread(void *arg)
{
	char b[512], c;
	(void)arg;
	int fd = connect_host(ready_to);
	if (fd < 0) {
		agent_log("ready: %s: %s", ready_to, strerror(errno));
		return NULL;
	}
	int n = agent_ready_json(b, sizeof(b) - 1);
	b[n++] = '\n';
	if (write(fd, b, (size_t)n) == n) {
		struct pollfd p = { fd, POLLIN, 0 };
		shutdown(fd, SHUT_WR);
		while (poll(&p, 1, READY_WAIT_MS) == 1 && recv(fd, &c, 1, MSG_DONTWAIT) > 0)
			;
	}
	close(fd);
	return NULL;
}

/* --- shutdown --- */

void shutdown_serve(struct conn *c)
{
	conn_sendf(c, F_RESPONSE, "{}");
	agent_log("shutdown requested by the host");
	sync();
#ifdef __APPLE__
	/* shutdown(8) works through launchd. */
	if (bootstrap_port != MACH_PORT_NULL && !access("/sbin/shutdown", X_OK)) {
		if (!fork()) {
			execl("/sbin/shutdown", "shutdown", "-h", "now", NULL);
			_exit(127);
		}
		return;
	}
	sleep_ms(20);
	reboot(RB_HALT);
	agent_log("reboot: %s", strerror(errno));
#endif
}

/* --- listening --- */

static volatile sig_atomic_t retiring;
static int serving;

static void on_retire(int sig)
{
	(void)sig;
	retiring = 1;
}

static void *serve_thread(void *arg)
{
	conn_serve((int)(intptr_t)arg, NULL);
	__atomic_sub_fetch(&serving, 1, __ATOMIC_RELAXED);
	return NULL;
}

/* SIGUSR2: another agent takes the port, this one ends with its last connection. */
static void retire(int fd)
{
	close(fd);
	while (__atomic_load_n(&serving, __ATOMIC_RELAXED) > 0)
		sleep_ms(100);
	exit(0);
}

static void accept_loop(int fd)
{
	for (;;) {
		if (retiring)
			retire(fd);
#ifdef __APPLE__
		int c = accept(fd, NULL, NULL);
#else
		int c = accept4(fd, NULL, NULL, SOCK_CLOEXEC);
#endif
		if (c < 0) {
			if (errno != EINTR && errno != ECONNABORTED)
				sleep_ms(10);
			continue;
		}
		set_cloexec(c);
		__atomic_add_fetch(&serving, 1, __ATOMIC_RELAXED);
		if (start_thread(NULL, serve_thread, (void *)(intptr_t)c)) {
			__atomic_sub_fetch(&serving, 1, __ATOMIC_RELAXED);
			close(c);
		}
	}
}

static void *accept_thread(void *arg)
{
	accept_loop((int)(intptr_t)arg);
	return NULL;
}

static int listen_on(const struct sockaddr *a, socklen_t len)
{
	int fd = socket(a->sa_family, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;
	set_cloexec(fd);
	if (bind(fd, a, len) || listen(fd, BACKLOG)) {
		int e = errno;
		close(fd);
		errno = e;
		return -1;
	}
	return fd;
}

static int listen_unix(const char *path)
{
	struct sockaddr_un u = { .sun_family = AF_UNIX };
	if ((size_t)snprintf(u.sun_path, sizeof(u.sun_path), "%s", path) >= sizeof(u.sun_path)) {
		errno = ENAMETOOLONG;
		return -1;
	}
	unlink(path);
	int fd = listen_on((struct sockaddr *)&u, sizeof(u));
	if (fd >= 0)
		chmod(path, 0600);
	return fd;
}

static void retire_other(const char *pid_file)
{
	char text[16] = "";
	int fd = open(pid_file, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return;
	(void)!read(fd, text, sizeof(text) - 1);
	close(fd);
	int pid = atoi(text);
	if (pid > 1 && pid != getpid())
		kill(pid, SIGUSR2);
}

/* Until its driver has attached there is no vsock to open. The port may still
 * be held by the agent of before a hand-over to launchd, which then retires. */
static int listen_vsock(const char *pid_file)
{
	struct vsock_addr v = { .family = AF_VSOCK, .port = vsock_port, .cid = CID_ANY };
	uint64_t end = now_ns() + VSOCK_WAIT_MS * 1000000ull;
#ifdef __APPLE__
	v.len = sizeof(v);
#endif
	for (int wait = 1;;) {
		int fd = listen_on((struct sockaddr *)&v, sizeof(v));
		if (fd >= 0 || errno == EAFNOSUPPORT || errno == EPROTONOSUPPORT || now_ns() > end)
			return fd;
		if (errno == EADDRINUSE && pid_file)
			retire_other(pid_file);
		sleep_ms(wait);
		if (wait < 10)
			wait++;
	}
}

static void listening(void)
{
	__atomic_store_n(&agent_times.listen_ns, now_ns(), __ATOMIC_RELAXED);
}

static void announce(void)
{
	if (ready_to)
		start_thread(NULL, ready_thread, NULL);
}

/* Where the root volume isn't a snapshot, launchd's dyld tells all others to look for a file
 * behind each of the 1000 cached libraries whenever a program starts. Ours is read-only too. */
static void no_library_search(void)
{
#ifdef __APPLE__
	const uint64_t root_writable = 1ull << 35;
	uint64_t flags;
	size_t size = sizeof(flags);
	if (sysctlbyname("kern.dyld_flags", &flags, &size, NULL, 0) || !(flags & root_writable))
		return;
	flags &= ~root_writable;
	if (sysctlbyname("kern.dyld_flags", NULL, NULL, &flags, sizeof(flags)))
		agent_log("kern.dyld_flags: %s", strerror(errno));
#endif
}

static int usage(void)
{
	fputs("usage: agent [--port N] [--ready PORT|/SOCKET] [--unix PATH] [--mux DEVICE] [--no-vsock] [--take-over PIDFILE]\n", stderr);
	return 2;
}

int agent_main(int argc, char **argv)
{
	const char *unix_path = NULL, *mux = NULL, *pid_file = NULL;
	struct sigaction ign = { .sa_handler = SIG_IGN }, dfl = { .sa_handler = SIG_DFL };
	struct sigaction retire_action = { .sa_handler = on_retire };
	struct rlimit rl;
	int vsock = 1, others = 0, fd;

	agent_times.start_ns = now_ns();
	agent_times.start_wall = wall();
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
		if (!strcmp(a, "--no-vsock")) {
			vsock = 0;
			continue;
		}
		if (!v)
			return usage();
		i++;
		if (!strcmp(a, "--port"))
			vsock_port = (unsigned)strtoul(v, NULL, 10);
		else if (!strcmp(a, "--ready"))
			ready_to = v;
		else if (!strcmp(a, "--unix"))
			unix_path = v;
		else if (!strcmp(a, "--mux"))
			mux = v;
		else if (!strcmp(a, "--take-over"))
			pid_file = v;
		else
			return usage();
	}
	if (!vsock && !unix_path && !mux)
		return usage();
	no_library_search();

	/* Pipes for commands must not land on 0 to 2. */
	while ((fd = open("/dev/null", O_RDWR)) >= 0 && fd < 3)
		;
	if (fd >= 0)
		close(fd);
	sigaction(SIGPIPE, &ign, NULL);
	sigaction(SIGUSR2, &retire_action, NULL);
	/* If ignored (which is inherited), exit statuses are lost. */
	sigaction(SIGCHLD, &dfl, NULL);
	if (!getrlimit(RLIMIT_NOFILE, &rl) && rl.rlim_cur < WANT_FILES) {
		rl.rlim_cur = rl.rlim_max < WANT_FILES ? rl.rlim_max : WANT_FILES;
		setrlimit(RLIMIT_NOFILE, &rl);
	}

	if (unix_path) {
		fd = listen_unix(unix_path);
		listening();
		if (fd < 0 || start_thread(NULL, accept_thread, (void *)(intptr_t)fd))
			agent_log("%s: %s", unix_path, strerror(errno));
		else
			others++;
	}
	if (mux) {
		listening();
		others += !mux_start(mux);
	}
	if (!vsock) {
		if (!others)
			return 1;
		announce();
	} else if ((fd = listen_vsock(pid_file)) >= 0) {
		listening();
		announce();
		accept_loop(fd);
	} else {
		agent_log("vsock port %u: %s", vsock_port, strerror(errno));
		if (!others)
			return 1;
		announce();
	}
	for (;;)
		pause();
}
