/* publish.c against a made-up virtio-sock device: a Unix socket that knows the "connect" line, with an agent and its
 * servers behind it. */
#include "check.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#include <xhyve/publish.h>

#define CID 3

/* What listens on the guest's ports */
enum { ECHO = 80, COUNT, SOURCE, NONE, HOLD, RESET, OLD_AGENT, END_FIRST, DEAF, SPLIT, SILENT, PORTS };
#define FIRST ECHO

static char dir[64];
static int host_port[PORTS];
static double scale = 1;
static bool reads;
static int ready, calls, open_now, most_open, served[PORTS];
static uint64_t counted;
#define NOW(what) __atomic_load_n(&(what), __ATOMIC_RELAXED)

static void
msleep(int ms)
{
	usleep((useconds_t)ms * 1000);
}

static bool
write_all(int fd, const void *data, size_t len)
{
	const char *p = data;

	while (len > 0) {
		ssize_t n = send(fd, p, len, MSG_NOSIGNAL);

		if (n <= 0)
			return (false);
		p += n;
		len -= (size_t)n;
	}
	return (true);
}

static bool
read_all(int fd, void *data, size_t len)
{
	return (len == 0 || recv(fd, data, len, MSG_WAITALL) == (ssize_t)len);
}

static uint8_t
pattern(uint64_t at, uint32_t seed)
{
	return ((uint8_t)((at * 2654435761u + seed) >> 13));
}

static bool
send_pattern(int fd, uint64_t len, uint32_t seed)
{
	uint8_t buf[50000];

	for (uint64_t at = 0; at < len;) {
		size_t n = len - at < sizeof(buf) ? len - at : sizeof(buf);

		for (size_t i = 0; i < n; i++)
			buf[i] = pattern(at + i, seed);
		if (!write_all(fd, buf, n))
			return (false);
		at += n;
	}
	return (true);
}

/* Returns how much came before the end; -1 after an error. */
static int64_t
read_pattern(int fd, uint32_t seed)
{
	uint8_t buf[50000];
	int64_t at = 0;
	ssize_t n;

	while ((n = recv(fd, buf, sizeof(buf), 0)) > 0)
		for (ssize_t i = 0; i < n; i++, at++)
			CHECK(buf[i] == pattern((uint64_t)at, seed));
	return (n < 0 ? -1 : at);
}

/* --- the guest --- */

static void
answer(int fd, int type, const char *text)
{
	uint8_t head[5] = { (uint8_t)type, 0, 0, 0, (uint8_t)strlen(text) };

	CHECK(write_all(fd, head, 5) && write_all(fd, text, strlen(text)));
}

static void
serve(int fd, int port)
{
	static _Thread_local char buf[65536];
	int64_t n;

	switch (port) {
	case NONE:
		answer(fd, 8, "refused: nothing listens on port 83");
		break;
	case OLD_AGENT:
		answer(fd, 8, "unknown op connect");
		break;
	case SPLIT:
		/* An answer in pieces, with the server's first bytes right behind it. */
		CHECK(write_all(fd, "\x0a\0\0", 3));
		msleep(20);
		CHECK(write_all(fd, "\0\x12{\"connec", 10));
		msleep(20);
		CHECK(write_all(fd, "ted\":true}hello", 15));
		break;
	case SILENT:
		(void)recv(fd, buf, sizeof(buf), 0);
		close(fd);
		return;
	default:
		answer(fd, 10, "{\"connected\":true}");
	}
	switch (port) {
	case ECHO:
		while ((n = recv(fd, buf, sizeof(buf), 0)) > 0)
			if (!write_all(fd, buf, (size_t)n))
				break;
		break;
	case COUNT:
		n = read_pattern(fd, 1);
		CHECK(write_all(fd, &n, sizeof(n)));
		break;
	case SOURCE:
		send_pattern(fd, 3000000, 2);
		break;
	case HOLD:
		while (!NOW(reads))
			msleep(10);
		while ((n = recv(fd, buf, sizeof(buf), 0)) > 0)
			__atomic_add_fetch(&counted, (uint64_t)n, __ATOMIC_RELAXED);
		break;
	case RESET:
		CHECK(read_all(fd, buf, 1) && write_all(fd, "bye", 3));
		msleep(50);
		break;
	case END_FIRST:
		CHECK(send_pattern(fd, 100000, 3));
		shutdown(fd, SHUT_WR);
		CHECK(read_pattern(fd, 1) == 1000000);
		break;
	case DEAF:
		/* Reads nothing; its end is what is looked at. */
		while (recv(fd, buf, 1, MSG_PEEK) > 0 && __atomic_load_n(&ready, __ATOMIC_RELAXED) == 1) {
			struct pollfd p = { .fd = fd, .events = POLLOUT };
			msleep(20);
			if (poll(&p, 1, 0) == 1 && (p.revents & POLLHUP))
				break;
		}
		break;
	}
	close(fd);
}

static void *
guest_connection(void *arg)
{
	int fd = (int)(intptr_t)arg, port = 0;
	char line[19] = "", request[256] = "";
	uint8_t head[5];

	__atomic_add_fetch(&calls, 1, __ATOMIC_RELAXED);
	int others = __atomic_add_fetch(&open_now, 1, __ATOMIC_RELAXED);
	if (others > __atomic_load_n(&most_open, __ATOMIC_RELAXED))
		__atomic_store_n(&most_open, others, __ATOMIC_RELAXED);
	if (!__atomic_load_n(&ready, __ATOMIC_RELAXED)) {
		msleep(2);
		__atomic_sub_fetch(&open_now, 1, __ATOMIC_RELAXED);
		close(fd);
		return (NULL);
	}
	CHECK(read_all(fd, line, 18) && strcmp(line, "00000003.00001b9e\n") == 0);
	CHECK(read_all(fd, head, 5) && head[0] == 1 && head[1] == 0 && head[2] == 0 && head[3] == 0);
	CHECK(read_all(fd, request, head[4]));
	CHECK(sscanf(request, "{\"op\":\"connect\",\"port\":%d}", &port) == 1 && port >= FIRST && port < PORTS);
	serve(fd, port);
	__atomic_add_fetch(&served[port], 1, __ATOMIC_RELAXED);
	__atomic_sub_fetch(&open_now, 1, __ATOMIC_RELAXED);
	return (NULL);
}

static void *
guest(void *arg)
{
	int fd = (int)(intptr_t)arg, c;
	pthread_attr_t small;
	pthread_t t;

	pthread_attr_init(&small);
	pthread_attr_setdetachstate(&small, PTHREAD_CREATE_DETACHED);
	pthread_attr_setstacksize(&small, 512 * 1024);
	while ((c = accept(fd, NULL, NULL)) >= 0)
		CHECK(pthread_create(&t, &small, guest_connection, (void *)(intptr_t)c) == 0);
	return (NULL);
}

static void
start_guest(void)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);
	pthread_t t;

	snprintf(un.sun_path, sizeof(un.sun_path), "%s/connect", dir);
	unlink(un.sun_path);
	CHECK(fd >= 0 && bind(fd, (struct sockaddr *)&un, sizeof(un)) == 0 && listen(fd, 1000) == 0);
	CHECK(pthread_create(&t, NULL, guest, (void *)(intptr_t)fd) == 0);
}

/* --- the host's clients --- */

static int
dial(int port)
{
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((uint16_t)host_port[port]) };
	struct timeval limit = { .tv_sec = 30 };
	int fd = socket(AF_INET, SOCK_STREAM, 0);

	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	CHECK(fd >= 0 && connect(fd, (struct sockaddr *)&a, sizeof(a)) == 0);
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
	return (fd);
}

static void
hang_up_hard(int fd)
{
	struct linger l = { 1, 0 };

	setsockopt(fd, SOL_SOCKET, SO_LINGER, &l, sizeof(l));
	close(fd);
}

static bool
soon(const int *what, int value)
{
	for (int i = 0; i < 1000 * scale; i++, msleep(5))
		if (__atomic_load_n(what, __ATOMIC_RELAXED) == value)
			return (true);
	return (false);
}

/* Seconds of processor time that this process uses in half a second */
static double
cpu_used(void)
{
	struct rusage a, b;

	getrusage(RUSAGE_SELF, &a);
	msleep(500);
	getrusage(RUSAGE_SELF, &b);
	return ((double)(b.ru_utime.tv_sec - a.ru_utime.tv_sec + b.ru_stime.tv_sec - a.ru_stime.tv_sec) +
		(double)(b.ru_utime.tv_usec - a.ru_utime.tv_usec + b.ru_stime.tv_usec - a.ru_stime.tv_usec) / 1e6);
}

static void
test_options(void)
{
	static const char *const bad[] = { "", ":", "80", "8080:", ":80", "8080:0", "65536:80", "8080:65536", "8080:80/udp", "8080:80/",
		"8080:80/sctp", "8080:80/tcp/tcp", "a:80", "80:b", "-1:80", "+1:80", " 1:80", "0x50:80", "000080:80", "localhost:8080:80",
		":8080:80", "1.2.3:8080:80", "1.2.3.4.5:8080:80", "::1:8080:80", "[::1]:80", "[::1:8080:80", "[]:8080:80", "[1.2.3.4x]:1:1",
		"1:2:3:4", "8000-8010:80", "127.0.0.1::80",
		"[aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa]:1:1",
		"1111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111111"
		"1111111111111111111111111111:1" };

	for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
		const char *wrong = publish_add(bad[i]);

		if (wrong == NULL)
			fprintf(stderr, "taken: %s\n", bad[i]);
		CHECK(wrong != NULL && publish_count() == 0);
	}
	CHECK(strstr(publish_add("1:1/udp"), "UDP") != NULL && strstr(publish_add("::1:80:80"), "brackets") != NULL);
}

static char *
listen_quietly(int want)
{
	static char text[8192];
	FILE *f = tmpfile();
	int err = dup(2);

	CHECK(f != NULL && dup2(fileno(f), 2) == 2);
	int got = publish_listen();
	CHECK(dup2(err, 2) == 2);
	close(err);
	rewind(f);
	text[fread(text, 1, sizeof(text) - 1, f)] = '\0';
	fclose(f);
	CHECK(got == want);
	return (text);
}

/* In a process of its own, since the ports stay. */
static void
in_child(void (*test)(void))
{
	int status;
	pid_t pid;

	fflush(NULL);
	if ((pid = fork()) == 0) {
		test();
		fflush(NULL);
		_exit(0);
	}
	CHECK(waitpid(pid, &status, 0) == pid && status == 0);
}

static void
taken(void)
{
	struct sockaddr_in a = { .sin_family = AF_INET };
	socklen_t len = sizeof(a);
	int fd = socket(AF_INET, SOCK_STREAM, 0);
	char spec[64], want[128];

	CHECK(bind(fd, (struct sockaddr *)&a, sizeof(a)) == 0 && listen(fd, 5) == 0);
	CHECK(getsockname(fd, (struct sockaddr *)&a, &len) == 0);
	snprintf(spec, sizeof(spec), "%d:80", ntohs(a.sin_port));
	snprintf(want, sizeof(want), "uvm-vmm: cannot publish port 127.0.0.1:%d: it is taken\n", ntohs(a.sin_port));
	CHECK(publish_add("0:80") == NULL && publish_add(spec) == NULL);
	CHECK(strcmp(listen_quietly(-1), want) == 0);
}

static void
not_ours(void)
{
	CHECK(publish_add("192.0.2.1:0:80") == NULL);
	CHECK(strstr(listen_quietly(-1), "cannot publish port 192.0.2.1:0: ") != NULL);
}

static int results[2];

static void
earlier_run(void)
{
	char b[8];

	CHECK(publish_add("0:89") == NULL);
	CHECK(sscanf(listen_quietly(0), "uvm-vmm: port 127.0.0.1:%d -> 89\n", &host_port[SPLIT]) == 1);
	start_guest();
	CHECK(publish_start(dir, CID) == 0);
	__atomic_store_n(&ready, 1, __ATOMIC_RELAXED);
	int fd = dial(SPLIT);
	CHECK(read_all(fd, b, 5) && recv(fd, b, 1, 0) == 0);
	close(fd);
	msleep(50);
	CHECK(write(results[1], &host_port[SPLIT], sizeof(int)) == sizeof(int));
}

/* An earlier run's connections in TIME_WAIT don't hold the port. */
static void
used_before(void)
{
	char spec[64];
	int port;

	CHECK(pipe(results) == 0);
	in_child(earlier_run);
	CHECK(read(results[0], &port, sizeof(port)) == sizeof(port));
	snprintf(spec, sizeof(spec), "%d:80", port);
	CHECK(publish_add(spec) == NULL);
	listen_quietly(0);
}

static void
six(void)
{
	int fd = socket(AF_INET6, SOCK_STREAM, 0), port = 0, guest = 0;

	if (fd < 0) {
		printf("no IPv6 here\n");
		return;
	}
	CHECK(publish_add("[::1]:0:80") == NULL);
	CHECK(sscanf(listen_quietly(0), "uvm-vmm: port [::1]:%d -> %d\n", &port, &guest) == 2 && port > 0 && guest == 80);
}

/* A guest that never answers: the client is reset after BOOT_WAIT. */
static void
never(void)
{
	double start = now_s();
	char b;

	CHECK(publish_add("127.0.0.1:0:80") == NULL);
	CHECK(sscanf(listen_quietly(0), "uvm-vmm: port 127.0.0.1:%d -> 80\n", &host_port[ECHO]) == 1);
	start_guest();
	CHECK(publish_start(dir, CID) == 0);
	int fd = dial(ECHO);
	CHECK(recv(fd, &b, 1, 0) == -1 && errno == ECONNRESET);
	CHECK(now_s() - start > BOOT_WAIT / 1000.0 - 0.1 && now_s() - start < BOOT_WAIT / 1000.0 + 2 * scale);
	CHECK(NOW(calls) > 5 && NOW(calls) < 60);
}

static void
start(void)
{
	char spec[32], *text;
	int n, port, guest_port;

	for (port = FIRST; port < PORTS; port++) {
		snprintf(spec, sizeof(spec), "%s0:%d%s", port % 2 ? "" : "127.0.0.1:", port, port % 3 ? "" : "/tcp");
		CHECK(publish_add(spec) == NULL);
	}
	text = listen_quietly(0);
	for (port = FIRST; port < PORTS; port++, text += n)
		CHECK(sscanf(text, "uvm-vmm: port 127.0.0.1:%d -> %d\n%n", &host_port[port], &guest_port, &n) == 2 && guest_port == port);
	CHECK(*text == '\0');
	start_guest();
	CHECK(publish_start(dir, CID) == 0);
}

static void
test_waits_for_guest(void)
{
	int fd[100];
	char b[8];

	for (int i = 0; i < 100; i++) {
		fd[i] = dial(ECHO);
		CHECK(write_all(fd[i], "early", 5));
	}
	msleep(700);
	/* One of them tries for all. */
	CHECK(NOW(calls) > 3 && NOW(calls) < 25 && NOW(most_open) == 1);
	__atomic_store_n(&ready, 1, __ATOMIC_RELAXED);
	for (int i = 0; i < 100; i++) {
		CHECK(read_all(fd[i], b, 5) && memcmp(b, "early", 5) == 0);
		close(fd[i]);
	}
	CHECK(soon(&served[ECHO], 100));
}

struct job { int fd; uint64_t len; uint32_t seed; };

static void *
sender(void *arg)
{
	struct job *j = arg;

	CHECK(send_pattern(j->fd, j->len, j->seed));
	shutdown(j->fd, SHUT_WR);
	return (NULL);
}

static void
echo(uint64_t len, uint32_t seed)
{
	struct job j = { dial(ECHO), len, seed };
	pthread_t t;

	CHECK(pthread_create(&t, NULL, sender, &j) == 0);
	CHECK(read_pattern(j.fd, seed) == (int64_t)len);
	pthread_join(t, NULL);
	close(j.fd);
}

static void
test_both_ways(void)
{
	uint64_t len = (uint64_t)(200000000 / scale / scale);
	double t = now_s();
	int fd;
	char b[8];

	for (uint64_t n = 0; n < 3; n++)
		echo(n, 5);
	echo(len, 6);
	printf("echo of %.0f MB: %.0f MB/s each way\n", (double)len / 1e6, (double)len / 1e6 / (now_s() - t));
	fd = dial(ECHO);
	t = now_s();
	for (int i = 0; i < 2000; i++)
		CHECK(write_all(fd, "x", 1) && read_all(fd, b, 1));
	printf("round trip %.0f us\n", (now_s() - t) / 2000 * 1e6);
	close(fd);
	t = now_s();
	for (int i = 0; i < 300; i++) {
		fd = dial(ECHO);
		CHECK(write_all(fd, "x", 1) && read_all(fd, b, 1));
		close(fd);
	}
	printf("connection %.0f us\n", (now_s() - t) / 300 * 1e6);
	fd = dial(SPLIT);
	CHECK(read_all(fd, b, 5) && memcmp(b, "hello", 5) == 0 && recv(fd, b, 1, 0) == 0);
	close(fd);
}

static void
test_half_close(void)
{
	int64_t n;
	int fd = dial(COUNT);

	CHECK(send_pattern(fd, 1000000, 1));
	shutdown(fd, SHUT_WR);
	CHECK(read_all(fd, &n, sizeof(n)) && n == 1000000 && recv(fd, &n, 1, 0) == 0);
	close(fd);
	/* The server's end first */
	fd = dial(END_FIRST);
	CHECK(read_pattern(fd, 3) == 100000);
	msleep(1200);
	CHECK(send_pattern(fd, 1000000, 1));
	close(fd);
	CHECK(soon(&served[END_FIRST], 1));
}

static void
test_refused(void)
{
	char b;
	int fd;

	for (int i = 0; i < 20; i++) {
		double t = now_s();

		fd = dial(i % 2 ? NONE : OLD_AGENT);
		if (i % 4 < 2)
			(void)send(fd, "hello", 5, MSG_NOSIGNAL);
		CHECK(recv(fd, &b, 1, 0) == -1 && errno == ECONNRESET && now_s() - t < 0.5 * scale);
		close(fd);
	}
	fd = dial(SILENT);
	CHECK(recv(fd, &b, 1, 0) == -1 && errno == ECONNRESET);
	close(fd);
}

static void
test_guest_resets(void)
{
	char b[4] = "";
	int fd = dial(RESET), i;

	CHECK(write_all(fd, "x", 1) && read_all(fd, b, 3) && strcmp(b, "bye") == 0);
	CHECK(recv(fd, b, 1, 0) == 0);
	/* What still comes finds nobody. */
	for (i = 0; i < 500 && send(fd, "more", 4, MSG_NOSIGNAL) == 4; i++)
		msleep(10);
	CHECK(i > 0 && i < 500);
	close(fd);
}

static void
test_client_resets(void)
{
	static char data[65536];
	int before = NOW(served[DEAF]), fd;

	/* While the guest takes nothing */
	fd = dial(DEAF);
	fcntl(fd, F_SETFL, O_NONBLOCK);
	for (int i = 0; i < 20; i++, msleep(10))
		while (send(fd, data, sizeof(data), MSG_NOSIGNAL) > 0)
			;
	hang_up_hard(fd);
	CHECK(soon(&served[DEAF], before + 1));
	/* and while it sends */
	before = NOW(served[SOURCE]);
	fd = dial(SOURCE);
	CHECK(read_all(fd, data, 100));
	hang_up_hard(fd);
	CHECK(soon(&served[SOURCE], before + 1));
}

/* Neither side has to take anything, and what is on its way stays limited. */
static void
test_slow_readers(void)
{
	static char data[65536];
	uint64_t sent = 0;
	ssize_t n;
	int fd = dial(SOURCE), hold;

	msleep(500);
	CHECK(cpu_used() < 0.1);
	CHECK(read_pattern(fd, 2) == 3000000);
	close(fd);

	hold = dial(HOLD);
	fcntl(hold, F_SETFL, O_NONBLOCK);
	for (int i = 0, still = 0; still < 20; i++, still++, msleep(10)) {
		CHECK(i < 1000);
		while ((n = send(hold, data, sizeof(data), MSG_NOSIGNAL)) > 0) {
			sent += (uint64_t)n;
			still = 0;
		}
	}
	printf("a server that doesn't read: %.1f MB on their way\n", (double)sent / 1e6);
	CHECK(sent < 60000000);
	__atomic_store_n(&reads, true, __ATOMIC_RELAXED);
	shutdown(hold, SHUT_WR);
	fcntl(hold, F_SETFL, 0);
	CHECK(recv(hold, data, 1, 0) == 0 && NOW(counted) == sent);
	close(hold);
}

static void *
one_of_many(void *arg)
{
	uint32_t i = (uint32_t)(uintptr_t)arg;

	echo(20000 + i * 7, i);
	return (NULL);
}

static void
test_many(void)
{
	int n = (int)(600 / scale), idle[50];
	pthread_attr_t small;
	pthread_t t[600];
	char b;

	pthread_attr_init(&small);
	pthread_attr_setstacksize(&small, 256 * 1024);
	for (int i = 0; i < 50; i++)
		idle[i] = dial(ECHO);
	for (int i = 0; i < n; i++)
		CHECK(pthread_create(&t[i], &small, one_of_many, (void *)(uintptr_t)i) == 0);
	for (int i = 0; i < n; i++)
		pthread_join(t[i], NULL);
	for (int i = 0; i < 50; i++) {
		CHECK(write_all(idle[i], "x", 1) && read_all(idle[i], &b, 1));
		close(idle[i]);
	}
	CHECK(soon(&open_now, 0));
}

/* More clients than are served at once: the rest waits its turn. */
static void
test_too_many(void)
{
	int fd[900], n = scale > 1 ? 0 : 900;
	char b;

	for (int i = 0; i < n; i++) {
		fd[i] = dial(ECHO);
		CHECK(write_all(fd[i], "x", 1));
	}
	for (int i = 0; i < n; i++) {
		CHECK(read_all(fd[i], &b, 1));
		close(fd[i]);
	}
	CHECK(soon(&open_now, 0));
}

/* With no file left, clients wait, and the thread doesn't spin. */
static void
test_no_files(void)
{
	struct rlimit old, low;
	int fd[4], hog[1100], n = 0;
	char b;

	CHECK(getrlimit(RLIMIT_NOFILE, &old) == 0);
	for (int i = 0; i < 4; i++)
		fd[i] = socket(AF_INET, SOCK_STREAM, 0);
	low = old;
	low.rlim_cur = 1024;
	CHECK(setrlimit(RLIMIT_NOFILE, &low) == 0);
	while (n < 1100 && (hog[n] = dup(0)) >= 0)
		n++;
	CHECK(n < 1100);
	for (int i = 0; i < 4; i++) {
		struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((uint16_t)host_port[ECHO]) };

		a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
		CHECK(connect(fd[i], (struct sockaddr *)&a, sizeof(a)) == 0 && write_all(fd[i], "x", 1));
	}
	CHECK(cpu_used() < 0.1);
	while (n > 0)
		close(hog[--n]);
	CHECK(setrlimit(RLIMIT_NOFILE, &old) == 0);
	for (int i = 0; i < 4; i++) {
		CHECK(read_all(fd[i], &b, 1));
		close(fd[i]);
	}
}

int
main(void)
{
	if (getenv("TEST_SCALE") != NULL)
		scale = atof(getenv("TEST_SCALE"));
	signal(SIGPIPE, SIG_IGN);
	snprintf(dir, sizeof(dir), "/tmp/test_publish.XXXXXX");
	CHECK(mkdtemp(dir) != NULL);
	RUN(test_options());
	RUN(in_child(taken));
	RUN(in_child(not_ours));
	RUN(in_child(used_before));
	RUN(in_child(six));
	RUN(in_child(never));
	start();
	RUN(test_waits_for_guest());
	RUN(test_both_ways());
	RUN(test_half_close());
	RUN(test_refused());
	RUN(test_guest_resets());
	RUN(test_client_resets());
	RUN(test_slow_readers());
	RUN(test_many());
	RUN(test_too_many());
	RUN(test_no_files());
	char path[128];
	snprintf(path, sizeof(path), "%s/connect", dir);
	unlink(path);
	rmdir(dir);
	puts("test_publish: ok");
	return (0);
}
