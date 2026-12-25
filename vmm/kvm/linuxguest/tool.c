// The part of the Linux guest checks that busybox lacks; the same program runs
// in the guest and on the host. All but speed and ticks also works on macOS.
//
//   tool serve ADDRESS                     echo server, one process per connection
//   tool reflect ADDRESS                   connect, then send back what comes
//   tool echo ADDRESS BYTES [CONNECTIONS]  send data, compare what comes back
//   tool trips ADDRESS COUNT               one byte there and back, COUNT times
//   tool calls ADDRESS COUNT               a new connection each time, 100 bytes there and back
//   tool refused ADDRESS                   a connection that is made and reset at once
//   tool speed FILE BLOCK MEGABYTES [r]    reads past the cache, in order or at random
//   tool files FILE SECONDS                writes, reads, maps and cuts a file at random and compares it with a copy
//   tool tsc                               the TSC's rate against CLOCK_MONOTONIC
//   tool ticks SECONDS                     sleeps and signals on every CPU at once
//
// ADDRESS: tcp:HOST:PORT, tcp6:HOST:PORT, vsock:CID:PORT, unix:PATH, unix:PATH!LINE (LINE is
// sent first), file:PATH (a terminal, put in raw mode)
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/vm_sockets.h>
#include <sched.h>
#else
#define AF_VSOCK 40
struct sockaddr_vm {
	unsigned char svm_len, svm_family;
	unsigned short svm_reserved;
	unsigned svm_port, svm_cid;
};
#endif

static void die(const char *what, const char *arg)
{
	fprintf(stderr, "%s %s: %s\n", what, arg, strerror(errno));
	exit(1);
}

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

union address {
	struct sockaddr sa;
	struct sockaddr_in in;
	struct sockaddr_in6 in6;
	struct sockaddr_un un;
	struct sockaddr_vm vm;
};

static int open_address(const char *text, bool listening)
{
	char copy[256], *line = NULL, *a, *b;
	union address u = { 0 };
	socklen_t len;
	int fd;

	snprintf(copy, sizeof(copy), "%s", text);
	if (!(a = strchr(copy, ':')))
		die("not an address", text);
	*a++ = 0;
	if (!strcmp(copy, "file")) {
		struct termios t;
		if ((fd = open(a, O_RDWR | O_NOCTTY)) < 0)
			die("open", a);
		if (!tcgetattr(fd, &t)) {
			cfmakeraw(&t);
			tcsetattr(fd, TCSANOW, &t);
		}
		return fd;
	}
	if (!strcmp(copy, "unix")) {
		if ((line = strchr(a, '!')))
			*line++ = 0;
		u.un.sun_family = AF_UNIX;
		snprintf(u.un.sun_path, sizeof(u.un.sun_path), "%s", a);
		len = sizeof(u.un);
		if (listening)
			unlink(a);
	} else {
		if (!(b = strrchr(a, ':')))
			die("no port in", text);
		*b++ = 0;
		if (!strcmp(copy, "tcp")) {
			u.in.sin_family = AF_INET;
			u.in.sin_port = htons((uint16_t)atoi(b));
			inet_pton(AF_INET, a, &u.in.sin_addr);
			len = sizeof(u.in);
		} else if (!strcmp(copy, "tcp6")) {
			u.in6.sin6_family = AF_INET6;
			u.in6.sin6_port = htons((uint16_t)atoi(b));
			inet_pton(AF_INET6, a, &u.in6.sin6_addr);
			len = sizeof(u.in6);
		} else {
			u.vm.svm_family = AF_VSOCK;
			u.vm.svm_cid = (unsigned)strtoul(a, NULL, 0);
			u.vm.svm_port = (unsigned)atoi(b);
			len = sizeof(u.vm);
		}
	}
	if ((fd = socket(u.sa.sa_family, SOCK_STREAM, 0)) < 0)
		die("socket", text);
	if (listening) {
		int on = 1;
		setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
		if (bind(fd, &u.sa, len) || listen(fd, 64))
			die("listen", text);
		return fd;
	}
	double end = now() + 10;
	while (connect(fd, &u.sa, len)) {
		if (now() > end || (errno != ECONNREFUSED && errno != ENOENT && errno != ECONNRESET && errno != EAGAIN &&
		    errno != ETIMEDOUT))
			die("connect", text);
		close(fd);
		usleep(50000);
		fd = socket(u.sa.sa_family, SOCK_STREAM, 0);
	}
	if (line && dprintf(fd, "%s\n", line) < 0)
		die("write", text);
	return fd;
}

static void write_all(int fd, const uint8_t *p, size_t n)
{
	while (n) {
		ssize_t k = write(fd, p, n);
		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			die("write", "");
		p += k;
		n -= (size_t)k;
	}
}

static void reflect(int fd)
{
	static uint8_t buf[65536];
	ssize_t k;
	while ((k = read(fd, buf, sizeof(buf))) > 0)
		write_all(fd, buf, (size_t)k);
	shutdown(fd, SHUT_WR);
}

static void serve(const char *address)
{
	int fd = open_address(address, true);
	signal(SIGCHLD, SIG_IGN);
	for (;;) {
		int c = accept(fd, NULL, NULL);
		if (c < 0)
			continue;
		if (fork() == 0) {
			close(fd);
			reflect(c);
			_exit(0);
		}
		close(c);
	}
}

static uint8_t pattern(uint64_t seed, uint64_t at)
{
	uint64_t x = (at >> 3) + seed * 0x9e3779b97f4a7c15ull;
	x = (x ^ x >> 30) * 0xbf58476d1ce4e5b9ull;
	x = (x ^ x >> 27) * 0x94d049bb133111ebull;
	return (uint8_t)((x ^ x >> 31) >> (at & 7) * 8);
}

static void echo_one(const char *address, uint64_t total, uint64_t seed)
{
	static uint8_t out[65536], in[65536];
	int fd = open_address(address, false);
	bool terminal = isatty(fd);
	uint64_t sent = 0, got = 0;
	double quiet = now();
	/* A terminal has no flow control in the kernel's line discipline once the
	   reader falls behind, so only this much is ever on its way. */
	uint64_t window = terminal ? 2048 : UINT64_MAX;

	fcntl(fd, F_SETFL, O_NONBLOCK);
	while (got < total) {
		struct pollfd p = { fd, POLLIN, 0 };
		if (sent < total && sent - got < window)
			p.events |= POLLOUT;
		poll(&p, 1, 1000);
		if (p.revents & POLLOUT) {
			size_t n = sizeof(out);
			if (n > total - sent)
				n = total - sent;
			if (n > window - (sent - got))
				n = window - (sent - got);
			for (size_t i = 0; i < n; i++)
				out[i] = pattern(seed, sent + i);
			ssize_t k = write(fd, out, n);
			if (k > 0)
				sent += (uint64_t)k;
			else if (k < 0 && errno != EAGAIN)
				die("write", address);
			if (sent == total && !terminal)
				shutdown(fd, SHUT_WR);
		}
		if (p.revents & (POLLIN | POLLHUP | POLLERR)) {
			ssize_t k = read(fd, in, sizeof(in));
			if (k == 0 || (k < 0 && errno != EAGAIN)) {
				fprintf(stderr, "connection ended after %llu of %llu bytes (%s)\n",
				    (unsigned long long)got, (unsigned long long)total, k ? strerror(errno) : "closed");
				exit(1);
			}
			for (ssize_t i = 0; i < k; i++, got++)
				if (in[i] != pattern(seed, got)) {
					fprintf(stderr, "byte %llu of %llu is wrong\n",
					    (unsigned long long)got, (unsigned long long)total);
					exit(1);
				}
			if (k > 0)
				quiet = now();
		}
		if (now() - quiet > 15) {
			fprintf(stderr, "nothing for 15 s; sent %llu, got %llu of %llu bytes\n",
			    (unsigned long long)sent, (unsigned long long)got, (unsigned long long)total);
			exit(1);
		}
	}
	if (!terminal) {
		struct pollfd p = { fd, POLLIN, 0 };
		if (poll(&p, 1, 10000) != 1 || read(fd, in, 1) != 0) {
			fprintf(stderr, "no end of stream after the last byte\n");
			exit(1);
		}
	}
}

static void echo(const char *address, uint64_t total, int connections)
{
	double start = now();
	int bad = 0, status;
	for (int i = 0; i < connections; i++)
		if (fork() == 0) {
			echo_one(address, total, (uint64_t)i + 1);
			exit(0);
		}
	while (wait(&status) > 0)
		bad += status != 0;
	double s = now() - start;
	printf("%d x %llu bytes there and back in %.0f ms, %.1f MB/s", connections,
	    (unsigned long long)total, s * 1000, (double)total * connections * 2 / s / 1e6);
	if (bad)
		printf(", %d connections failed", bad);
	printf("\n");
	exit(bad != 0);
}

static int compare_times(const void *a, const void *b)
{
	double x = *(const double *)a, y = *(const double *)b;
	return x < y ? -1 : x > y;
}

static void print_times(const char *what, double *took, int count)
{
	qsort(took, (size_t)count, sizeof(*took), compare_times);
	printf("%d %s, us: median %.0f, 99%% %.0f, longest %.0f\n", count, what, took[count / 2] * 1e6,
	    took[count * 99 / 100] * 1e6, took[count - 1] * 1e6);
}

static void trips(const char *address, int count, bool connect_each)
{
	double *took = calloc((size_t)count, sizeof(*took));
	int fd = connect_each ? -1 : open_address(address, false);
	size_t size = connect_each ? 100 : 1;

	for (int i = 0; i < count; i++) {
		uint8_t out[100], in[100];
		size_t got = 0;
		double start = now();
		if (connect_each)
			fd = open_address(address, false);
		for (size_t k = 0; k < size; k++)
			out[k] = pattern((uint64_t)i, k);
		write_all(fd, out, size);
		while (got < size) {
			ssize_t k = read(fd, in + got, size - got);
			if (k <= 0)
				die("read", address);
			got += (size_t)k;
		}
		if (memcmp(in, out, size))
			die("wrong bytes from", address);
		if (connect_each)
			close(fd);
		took[i] = now() - start;
	}
	print_times(connect_each ? "connections" : "round trips", took, count);
}

static void refused(const char *address)
{
	int fd = open_address(address, false);
	char c;
	if (read(fd, &c, 1) != -1 || errno != ECONNRESET)
		die("no reset from", address);
	printf("reset\n");
}

static void wrong(const char *path, const char *how, size_t at)
{
	fprintf(stderr, "%s: wrong at %zu, read by %s\n", path, at, how);
	exit(1);
}

static void files(const char *path, double seconds)
{
	enum { MOST = 3 << 20, PIECE = 200000 };
	int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644), again;
	unsigned char *copy = calloc(1, MOST), *buf = malloc(PIECE);
	double end = now() + seconds;
	size_t size = 0, most = 0;
	long n = 0;

	srand((unsigned)getpid());
	for (; now() < end; n++) {
		size_t at = (size_t)rand() % MOST, len = 1 + (size_t)rand() % (rand() % 4 ? 5000 : PIECE);
		int what = rand() % 16;

		if (fd < 0)
			die("open", path);
		if (len > MOST - at)
			len = MOST - at;
		if (what < 6) {
			for (size_t i = 0; i < len; i++)
				buf[i] = (unsigned char)rand();
			memcpy(copy + at, buf, len);
			if (pwrite(fd, buf, len, (off_t)at) != (ssize_t)len)
				die("write", path);
			if (at + len > size)
				size = at + len;
		} else if (what < 12) {
			ssize_t want = at >= size ? 0 : (ssize_t)(at + len > size ? size - at : len);
			if (pread(fd, buf, len, (off_t)at) != want)
				die("short read of", path);
			if (memcmp(buf, copy + at, (size_t)want))
				wrong(path, "read", at);
		} else if (what == 12) {
			if (ftruncate(fd, (off_t)at))
				die("truncate", path);
			if (at < size)
				memset(copy + at, 0, size - at);
			size = at;
		} else if (what == 13 && size > 0) {
			unsigned char *map = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
			if (map == MAP_FAILED)
				die("mmap", path);
			at %= size;
			if (len > size - at)
				len = size - at;
			if (memcmp(map + at, copy + at, len))
				wrong(path, "mapping", at);
			memset(map + at, n & 255, len);
			memset(copy + at, n & 255, len);
			munmap(map, size);
		} else if (what == 14) {
			if (fsync(fd) || close(fd))
				die("fsync", path);
			fd = open(path, O_RDWR);
		} else if (n % 5 == 0) {
#ifdef __linux__
			again = open(path, O_RDONLY | O_DIRECT);
#else
			if ((again = open(path, O_RDONLY)) >= 0)
				fcntl(again, F_NOCACHE, 1);
#endif
			if (again >= 0) {
				void *block;
				if (posix_memalign(&block, 4096, 65536))
					exit(1);
				ssize_t got = pread(again, block, 65536, (off_t)(at & ~4095ul));
				at &= ~4095ul;
				if (got > 0 && memcmp(block, copy + at, (size_t)got))
					wrong(path, "a direct read", at);
				free(block);
				close(again);
			}
		}
		if (size > most)
			most = size;
	}
	struct stat st;
	if (fstat(fd, &st) || (size_t)st.st_size != size)
		die("wrong size of", path);
	printf("%ld operations on up to %zu bytes\n", n, most);
}

#ifdef __linux__
static void speed(const char *path, size_t block, uint64_t megabytes, bool random)
{
	int fd = open(path, O_RDONLY | O_DIRECT), count = (int)((megabytes << 20) / block);
	double *took = calloc((size_t)count, sizeof(*took)), start = now();
	uint64_t x = 1;
	void *buf;

	if (fd < 0 || posix_memalign(&buf, 4096, block))
		die("open", path);
	for (int i = 0; i < count; i++) {
		x = x * 6364136223846793005ull + 1442695040888963407ull;
		uint64_t at = random ? (x >> 33) % (uint64_t)count : (uint64_t)i;
		double t = now();
		if (pread(fd, buf, block, (off_t)(at * block)) != (ssize_t)block)
			die("read", path);
		took[i] = now() - t;
	}
	printf("%zu bytes %s: %.0f MB/s, ", block, random ? "at random" : "in order", (double)count * (double)block / (now() - start) / 1e6);
	print_times("reads", took, count);
}

static void ticks(double seconds)
{
	int cpus = (int)sysconf(_SC_NPROCESSORS_ONLN), bad = 0, status;
	for (int c = 0; c < cpus; c++)
		if (fork() == 0) {
			cpu_set_t set;
			CPU_ZERO(&set);
			CPU_SET(c, &set);
			sched_setaffinity(0, sizeof(set), &set);
			double start = now(), worst = 0;
			int n = 0;
			while (now() - start < seconds) {
				double t = now();
				struct timespec ts = { 0, 2000000 };
				nanosleep(&ts, NULL);
				t = now() - t;
				if (t < 0.002)
					exit(2);
				if (t > worst)
					worst = t;
				n++;
			}
			fprintf(stderr, "cpu %d: %d sleeps of 2 ms, longest %.1f ms\n", c, n, worst * 1000);
			exit(worst > 1);
		}
	while (wait(&status) > 0)
		bad += status != 0;
	exit(bad != 0);
}
#endif

static uint64_t tsc(void)
{
	uint32_t lo, hi;
	__asm__ volatile("lfence; rdtsc" : "=a"(lo), "=d"(hi));
	return (uint64_t)hi << 32 | lo;
}

int main(int argc, char **argv)
{
	signal(SIGPIPE, SIG_IGN);
	const char *what = argc > 1 ? argv[1] : "";
	if (argc == 3 && !strcmp(what, "serve"))
		serve(argv[2]);
	if (argc == 3 && !strcmp(what, "reflect")) {
		reflect(open_address(argv[2], false));
		return 0;
	}
	if (argc >= 4 && !strcmp(what, "echo"))
		echo(argv[2], strtoull(argv[3], NULL, 0), argc > 4 ? atoi(argv[4]) : 1);
	if (argc == 4 && (!strcmp(what, "trips") || !strcmp(what, "calls"))) {
		trips(argv[2], atoi(argv[3]), what[0] == 'c');
		return 0;
	}
	if (argc == 3 && !strcmp(what, "refused")) {
		refused(argv[2]);
		return 0;
	}
	if (argc == 4 && !strcmp(what, "files")) {
		files(argv[2], atof(argv[3]));
		return 0;
	}
#ifdef __linux__
	if (argc >= 5 && !strcmp(what, "speed")) {
		speed(argv[2], strtoul(argv[3], NULL, 0), strtoull(argv[4], NULL, 0), argc > 5);
		return 0;
	}
	if (argc == 3 && !strcmp(what, "ticks"))
		ticks(atof(argv[2]));
#endif
	if (!strcmp(what, "tsc")) {
		double t0 = now();
		uint64_t a = tsc();
		usleep(300000);
		uint64_t b = tsc();
		printf("%.0f\n", (double)(b - a) / (now() - t0) / 1000);
		return 0;
	}
	fprintf(stderr, "tool serve|reflect|echo|trips|calls|refused|files|speed|tsc|ticks ...\n");
	return 2;
}
