/*
 * The start of uvm-vmm-core: with UVM_VMM_KEEP=NAME this process hands its guest to a keeper and stands in for it. Callers see the
 * process, its number, its signals and its exit status as without one. Where no keeper can take the guest, it runs here.
 *
 * A keeper takes guests of one user, one job and one name only, from the same build. On a Mac it needs a Mac that is a VM itself,
 * the only kind that wears out (docs/silent-macs.md).
 */
#include "keep.h"
#include <errno.h>
#include <limits.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#include <sys/sysctl.h>
#endif

extern char **environ;

static int signal_pipe[2];

/* An Intel Mac that is a VM. */
static bool
on_a_vm(void)
{
#ifdef __APPLE__
	int vm = 0, arm = 0;
	size_t size = sizeof(vm);

	if (sysctlbyname("kern.hv_vmm_present", &vm, &size, NULL, 0) != 0 || vm == 0)
		return (false);
	size = sizeof(arm);
	return (sysctlbyname("hw.optional.arm64", &arm, &size, NULL, 0) != 0 || arm == 0);
#else
	return (true);
#endif
}

/* The folder that uvm-vmm-core is in. */
static bool
home(char *path, size_t size)
{
	char *slash;
#ifdef __APPLE__
	char raw[PATH_MAX], full[PATH_MAX];
	uint32_t n = sizeof(raw);

	if (_NSGetExecutablePath(raw, &n) != 0 || realpath(raw, full) == NULL || strlen(full) >= size)
		return (false);
	strcpy(path, full);
#else
	ssize_t n = readlink("/proc/self/exe", path, size - 1);

	if (n <= 0)
		return (false);
	path[n] = 0;
#endif
	if ((slash = strrchr(path, '/')) == NULL)
		return (false);
	*slash = 0;
	return (true);
}

/* A folder of this user that nobody else can enter. */
static bool
own_folder(char *path, size_t size)
{
	char base[256] = "/tmp/";
	struct stat st;

#ifdef __APPLE__
	if (confstr(_CS_DARWIN_USER_TEMP_DIR, base, sizeof(base)) == 0)
		return (false);
#endif
	if (snprintf(path, size, "%suvm-keeper-%u", base, (unsigned)geteuid()) >= (int)size)
		return (false);
	(void)mkdir(path, 0700);
	return (lstat(path, &st) == 0 && S_ISDIR(st.st_mode) && st.st_uid == geteuid() && (st.st_mode & 077) == 0);
}

static void
on_signal(int sig)
{
	uint8_t s = (uint8_t)sig;
	int e = errno;

	(void)!write(signal_pipe[1], &s, 1);
	errno = e;
}

static void __attribute__((noreturn))
become_keeper(int listener, const char *exe, const char *library, const char *folder, const char *key, const char *log)
{
	int fd;
	static const char *const names[] = { "HOME", "PATH", "TMPDIR", "USER", "RUNNER_TRACKING_ID", "UVM_VMM_KEEP_IDLE", "UVM_VMM_KEEP_CHECK" };
	char number[16], *few[sizeof(names) / sizeof(*names) + 1] = { NULL };
	sigset_t none;

	/* Not the first guest's environment: the process outlives it. GitHub's runner finds what a job left running by RUNNER_TRACKING_ID. */
	for (size_t i = 0, n = 0; i < sizeof(names) / sizeof(*names); i++)
		if (getenv(names[i]) != NULL && asprintf(&few[n], "%s=%s", names[i], getenv(names[i])) > 0)
			n++;
	setsid();
	if (fork() != 0)
		_exit(0);
	fd = open(log, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0600);
	dup2(open("/dev/null", O_RDWR), 0);
	dup2(0, 1);
	dup2(fd >= 0 ? fd : 0, 2);
	listener = dup2(listener, 3);
	for (fd = 4; fd < 1024; fd++)
		close(fd);
	snprintf(number, sizeof(number), "%d", listener);
	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	for (int sig = 1; sig < NSIG; sig++)
		signal(sig, SIG_DFL);
	(void)!chdir("/");
	execle(exe, "uvm-keeper", number, library, folder, key, (char *)NULL, few);
	_exit(127);
}

static bool
put(int fd, const void *from, size_t n)
{
	ssize_t sent;

	for (const char *p = from; n > 0; p += sent, n -= (size_t)sent)
		if ((sent = write(fd, p, n)) <= 0)
			return (false);
	return (true);
}

/* Everything the guest needs of this process. */
static bool
hand_over(int fd, const char *key, int argc, char **argv)
{
	union { struct cmsghdr h; char room[CMSG_SPACE(64 * sizeof(int))]; } control;
	struct keep_hello hello = { .magic = KEEP_MAGIC, .pid = getpid(), .argc = (uint32_t)argc };
	struct iovec v = { &hello, sizeof(hello) };
	struct msghdr m = { .msg_iov = &v, .msg_iovlen = 1, .msg_control = &control };
	char folder[PATH_MAX], *texts = NULL;
	size_t size = 0;
	FILE *f;
	bool ok;

	if (getcwd(folder, sizeof(folder)) == NULL || (f = open_memstream(&texts, &size)) == NULL)
		return (false);
	hello.mask = (uint32_t)umask(0);
	umask((mode_t)hello.mask);
	fprintf(f, "%s%c%s%c", key, 0, folder, 0);
	for (int i = 0; i < argc; i++)
		fprintf(f, "%s%c", argv[i], 0);
	for (char **e = environ; *e != NULL; e++, hello.envc++)
		fprintf(f, "%s%c", *e, 0);
	fclose(f);
	hello.bytes = (uint32_t)size;
	for (int i = 0; i < KEEP_FDS; i++) {
		int flags = fcntl(i, F_GETFD);

		if (flags < 0 || (flags & FD_CLOEXEC) != 0)
			continue;
		if (hello.files == 64) {
			free(texts);
			return (false);
		}
		hello.number[hello.files++] = i;
	}
	memset(&control, 0, sizeof(control));
	m.msg_controllen = CMSG_SPACE(hello.files * sizeof(int));
	if (hello.files > 0) {
		struct cmsghdr *c = CMSG_FIRSTHDR(&m);

		c->cmsg_level = SOL_SOCKET;
		c->cmsg_type = SCM_RIGHTS;
		c->cmsg_len = CMSG_LEN(hello.files * sizeof(int));
		memcpy(CMSG_DATA(c), hello.number, hello.files * sizeof(int));
	} else {
		m.msg_control = NULL;
		m.msg_controllen = 0;
	}
	ok = sendmsg(fd, &m, 0) == (ssize_t)sizeof(hello) && put(fd, texts, size);
	free(texts);
	return (ok);
}

static const char *
env(const char *name)
{
	const char *value = getenv(name);

	return (value != NULL ? value : "");
}

/* A connection to the keeper that goes by AT, which is started if there is none; -1: no luck. The caller holds the lock on it. */
static int
reach(const struct sockaddr_un *at, const char *exe, const char *library, const char *folder, const char *key)
{
	int fd = socket(AF_UNIX, SOCK_STREAM, 0), listener, status;
	char log[PATH_MAX];
	pid_t child;

	if (fd < 0)
		return (-1);
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	if (connect(fd, (const struct sockaddr *)at, sizeof(*at)) == 0)
		return (fd);
	unlink(at->sun_path);
	snprintf(log, sizeof(log), "%s.log", at->sun_path);
	if ((listener = socket(AF_UNIX, SOCK_STREAM, 0)) >= 0) {
		if (bind(listener, (const struct sockaddr *)at, sizeof(*at)) == 0 && listen(listener, 16) == 0) {
			if ((child = fork()) == 0)
				become_keeper(listener, exe, library, folder, key, log);
			while (waitpid(child, &status, 0) < 0 && errno == EINTR)
				;
		}
		close(listener);
		if (connect(fd, (const struct sockaddr *)at, sizeof(*at)) == 0)
			return (fd);
	}
	close(fd);
	return (-1);
}

/* What a guest shares a keeper by. KVM can't change the CPUID of a processor that has run, so there it's also what goes into that. */
static bool
make_key(char *key, size_t size, const char *name, const struct stat *st, const char *library, int argc, char **argv)
{
	int n = snprintf(key, size, "%s|%u|%u|%s|%s|%s|%s|%s|%llu|%llu|%lld|%s", name, (unsigned)getuid(), (unsigned)geteuid(),
	    env("SUDO_UID"), env("RUNNER_TRACKING_ID"), env("GITHUB_RUN_ID"), env("GITHUB_RUN_ATTEMPT"), env("GITHUB_JOB"),
	    (unsigned long long)st->st_dev, (unsigned long long)st->st_ino, (long long)st->st_mtime, library);

#ifdef __linux__
	for (int i = 1; i < argc && n < (int)size; i++)
		if (strncmp(argv[i], "-c", 2) == 0)
			n += snprintf(key + n, size - (size_t)n, "|%s%s", argv[i], argv[i][2] == '\0' && i + 1 < argc ? argv[i + 1] : "");
	if (n < (int)size)
		n += snprintf(key + n, size - (size_t)n, "|%s|%s", env("UVM_VMM_CPU_MODEL"), env("UVM_KVM_INTEL"));
#else
	(void)argc, (void)argv;
#endif
	return (n < (int)size);
}

void
uvm_keep_client(int argc, char **argv)
{
	static const int passed[] = { SIGHUP, SIGINT, SIGQUIT, SIGTERM, SIGUSR1, SIGUSR2,
#ifdef SIGINFO
	    SIGINFO,
#endif
	};
	char folder[PATH_MAX], here[PATH_MAX], exe[PATH_MAX + 32], library[PATH_MAX + 32], key[4096], path[PATH_MAX];
	struct sockaddr_un at = { .sun_family = AF_UNIX };
	struct sigaction action = { .sa_handler = on_signal, .sa_flags = SA_RESTART }, before[NSIG];
	const char *name = env("UVM_VMM_KEEP");
	uint64_t hash = 14695981039346656037ull;
	sigset_t set, old;
	struct stat st;
	int32_t code = -1;
	uint32_t answer;
	void (*pipe_before)(int);
	int fd, lock;
	bool taken;

	if (*name == '\0' || strcmp(name, "0") == 0 || !on_a_vm() || !home(here, sizeof(here)) || !own_folder(folder, sizeof(folder)))
		return;
	snprintf(exe, sizeof(exe), "%s/uvm-keeper", here);
	snprintf(library, sizeof(library), "%s/uvm-vmm-guest.so", here);
	if (access(exe, X_OK) != 0 || stat(library, &st) != 0)
		return;
	if (!make_key(key, sizeof(key), name, &st, library, argc, argv))
		return;
	for (const char *p = key; *p != '\0'; p++)
		hash = (hash ^ (uint8_t)*p) * 1099511628211ull;
	if (snprintf(at.sun_path, sizeof(at.sun_path), "%s/%016llx", folder, (unsigned long long)hash) >= (int)sizeof(at.sun_path))
		return;

	snprintf(path, sizeof(path), "%s.lock", at.sun_path);
	if ((lock = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600)) < 0)
		return;
	flock(lock, LOCK_EX);
	if ((fd = reach(&at, exe, library, folder, key)) < 0) {
		close(lock);
		return;
	}

	/* From here on signals are the guest's, also those that come before it has started. */
	sigemptyset(&set);
	for (size_t i = 0; i < sizeof(passed) / sizeof(*passed); i++)
		sigaddset(&set, passed[i]);
	sigprocmask(SIG_BLOCK, &set, &old);
	if (pipe(signal_pipe) != 0)
		abort();
	fcntl(signal_pipe[0], F_SETFD, FD_CLOEXEC);
	fcntl(signal_pipe[1], F_SETFD, FD_CLOEXEC);
	fcntl(signal_pipe[1], F_SETFL, O_NONBLOCK);
	pipe_before = signal(SIGPIPE, SIG_IGN);
	taken = hand_over(fd, key, argc, argv) && read(fd, &answer, sizeof(answer)) == (ssize_t)sizeof(answer) && answer == KEEP_TAKEN;
	close(lock);
	if (!taken) {
		signal(SIGPIPE, pipe_before);
		close(fd);
		close(signal_pipe[0]);
		close(signal_pipe[1]);
		sigprocmask(SIG_SETMASK, &old, NULL);
		return;
	}
	for (size_t i = 0; i < sizeof(passed) / sizeof(*passed); i++) {
		sigaction(passed[i], NULL, &before[passed[i]]);
		if (before[passed[i]].sa_handler != SIG_IGN)
			sigaction(passed[i], &action, NULL);
	}
	sigprocmask(SIG_UNBLOCK, &set, NULL);

	/* The keeper says how the guest ended, and closes the connection once nothing of it is left: its files, its network. */
	for (;;) {
		struct pollfd p[2] = { { fd, POLLIN, 0 }, { signal_pipe[0], POLLIN, 0 } };
		uint8_t sig;
		int32_t got;

		if (poll(p, 2, -1) < 0)
			continue;
		if (p[1].revents != 0 && read(signal_pipe[0], &sig, 1) == 1)
			(void)!write(fd, &sig, 1);
		if (p[0].revents != 0) {
			if (read(fd, &got, sizeof(got)) != (ssize_t)sizeof(got))
				break;
			code = got;
		}
	}
	if (code < 0) {
		fprintf(stderr, "uvm-vmm-core: the keeper is gone, see %s.log\n", at.sun_path);
		code = 256 + SIGABRT;
	}
	if (code >= 256) {
		signal(code - 256, SIG_DFL);
		raise(code - 256);
		_exit(128 + code - 256);
	}
	_exit(code);
}
