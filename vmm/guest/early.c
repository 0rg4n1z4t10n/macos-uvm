/* Test tool: do programs that the kernel ends for a page without a hash survive the first moment after a start?
 * early SEED: as the first command, starts Apple's programs and four of early-kill at once, in an order made from SEED, and says
 * how each ended. early-kill is this program signed with the options kill and hard; early-kill touch SEED reads pages all over
 * the library cache's code. */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

#define SIGNED "/var/run/uvm-signed"
#define TOUCHED 400
#define LIMIT 45

extern char **environ;
extern const void *_dyld_get_shared_cache_range(size_t *length);
int csops(pid_t pid, unsigned ops, void *data, size_t size);

static const char *const programs[] = {"early-kill", "early-kill", "early-kill", "early-kill", "/usr/libexec/configd", "/sbin/mount", "/sbin/fsck_apfs",
    "/sbin/ifconfig", "/bin/ps", "/bin/df", "/bin/launchctl", "/usr/bin/codesign", "/usr/bin/plutil", "/usr/bin/log", "/usr/bin/security",
    "/usr/bin/hdiutil", "/usr/bin/xattr", "/usr/bin/csrutil", "/usr/bin/tar", "/usr/bin/curl", "/usr/bin/openssl", "/usr/bin/ssh", "/usr/bin/defaults",
    "/usr/bin/sqlite3", "/usr/bin/dscl", "/usr/bin/profiles", "/usr/bin/tccutil", "/usr/bin/osascript", "/usr/bin/nscurl", "/usr/sbin/ioreg",
    "/usr/sbin/spctl", "/usr/sbin/scutil", "/usr/sbin/nvram", "/usr/sbin/diskutil", "/usr/sbin/networksetup", "/usr/sbin/systemsetup", "/usr/sbin/bless",
    "/usr/sbin/asr", "/usr/sbin/kextstat", "/usr/sbin/sysctl"};
#define COUNT (sizeof programs / sizeof *programs)

static double now(void)
{
	struct timeval t;
	gettimeofday(&t, NULL);
	return (double)t.tv_sec + t.tv_usec / 1e6;
}

static int touch(unsigned seed)
{
	struct { uint64_t address, size, offset; uint32_t max, now; } map;
	size_t length;
	const uint8_t *cache = _dyld_get_shared_cache_range(&length);
	volatile uint8_t sum = 0;
	uint32_t at;
	if (cache == NULL)
		return 2;
	memcpy(&at, cache + 0x10, 4);
	memcpy(&map, cache + at, sizeof map);
	for (int i = 0; i < TOUCHED; i++)
		sum += cache[(((uint64_t)rand_r(&seed) << 12 ^ (uint64_t)rand_r(&seed)) % map.size) & ~4095ull];
	return 0;
}

int main(int argc, char **argv)
{
	unsigned order[COUNT], seed = argc > 1 ? (unsigned)atoi(argv[argc - 1]) : 1;
	pid_t pid[COUNT] = {0};
	uint32_t flags[COUNT] = {0};
	int status[COUNT], left = 0, kills = 0, bad = 0;
	if (argc > 2 && !strcmp(argv[1], "touch"))
		return touch(seed);
	double start = now();
	int before = access(SIGNED, F_OK) == 0;
	char own[1024];
	snprintf(own, sizeof own, "%s-kill", argv[0]);
	for (unsigned i = 0; i < COUNT; i++)
		order[i] = i;
	for (unsigned i = COUNT - 1; i > 0; i--) {
		unsigned j = (unsigned)rand_r(&seed) % (i + 1), t = order[i];
		order[i] = order[j];
		order[j] = t;
	}
	posix_spawn_file_actions_t quiet;
	posix_spawn_file_actions_init(&quiet);
	posix_spawn_file_actions_addopen(&quiet, 0, "/dev/null", O_RDONLY, 0);
	posix_spawn_file_actions_addopen(&quiet, 1, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&quiet, 2, "/dev/null", O_WRONLY, 0);
	for (unsigned n = 0; n < COUNT; n++) {
		unsigned i = order[n];
		int touching = programs[i][0] != '/';
		char number[12];
		snprintf(number, sizeof number, "%u", (unsigned)rand_r(&seed) % 100000);
		char *const args[] = {touching ? own : (char *)programs[i], touching ? "touch" : "-h", touching ? number : NULL, NULL};
		status[i] = -1;
		if (posix_spawn(&pid[i], args[0], &quiet, NULL, args, environ) != 0) {
			pid[i] = 0;
			continue;
		}
		csops(pid[i], 0, &flags[i], sizeof flags[i]);
		left++;
	}
	int started = left, after = access(SIGNED, F_OK) == 0;
	double spawned = now();
	while (left > 0 && now() < start + LIMIT) {
		int s;
		pid_t ended = waitpid(-1, &s, WNOHANG);
		if (ended <= 0) {
			usleep(5000);
			continue;
		}
		for (unsigned i = 0; i < COUNT; i++)
			if (pid[i] == ended) {
				status[i] = s;
				pid[i] = 0;
				left--;
			}
	}
	fprintf(stderr, "%d programs in %.2f s, all hashes there %s;", started, spawned - start, before ? "before" : after ? "meanwhile" : "later");
	for (unsigned i = 0; i < COUNT; i++) {
		const char *name = strrchr(programs[i], '/') ? strrchr(programs[i], '/') + 1 : programs[i];
		kills += (flags[i] & 0x300) != 0;
		if (pid[i]) {
			kill(pid[i], SIGKILL);
			fprintf(stderr, " %s still runs", name);
		} else if (status[i] != -1 && WIFSIGNALED(status[i])) {
			bad++;
			fprintf(stderr, " %s(%#x) ended by signal %d", name, flags[i], WTERMSIG(status[i]));
		}
	}
	fprintf(stderr, "; %d with kill or hard, %d ended by a signal; all over after %.2f s\n", kills, bad, now() - start);
	return 0;
}
