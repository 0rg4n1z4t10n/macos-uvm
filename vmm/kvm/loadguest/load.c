// Load for a VM that has every device. Process 1 of the guest, and on the host
// the program that makes the disks and judges what is on them afterwards.
//
//   load image FILE DISK WORKERS SECTORS         writes the first contents
//   load check FILE DISK WORKERS SECTORS < LOG   compares FILE with what the guest said about it
//
// Each worker has SECTORS sectors of a disk to itself, with 64 between them that
// nobody writes. Every sector says which disk, place and write it is from, and
// where write N goes follows from N, so LOG only has to name the last flushes:
//   flushed DISK WORKER N   a flush after write N completed
//   ended DISK WORKER N     the same, and there were no more writes
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/vm_sockets.h>
#include <net/if.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define SECTOR 512u
#define GAP 64u
#define MOST 256u
#define PER_FLUSH 16u
#define MAX_DISKS 16
#define MAX_WORKERS 16

static void fail(const char *format, ...)
{
	char line[400];
	va_list a;
	va_start(a, format);
	vsnprintf(line, sizeof(line), format, a);
	va_end(a);
	fprintf(stderr, "%s\n", line);
	exit(1);
}

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static uint32_t mix(uint32_t x)
{
	x = (x ^ x >> 16) * 0x45d9f3bu;
	x = (x ^ x >> 16) * 0x45d9f3bu;
	return x ^ x >> 16;
}

struct label { uint32_t magic, disk, sector, write; };

static void fill(uint32_t *p, uint32_t disk, uint32_t sector, uint32_t write)
{
	struct label l = { 0x44414f4c, disk, sector, write };
	uint32_t x = mix(disk << 28 ^ sector) + mix(write);
	memcpy(p, &l, sizeof(l));
	for (uint32_t i = 4; i < SECTOR / 4; i++)
		p[i] = x += 0x9e3779b9u;
}

static bool genuine(const uint32_t *p, uint32_t disk, uint32_t sector, uint32_t *write)
{
	uint32_t want[SECTOR / 4];
	*write = ((const struct label *)p)->write;
	fill(want, disk, sector, *write);
	return memcmp(p, want, SECTOR) == 0;
}

static const char *describe(const uint32_t *p)
{
	static char text[100];
	const struct label *l = (const struct label *)p;
	snprintf(text, sizeof(text), "magic %#x disk %u sector %u write %u", l->magic, l->disk, l->sector, l->write);
	return text;
}

static uint32_t first_of(uint32_t worker, uint32_t sectors) { return GAP + worker * (sectors + GAP); }

/* Where a worker's write N goes, from its first sector. */
static void place(uint32_t disk, uint32_t worker, uint32_t n, uint32_t sectors, uint32_t *at, uint32_t *count)
{
	uint32_t a = mix(n * 1024 + worker * 32 + disk), b = mix(a + 1), c = mix(a + 2);
	*count = 1 + b % (a % 4 == 0 ? MOST : 16);
	*at = c % (sectors - *count + 1);
}

/* The host's side */

static int make_image(const char *path, uint32_t disk, uint32_t workers, uint32_t sectors)
{
	uint32_t total = first_of(workers, sectors), block[SECTOR / 4];
	FILE *f = fopen(path, "w");
	if (!f)
		fail("%s: %s", path, strerror(errno));
	for (uint32_t s = 0; s < total; s++) {
		fill(block, disk, s, 0);
		if (fwrite(block, SECTOR, 1, f) != 1)
			fail("%s: %s", path, strerror(errno));
	}
	if (fclose(f))
		fail("%s: %s", path, strerror(errno));
	return 0;
}

static int check_image(const char *path, uint32_t disk, uint32_t workers, uint32_t sectors)
{
	uint32_t total = first_of(workers, sectors), said[MAX_WORKERS] = { 0 }, newer = 0, bad = 0, writes = 0;
	uint32_t *safe = calloc(total, sizeof(*safe)), block[SECTOR / 4];
	bool ended[MAX_WORKERS] = { false };
	char line[4096];
	FILE *f = fopen(path, "r");
	struct stat st;

	if (!f || fstat(fileno(f), &st))
		fail("%s: %s", path, strerror(errno));
	if (st.st_size != (off_t)total * SECTOR)
		fail("%s: %lld bytes instead of %lld", path, (long long)st.st_size, (long long)total * SECTOR);
	while (fgets(line, sizeof(line), stdin)) {
		uint32_t d, w, n;
		char end = 0, *at;
		bool last = !strncmp(line, "ended ", 6);
		if (!last && strncmp(line, "flushed ", 8))
			continue;
		/* A VMM that is killed may leave half a line. */
		at = strchr(line, ' ');
		if (sscanf(at, "%u %u %u%c", &d, &w, &n, &end) != 4 || (end != '\n' && end != '\r') || d != disk || w >= workers)
			continue;
		if (n > said[w])
			said[w] = n;
		ended[w] |= last;
	}
	for (uint32_t w = 0; w < workers; w++) {
		writes += said[w];
		for (uint32_t n = 1; n <= said[w]; n++) {
			uint32_t at, count;
			place(disk, w, n, sectors, &at, &count);
			for (uint32_t i = 0; i < count; i++)
				safe[first_of(w, sectors) + at + i] = n;
		}
	}
	for (uint32_t s = 0; s < total; s++) {
		uint32_t n, w = s < GAP ? workers : (s - GAP) / (sectors + GAP), at, count;
		const char *what = NULL;
		if (fread(block, SECTOR, 1, f) != 1)
			fail("%s: cannot read sector %u", path, s);
		if (!genuine(block, disk, s, &n))
			what = "is not anything that was written there";
		else if (n < safe[s])
			what = "lost a write that was flushed";
		else if (n > safe[s]) {
			uint32_t mine = w < workers ? s - first_of(w, sectors) : sectors;
			if (mine >= sectors)
				what = "was written, which nobody did";
			else {
				place(disk, w, n, sectors, &at, &count);
				if (mine < at || mine >= at + count)
					what = "holds a write that went elsewhere";
				else if (ended[w])
					what = "holds a write after the last one";
			}
			newer++;
		}
		if (what && bad++ < 5)
			fprintf(stderr, "%s: sector %u %s: %s; the last flushed write there is %u\n", path, s, what, describe(block), safe[s]);
	}
	if (bad)
		fail("%s: %u bad sectors", path, bad);
	printf("%u flushed writes, %u sectors newer\n", writes, newer);
	return 0;
}

/* The guest's side */

static char command_line[4096];

static const char *option(const char *name, const char *otherwise)
{
	static char values[24][128];
	static int next;
	char key[32], *at, *to = values[next++ % 24];
	snprintf(key, sizeof(key), " uvm.%s=", name);
	if (!(at = strstr(command_line, key)))
		return otherwise;
	at += strlen(key);
	snprintf(to, 128, "%.*s", (int)strcspn(at, " \n"), at);
	return *to ? to : otherwise;
}

static uint32_t number(const char *name, uint32_t otherwise)
{
	const char *v = option(name, NULL);
	return v ? (uint32_t)strtoul(v, NULL, 0) : otherwise;
}

/* One write, so that lines of several processes don't mix. */
static void say(const char *format, ...)
{
	char line[2000];
	va_list a;
	va_start(a, format);
	int n = vsnprintf(line, sizeof(line) - 1, format, a);
	va_end(a);
	if (n > (int)sizeof(line) - 2)
		n = (int)sizeof(line) - 2;
	line[n++] = '\n';
	(void)!write(STDOUT_FILENO, line, (size_t)n);
}

static void put(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY);
	(void)!write(fd, text, strlen(text));
	close(fd);
}

static void load_modules(void)
{
	char name[100], path[120];
	FILE *f = fopen("/mod/order", "r");
	while (f && fscanf(f, "%99s", name) == 1) {
		snprintf(path, sizeof(path), "/mod/%s", name);
		int fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0 || (syscall(SYS_finit_module, fd, "", 0) && errno != EEXIST))
			say("module %s: %s", name, strerror(errno));
		close(fd);
	}
	if (f)
		fclose(f);
}

static void network_up(const char *address)
{
	struct ifreq r = { .ifr_name = "eth0" };
	struct sockaddr_in *in = (struct sockaddr_in *)&r.ifr_addr;
	int fd = socket(AF_INET, SOCK_DGRAM, 0);

	for (int i = 0; i < 200 && ioctl(fd, SIOCGIFFLAGS, &r); i++)
		usleep(50000);
	in->sin_family = AF_INET;
	inet_pton(AF_INET, address, &in->sin_addr);
	if (ioctl(fd, SIOCSIFADDR, &r))
		say("address %s: %s", address, strerror(errno));
	inet_pton(AF_INET, "255.255.255.0", &in->sin_addr);
	ioctl(fd, SIOCSIFNETMASK, &r);
	r.ifr_flags = IFF_UP | IFF_RUNNING;
	ioctl(fd, SIOCSIFFLAGS, &r);
	close(fd);
}

static char disk_path[MAX_DISKS][64];

/* The drivers name disks in any order, so ask each which one it is. */
static uint32_t find_disks(uint32_t wanted)
{
	uint32_t found = 0;
	for (double end = now() + 20; found < wanted && now() < end; usleep(20000)) {
		DIR *d = opendir("/sys/block");
		struct dirent *e;
		found = 0;
		while (d && (e = readdir(d))) {
			uint32_t block[SECTOR / 4], write;
			char path[64];
			if (strncmp(e->d_name, "vd", 2) && strncmp(e->d_name, "sd", 2))
				continue;
			snprintf(path, sizeof(path), "/dev/%.20s", e->d_name);
			int fd = open(path, O_RDONLY | O_CLOEXEC);
			uint32_t nr = MAX_DISKS;
			if (fd >= 0 && pread(fd, block, SECTOR, 0) == SECTOR)
				nr = block[1];
			if (nr < MAX_DISKS && genuine(block, nr, 0, &write)) {
				strcpy(disk_path[nr], path);
				found++;
			}
			if (fd >= 0)
				close(fd);
		}
		if (d)
			closedir(d);
	}
	return found;
}

static struct shared {
	uint64_t writes, bytes, flushes, slowest_us;
	bool go;
} *shared;

#define COUNT(field, n) (void)__atomic_fetch_add(&shared->field, (uint64_t)(n), __ATOMIC_RELAXED)

/* Writes, reads back and flushes; until SECONDS are over, or for ever if they are negative. */
static void work(uint32_t disk, uint32_t worker, uint32_t sectors, double seconds, bool tell)
{
	uint32_t first = first_of(worker, sectors), n = 0, *have = calloc(sectors, sizeof(*have)), *buf;
	bool direct = worker % 2 == 0;
	int fd = open(disk_path[disk], O_RDWR | (direct ? O_DIRECT : 0));
	double end = now() + seconds;

	if (fd < 0 || !have || posix_memalign((void **)&buf, 4096, MOST * SECTOR))
		fail("%s: %s", disk_path[disk], strerror(errno));
	do {
		uint32_t at, count, got;
		for (uint32_t i = 0; i < PER_FLUSH; i++) {
			place(disk, worker, ++n, sectors, &at, &count);
			for (uint32_t k = 0; k < count; k++) {
				fill(buf + k * SECTOR / 4, disk, first + at + k, n);
				have[at + k] = n;
			}
			double start = now();
			if (pwrite(fd, buf, count * SECTOR, (off_t)(first + at) * SECTOR) != (ssize_t)(count * SECTOR))
				fail("%s: write %u of worker %u: %s", disk_path[disk], n, worker, strerror(errno));
			uint64_t us = (uint64_t)((now() - start) * 1e6);
			if (us > shared->slowest_us)
				shared->slowest_us = us;
			COUNT(writes, 1);
			COUNT(bytes, count * SECTOR);
			if (i % 3)
				continue;
			place(disk, worker, mix(n), sectors, &at, &count);
			if (pread(fd, buf, count * SECTOR, (off_t)(first + at) * SECTOR) != (ssize_t)(count * SECTOR))
				fail("%s: read in worker %u: %s", disk_path[disk], worker, strerror(errno));
			for (uint32_t k = 0; k < count; k++)
				if (!genuine(buf + k * SECTOR / 4, disk, first + at + k, &got) || got != have[at + k])
					fail("%s sector %u: read %s instead of write %u", disk_path[disk], first + at + k,
					    describe(buf + k * SECTOR / 4), have[at + k]);
		}
		if (fdatasync(fd))
			fail("%s: flush: %s", disk_path[disk], strerror(errno));
		COUNT(flushes, 1);
		if (!direct)
			posix_fadvise(fd, 0, 0, POSIX_FADV_DONTNEED);
		if (tell && (seconds < 0 || now() < end))
			say("flushed %u %u %u", disk, worker, n);
	} while (seconds < 0 || now() < end);
	say("ended %u %u %u", disk, worker, n);
}

static void wait_for_go(void)
{
	while (!__atomic_load_n(&shared->go, __ATOMIC_ACQUIRE))
		usleep(1000);
}

static void all_disks(uint32_t disks, uint32_t workers, uint32_t sectors, double seconds, bool tell)
{
	int status, bad = 0;
	for (uint32_t d = 0; d < disks; d++)
		for (uint32_t w = 0; w < workers; w++)
			if (fork() == 0) {
				work(d, w, sectors, seconds, tell);
				exit(0);
			}
	while (wait(&status) > 0)
		bad += status != 0;
	printf("%llu writes, %.0f MB, %llu flushes, slowest write %.0f ms", (unsigned long long)shared->writes,
	    (double)shared->bytes / 1e6, (unsigned long long)shared->flushes, (double)shared->slowest_us / 1000);
	exit(bad != 0);
}

static void random_numbers(double seconds)
{
	uint8_t buf[256], zero[256] = { 0 };
	uint64_t total = 0;
	int fd = open("/dev/hwrng", O_RDONLY);
	for (double end = now() + seconds; total == 0 || now() < end; total += sizeof(buf)) {
		if (read(fd, buf, sizeof(buf)) != sizeof(buf) || !memcmp(buf, zero, sizeof(buf)))
			fail("hwrng: %s after %llu bytes", strerror(errno), (unsigned long long)total);
		if (seconds > 1)
			usleep(2000);
	}
	printf("%llu bytes", (unsigned long long)total);
	exit(0);
}

static struct check { char name[20], output[32]; pid_t pid; bool over; } checks[20];
static int nr_checks, passed, failed;

/* True in the child, whose exit status and output are the result. */
static bool begin(const char *name)
{
	struct check *c = &checks[nr_checks++];
	snprintf(c->name, sizeof(c->name), "%s", name);
	snprintf(c->output, sizeof(c->output), "/tmp/%s", name);
	if ((c->pid = fork()) != 0)
		return false;
	setpgid(0, 0);
	int fd = open(c->output, O_RDWR | O_CREAT | O_TRUNC, 0600);
	dup2(fd, STDERR_FILENO);
	wait_for_go();
	return true;
}

static void begin_tool(const char *name, const char *what, const char *address, uint32_t a, uint32_t b)
{
	char x[16], y[16];
	if (!a || !begin(name))
		return;
	snprintf(x, sizeof(x), "%u", a);
	snprintf(y, sizeof(y), "%u", b);
	dup2(STDERR_FILENO, STDOUT_FILENO);
	execl("/bin/tool", "tool", what, address, x, b ? y : NULL, NULL);
	fail("tool: %s", strerror(errno));
}

/* Sends back what comes. It listens once this returns. */
static void serve(const struct sockaddr *address, socklen_t len)
{
	static char buf[65536];
	int fd = socket(address->sa_family, SOCK_STREAM, 0), c, on = 1;
	ssize_t k;

	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
	if (bind(fd, address, len) || listen(fd, 1024))
		say("address of the server: %s", strerror(errno));
	if (fork())
		return;
	signal(SIGCHLD, SIG_IGN);
	for (;;) {
		if ((c = accept(fd, NULL, NULL)) < 0)
			continue;
		if (fork() == 0) {
			close(fd);
			while ((k = read(c, buf, sizeof(buf))) > 0)
				for (ssize_t at = 0, n; at < k; at += n)
					if ((n = write(c, buf + at, (size_t)(k - at))) <= 0)
						_exit(1);
			shutdown(c, SHUT_WR);
			_exit(0);
		}
		close(c);
	}
}

static void result(const char *name, bool good, const char *note)
{
	*(good ? &passed : &failed) += 1;
	say("%s %s %s (up %.1f s)", good ? "ok" : "FAIL", name, note, now());
}

static void collect(double seconds)
{
	double end = now() + seconds;
	int left = nr_checks, status;

	while (left > 0) {
		pid_t pid = waitpid(-1, &status, WNOHANG);
		bool late = now() > end;
		if (pid <= 0 && !late) {
			usleep(2000);
			continue;
		}
		for (int i = 0; i < nr_checks; i++) {
			struct check *c = &checks[i];
			char note[1500] = "", said[1200] = "";
			if (c->over || (!late && c->pid != pid))
				continue;
			if (late)
				kill(-c->pid, SIGKILL);
			c->over = true;
			left--;
			int fd = open(c->output, O_RDONLY);
			(void)!read(fd, said, sizeof(said) - 1);
			close(fd);
			for (char *p = said; *p; p++)
				if (*p == '\n')
					*p = p[1] ? ';' : ' ';
			snprintf(note, sizeof(note), "%s%s", late ? "not over in time: " : "", said);
			result(c->name, !late && status == 0, note);
		}
	}
}

static void kernel_log(void)
{
	static const char *const bad[] = { "BUG", "WARNING", "Call Trace", "stall", "hung", "lockup", "nobody cared", "I/O error",
		"exception Emask", "Oops", "failed command", "link is slow", "timeout" };
	static char log[1 << 20];
	char note[1000] = "";
	int n = klogctl(3, log, sizeof(log) - 1);

	log[n > 0 ? n : 0] = 0;
	for (char *save, *line = strtok_r(log, "\n", &save); line; line = strtok_r(NULL, "\n", &save))
		for (size_t i = 0; i < sizeof(bad) / sizeof(*bad); i++)
			if (strstr(line, bad[i]) && !strstr(line, "See https") && !strstr(line, "Command line") && strlen(note) < 700) {
				snprintf(note + strlen(note), sizeof(note) - strlen(note), "%.200s; ", line);
				break;
			}
	result("kernel-log", n > 0 && !*note, n > 0 ? note : strerror(errno));
}

static void guest(void)
{
	mkdir("/proc", 0755), mkdir("/sys", 0755), mkdir("/dev", 0755), mkdir("/tmp", 0755);
	mount("proc", "/proc", "proc", 0, "");
	mount("sysfs", "/sys", "sysfs", 0, "");
	mount("dev", "/dev", "devtmpfs", 0, "");
	mount("tmp", "/tmp", "tmpfs", 0, "");
	int tty = open("/dev/ttyS0", O_RDWR | O_NOCTTY), fd = open("/proc/cmdline", O_RDONLY);
	struct termios t;
	tcgetattr(tty, &t);
	cfmakeraw(&t);
	tcsetattr(tty, TCSANOW, &t);
	for (int i = 0; i < 3; i++)
		dup2(tty, i);
	command_line[0] = ' ';
	(void)!read(fd, command_line + 1, sizeof(command_line) - 2);
	signal(SIGPIPE, SIG_IGN);
	shared = mmap(NULL, sizeof(*shared), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

	uint32_t disks = number("disks", 9), workers = number("workers", 4), sectors = number("sectors", 2048);
	uint32_t seconds = number("seconds", 5), limit = number("limit", 60);
	const char *mode = option("mode", "load"), *tcp = option("tcp", NULL), *vsock = option("vsock", NULL);

	load_modules();
	say("linux up %.2f s", now());
	uint32_t found = find_disks(disks);
	char note[100];
	snprintf(note, sizeof(note), "%u of %u disks", found, disks);
	result("disks-found", found == disks, note);

	if (!strncmp(mode, "stop", 4)) {
		if (fork() == 0)
			all_disks(disks, workers, sectors, -1, true);
		while (__atomic_load_n(&shared->flushes, __ATOMIC_RELAXED) < disks)
			usleep(1000);
		say("writing");
		usleep((useconds_t)number("after", 1000) * 1000);
		if (!strcmp(mode, "stop-poweroff"))
			reboot(RB_POWER_OFF);
		else if (!strcmp(mode, "stop-reboot"))
			reboot(RB_AUTOBOOT);
		else if (!strcmp(mode, "stop-crash"))
			put("/proc/sysrq-trigger", "b");
		for (;;)
			pause();
	}

	if (tcp) {
		network_up(option("address", "10.0.2.15"));
		struct sockaddr_in in = { .sin_family = AF_INET, .sin_port = htons(7000) };
		serve((struct sockaddr *)&in, sizeof(in));
	}
	if (vsock) {
		struct sockaddr_vm vm = { .svm_family = AF_VSOCK, .svm_cid = VMADDR_CID_ANY, .svm_port = 1025 };
		serve((struct sockaddr *)&vm, sizeof(vm));
	}
	uint32_t many = number("many", 100), bytes = number("bytes", 100000), shorts = number("short", 200);
	if (begin("disks")) {
		dup2(STDERR_FILENO, 3);
		stdout = fdopen(3, "w");
		all_disks(disks, workers, sectors, seconds, false);
	}
	if (tcp) {
		begin_tool("tcp-many", "echo", tcp, bytes, many);
		begin_tool("tcp-short", "calls", tcp, shorts, 0);
	}
	if (vsock) {
		begin_tool("vsock-many", "echo", vsock, bytes, many);
		begin_tool("vsock-short", "calls", vsock, shorts, 0);
	}
	begin_tool("console", "echo", "file:/dev/hvc0", number("console", 50000), 1);
	if (begin("rng")) {
		dup2(STDERR_FILENO, STDOUT_FILENO);
		random_numbers(seconds);
	}
	__atomic_store_n(&shared->go, true, __ATOMIC_RELEASE);
	say("ready");
	collect(limit);
	say("waiting");
	char c;
	if (number("answer", 0))
		(void)!read(tty, &c, 1);
	kernel_log();
	say("DONE pass=%d fail=%d", passed, failed);
	sync();
	tcdrain(tty);
	reboot(RB_POWER_OFF);
}

int main(int argc, char **argv)
{
	if (getpid() == 1) {
		guest();
		pause();
	}
	if (argc == 6 && !strcmp(argv[1], "image"))
		return make_image(argv[2], (uint32_t)atoi(argv[3]), (uint32_t)atoi(argv[4]), (uint32_t)atoi(argv[5]));
	if (argc == 6 && !strcmp(argv[1], "check") && atoi(argv[4]) <= MAX_WORKERS)
		return check_image(argv[2], (uint32_t)atoi(argv[3]), (uint32_t)atoi(argv[4]), (uint32_t)atoi(argv[5]));
	fprintf(stderr, "load image|check FILE DISK WORKERS SECTORS\n");
	return 2;
}
