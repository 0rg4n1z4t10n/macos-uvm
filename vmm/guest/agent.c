/* The guest's control service: runs commands and moves files for the host.
 *
 * One operation per connection. A frame is a type byte, a big-endian 32-bit
 * length and the payload. The first is a request: {"op": "ping" | "exec" |
 * "put" | "get" | "connect" | "refresh" | "shutdown", ...}. Names not known here are ignored.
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
 * connect: port, host (a numeric address; by default 127.0.0.1, then ::1). After
 *   the answer, a response {"connected": true}, there are no more frames: the
 *   connection carries the bytes of a TCP connection to that port, and either
 *   side may end its own direction. Closing instead resets the TCP connection.
 * refresh: names and contents, two lists of paths in a shared folder that changed on the host, and top (the folder's inode
 *   number as text) or at (where it is mounted). macOS then looks again. The answer is a response {"refreshed"}, a number.
 *   An error starts with "refused: " if nothing listens on the port. Not on a
 *   serial line.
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
#include "uvm.h"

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
#include <bsm/audit.h>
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
	return uptime_ns();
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

void os_version(char *out, size_t cap)
{
#ifdef __APPLE__
	/* The sysctl is filled in by process 1, so it may still be empty. */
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
			"\"started\",\"connect\",\"refresh\",\"writable\",\"share\"]}", AGENT_VERSION, qversion, qhost, boot, agent_times.start_wall, (int)getpid(),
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
	int fd = socket(a->sa_family, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;
	set_cloexec(fd);
	/* A blocking connect that gives up: up to macOS 14 the kernel forgets a vsock connection that connect() leaves in progress. */
	struct timeval t = { READY_WAIT_MS / 1000, READY_WAIT_MS % 1000 * 1000 };
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof(t));
	if (connect(fd, a, len)) {
		int err = errno;
		close(fd);
		errno = err;
		return -1;
	}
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
	/* shutdown(8) works through launchd, and hangs where our own process 1 is in launchd's place. */
	if (bootstrap_port != MACH_PORT_NULL && !access("/sbin/shutdown", X_OK)) {
		if (!fork()) {
			execl("/sbin/shutdown", "shutdown", "-h", "now", NULL);
			_exit(127);
		}
		sleep_ms(20000);
		sync();
	}
	sleep_ms(20);
#ifdef __arm64__
	if (bootstrap_port != MACH_PORT_NULL)
		halt_at_once();
	else if (getpid() != 1 && !kill(1, SIGTERM)) /* our first program, which outlives all others */
		sleep_ms(3000);
#endif
	reboot(RB_HALT);
	agent_log("reboot: %s", strerror(errno));
#endif
}

/* --- listening --- */

static int serving;
static enum { RUNNING, RETIRING, RETIRED } state;
static pthread_t acceptor;

static void interrupt(int sig)
{
	(void)sig;
}

static void *serve_thread(void *arg)
{
	conn_serve((int)(intptr_t)arg, NULL);
	__atomic_sub_fetch(&serving, 1, __ATOMIC_RELAXED);
	return NULL;
}

static void accept_loop(int fd)
{
	while (__atomic_load_n(&state, __ATOMIC_ACQUIRE) == RUNNING) {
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
	__atomic_store_n(&state, RETIRED, __ATOMIC_RELEASE);
	while (__atomic_load_n(&serving, __ATOMIC_RELAXED) > 0)
		sleep_ms(100);
	exit(0);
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

/* Until its driver has attached there is no vsock to open. */
static int listen_vsock(void)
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
		sleep_ms(wait);
		if (wait < 10)
			wait++;
	}
}

/* --- another agent takes over ---
 *
 * macOS keeps a vsock port taken as long as a connection to it is open, so an agent can't bind
 * the port of one that still serves. It gets the listening socket itself, through a socket at
 * the path of --take-over. The old one accepts nothing more and ends with its last connection.
 *
 * It must keep its own reference until the new one says that it has the socket: XNU's unp_gc(), which runs whenever some
 * AF_UNIX socket goes away, takes a socket that only a message refers to for lost and shuts its reading side. Each
 * connection accepted from it would then be at its end from the start. */

static int listener = -1;

static void *hand_over_thread(void *arg)
{
	int fd = (int)(intptr_t)arg, c;
	char byte = 0, room[CMSG_SPACE(sizeof(int))] = "";
	struct iovec one = { .iov_base = &byte, .iov_len = 1 };
	struct msghdr m = { .msg_iov = &one, .msg_iovlen = 1, .msg_control = room, .msg_controllen = sizeof(room) };
	struct cmsghdr *h = CMSG_FIRSTHDR(&m);
	h->cmsg_level = SOL_SOCKET;
	h->cmsg_type = SCM_RIGHTS;
	h->cmsg_len = CMSG_LEN(sizeof(int));
	memcpy(CMSG_DATA(h), &listener, sizeof(int));
	do {
		while ((c = accept(fd, NULL, NULL)) < 0)
			sleep_ms(10);
	} while ((sendmsg(c, &m, 0) != 1 || read(c, &byte, 1) != 1) && (close(c), 1));
	__atomic_store_n(&state, RETIRING, __ATOMIC_RELEASE);
	while (__atomic_load_n(&state, __ATOMIC_ACQUIRE) != RETIRED) {
		pthread_kill(acceptor, SIGUSR2);
		sleep_ms(1);
	}
	close(listener);
	close(c);
	return NULL;
}

/* The new agent has the socket once the old one has stopped accepting, which closes the connection. */
static int take_over(const char *path)
{
	struct sockaddr_un u = { .sun_family = AF_UNIX };
	char byte, room[CMSG_SPACE(sizeof(int))];
	struct iovec one = { .iov_base = &byte, .iov_len = 1 };
	struct msghdr m = { .msg_iov = &one, .msg_iovlen = 1, .msg_control = room, .msg_controllen = sizeof(room) };
	int got = -1, fd = socket(AF_UNIX, SOCK_STREAM, 0);
	snprintf(u.sun_path, sizeof(u.sun_path), "%s", path);
	if (fd >= 0 && !connect(fd, (struct sockaddr *)&u, sizeof(u)) && recvmsg(fd, &m, 0) == 1) {
		struct cmsghdr *h = CMSG_FIRSTHDR(&m);
		if (h && h->cmsg_level == SOL_SOCKET && h->cmsg_type == SCM_RIGHTS) {
			memcpy(&got, CMSG_DATA(h), sizeof(int));
			set_cloexec(got);
			if (write(fd, &byte, 1) != 1)
				agent_log("the agent before is gone: %s", strerror(errno));
			while (read(fd, &byte, 1) < 0 && errno == EINTR)
				;
		}
	}
	close(fd);
	return got;
}

static void offer(const char *path, int fd)
{
	int s = path ? listen_unix(path) : -1;
	listener = fd;
	if (s >= 0)
		start_thread(NULL, hand_over_thread, (void *)(intptr_t)s);
	else if (path)
		agent_log("%s: %s", path, strerror(errno));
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

int agent_layers, agent_signature;

static void *layer_services(void *unused)
{
	layers_wait(agent_layers, agent_times.start_ns);
	layers_load_services();
	return unused;
}

static int usage(void)
{
	fputs("usage: agent [--port N] [--ready PORT|/SOCKET] [--unix PATH] [--mux DEVICE] [--no-vsock] [--take-over SOCKET] [--layers N] [--layer-services] [--signature] [--fixed-addresses]\n", stderr);
	return 2;
}

/* Commands get a security session, as launchd gives one to all that it starts. Without one Apple's LaunchServices ends every program
 * that registers as an app or sets its title: Firefox, WebKit, Node's process.title. */
static void join_session(void)
{
#ifdef __APPLE__
	extern int getaudit_addr(struct auditinfo_addr *, int), setaudit_addr(const struct auditinfo_addr *, int);
	struct auditinfo_addr a = {0};
	if (getaudit_addr(&a, sizeof(a)) || a.ai_asid)
		return;
	a.ai_auid = getuid();
	a.ai_asid = AU_ASSIGN_ASID;
	a.ai_termid.at_type = AU_IPv4;
	if (setaudit_addr(&a, sizeof(a)))
		agent_log("no security session: %s", strerror(errno));
#endif
}

int agent_main(int argc, char **argv)
{
	const char *unix_path = NULL, *mux = NULL, *successor = NULL;
	struct sigaction ign = { .sa_handler = SIG_IGN }, dfl = { .sa_handler = SIG_DFL };
	struct sigaction wake = { .sa_handler = interrupt };
	struct rlimit rl;
	int vsock = 1, others = 0, services = 0, fd;

	agent_times.start_ns = now_ns();
	agent_times.start_wall = wall();
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
		if (!strcmp(a, "--no-vsock")) {
			vsock = 0;
			continue;
		}
		if (!strcmp(a, "--signature")) {
			agent_signature = 1;
			continue;
		}
		if (!strcmp(a, "--fixed-addresses")) {
			agent_fixed = 1;
			continue;
		}
		if (!strcmp(a, "--layer-services")) {
			services = 1;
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
			successor = v;
		else if (!strcmp(a, "--layers"))
			agent_layers = atoi(v);
		else
			return usage();
	}
	if (!vsock && !unix_path && !mux)
		return usage();
	join_session();

	/* Pipes for commands must not land on 0 to 2. */
	while ((fd = open("/dev/null", O_RDWR)) >= 0 && fd < 3)
		;
	if (fd >= 0)
		close(fd);
	sigaction(SIGPIPE, &ign, NULL);
	sigaction(SIGUSR2, &wake, NULL);
	acceptor = pthread_self();
	/* If ignored (which is inherited), exit statuses are lost. */
	sigaction(SIGCHLD, &dfl, NULL);
	if (!getrlimit(RLIMIT_NOFILE, &rl) && rl.rlim_cur < WANT_FILES) {
		rl.rlim_cur = rl.rlim_max < WANT_FILES ? rl.rlim_max : WANT_FILES;
		setrlimit(RLIMIT_NOFILE, &rl);
	}

	int inherited = successor ? take_over(successor) : -1;
	if (inherited >= 0)
		agent_log("listening in place of the agent before");
	else if (successor && access(successor, F_OK) == 0)
		agent_log("the agent before didn't hand over: %s", strerror(errno));
	if (services)
		start_thread(NULL, layer_services, NULL);
	if (mux) {
		listening();
		others += !mux_start(mux);
	}
	if (!vsock) {
		if (unix_path && (fd = inherited >= 0 ? inherited : listen_unix(unix_path)) >= 0) {
			offer(successor, fd);
			listening();
			announce();
			accept_loop(fd);
		}
		if (unix_path)
			agent_log("%s: %s", unix_path, strerror(errno));
		if (!others)
			return 1;
		announce();
	} else {
		if (unix_path) {
			int u = listen_unix(unix_path);
			if (u >= 0)
				listening();
			if (u < 0 || start_thread(NULL, accept_thread, (void *)(intptr_t)u))
				agent_log("%s: %s", unix_path, strerror(errno));
			else
				others++;
		}
		if ((fd = inherited >= 0 ? inherited : listen_vsock()) >= 0) {
			offer(successor, fd);
			listening();
			announce();
			accept_loop(fd);
		}
		agent_log("vsock port %u: %s", vsock_port, strerror(errno));
		if (!others)
			return 1;
		announce();
	}
	for (;;)
		pause();
}
