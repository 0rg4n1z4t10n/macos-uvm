/*
 * uvm-keeper: holds one VM and its processors, and runs one guest after the other in them, each with a new copy of the VMM's
 * library. client.c starts it with a socket to listen on, the library, and the key that says whose guests it takes.
 *
 *   uvm-keeper SOCKET-FD LIBRARY FOLDER KEY
 *
 * If a guest leaves anything behind that can't be put back in time, the process ends, and the next guest gets a new one.
 */
#include "keep.h"
#include <dlfcn.h>
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/un.h>

#define CPU_STACK ((size_t)2 << 20)
#define PATIENCE 2000	/* ms for a guest's threads to end */

extern char **environ;

static struct keep keep = {
	.size = sizeof(struct keep),
	.real = {
#define X(name) .name = name,
		KEEP_REAL(X)
#undef X
	},
};

struct cpu {
	pthread_t id;
	bool made, busy;
	void *(*run)(void *);
	void *arg;
	char *stack;
	sigjmp_buf done;
};
static struct cpu cpus[KEEP_CPUS];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static __thread struct cpu *self;
static int over_pipe[2];

static int
own(int fd)
{
	int high = fcntl(fd, F_DUPFD_CLOEXEC, KEEP_FDS);

	close(fd);
	return (high);
}

/* What the guest left below cpu_thread()'s own part of the stack goes. It's part of that function and calls nothing. */
static inline void __attribute__((always_inline))
wipe_stack(struct cpu *c)
{
	char *end;

	__asm__ volatile("mov %%rsp, %0" : "=r"(end));
	for (volatile uint64_t *p = (volatile uint64_t *)(void *)c->stack; (char *)p < end; p++)
		if (*p != 0)
			*p = 0;
}

static void *
cpu_thread(void *arg)
{
	struct cpu *c = arg;

	self = c;
	pthread_mutex_lock(&lock);
	for (;;) {
		while (!c->busy)
			pthread_cond_wait(&changed, &lock);
		pthread_mutex_unlock(&lock);
		if (sigsetjmp(c->done, 1) == 0)
			c->run(c->arg);
		wipe_stack(c);
		pthread_mutex_lock(&lock);
		c->busy = false;
	}
	return (NULL);
}

static void __attribute__((noreturn))
cpu_leave(void)
{
	siglongjmp(self->done, 1);
}

static bool
cpu_run(int cpu, void *(*run)(void *), void *arg)
{
	struct cpu *c = &cpus[cpu];
	pthread_attr_t attr;
	bool ok = false;

	pthread_mutex_lock(&lock);
	if (!c->made) {
		c->stack = mmap(NULL, CPU_STACK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
		if (c->stack != MAP_FAILED) {
			pthread_attr_init(&attr);
			pthread_attr_setstack(&attr, c->stack, CPU_STACK);
			c->made = pthread_create(&c->id, &attr, cpu_thread, c) == 0;
			pthread_attr_destroy(&attr);
		}
	}
	if (c->made && !c->busy) {
		c->run = run;
		c->arg = arg;
		c->busy = ok = true;
		pthread_cond_broadcast(&changed);
	}
	pthread_mutex_unlock(&lock);
	return (ok);
}

static int
cpus_busy(void)
{
	int n = 0;

	pthread_mutex_lock(&lock);
	for (int i = 0; i < KEEP_CPUS; i++)
		n += cpus[i].busy;
	pthread_mutex_unlock(&lock);
	return (n);
}

static void
cpus_wake(void)
{
	pthread_mutex_lock(&lock);
	for (int i = 0; i < KEEP_CPUS; i++)
		if (cpus[i].busy)
			pthread_kill(cpus[i].id, KEEP_WAKE);
	pthread_mutex_unlock(&lock);
}

static void
over(int code)
{
	(void)!write(over_pipe[1], &code, sizeof(code));
}

/* The loader takes a file it has loaded before for the same library, so each guest gets a file of its own. */
static struct keep_guest *
load(int library, const char *folder, void **handle)
{
	struct keep_guest *g = NULL;
	char path[1024], block[65536];
	off_t at = 0;
	ssize_t n;
	int fd;

	snprintf(path, sizeof(path), "%s/guest.XXXXXX", folder);
	if ((fd = mkstemp(path)) < 0)
		return (NULL);
	while ((n = pread(library, block, sizeof(block), at)) > 0 && write(fd, block, (size_t)n) == n)
		at += n;
	fchmod(fd, 0500);
	close(fd);
	if (n == 0 && (*handle = dlopen(path, RTLD_NOW | RTLD_LOCAL)) != NULL)
		g = dlsym(*handle, KEEP_GUEST);
	if (g == NULL)
		fprintf(stderr, "uvm-keeper: %s\n", n == 0 ? dlerror() : strerror(errno));
	unlink(path);
	return (g != NULL && g->size == sizeof(*g) ? g : NULL);
}

static bool
same_user(int fd)
{
#ifdef __APPLE__
	uid_t user;
	gid_t group;

	return (getpeereid(fd, &user, &group) == 0 && user == geteuid());
#else
	struct ucred c;
	socklen_t size = sizeof(c);

	return (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &c, &size) == 0 && c.uid == geteuid());
#endif
}

static bool
get(int fd, void *to, size_t n)
{
	ssize_t got;

	for (char *p = to; n > 0; p += got, n -= (size_t)got)
		if ((got = recv(fd, p, n, 0)) <= 0)
			return (false);
	return (true);
}

/* A guest as its client describes it. */
struct guest {
	struct keep_hello hello;
	char *texts, *folder;
	char **argv, **envp;
	int files[64];
};

static bool
receive(int fd, const char *key, struct guest *g)
{
	union { struct cmsghdr h; char room[CMSG_SPACE(64 * sizeof(int))]; } control;
	struct iovec v = { &g->hello, sizeof(g->hello) };
	struct msghdr m = { .msg_iov = &v, .msg_iovlen = 1, .msg_control = &control, .msg_controllen = sizeof(control) };
	struct cmsghdr *c;
	uint32_t got = 0;
	char *p, *end;
	bool ok;

	if (recvmsg(fd, &m, MSG_WAITALL) != (ssize_t)sizeof(g->hello))
		return (false);
	for (c = CMSG_FIRSTHDR(&m); c != NULL; c = CMSG_NXTHDR(&m, c))
		if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS)
			for (size_t i = 0; i < (c->cmsg_len - CMSG_LEN(0)) / sizeof(int) && got < 64; i++) {
				int one;

				memcpy(&one, CMSG_DATA(c) + i * sizeof(int), sizeof(one));
				g->files[got++] = own(one);
			}
	ok = g->hello.magic == KEEP_MAGIC && got == g->hello.files && g->hello.bytes < 16 << 20 &&
	    g->hello.argc < 65536 && g->hello.envc < 65536;
	g->hello.files = got;
	if (!ok || (g->texts = calloc(1, g->hello.bytes + 1)) == NULL || !get(fd, g->texts, g->hello.bytes))
		return (false);
	p = g->texts;
	end = p + g->hello.bytes;
	if (strcmp(p, key) != 0)
		return (false);
	p += strlen(p) + 1;
	g->folder = p;
	g->argv = calloc(g->hello.argc + 1, sizeof(char *));
	g->envp = calloc(g->hello.envc + 1, sizeof(char *));
	if (g->argv == NULL || g->envp == NULL)
		return (false);
	for (uint32_t i = 0; i < g->hello.argc + g->hello.envc; i++) {
		if ((p += strlen(p) + 1) >= end)
			return (false);
		*(i < g->hello.argc ? &g->argv[i] : &g->envp[i - g->hello.argc]) = p;
	}
	return (true);
}

/* The client's files get the numbers they have there, if this process has nothing of its own under them. */
static bool
place_files(struct guest *g)
{
	for (uint32_t i = 0; i < g->hello.files; i++)
		if (g->hello.number[i] < 0 || g->hello.number[i] >= KEEP_FDS ||
		    (g->hello.number[i] > 2 && fcntl(g->hello.number[i], F_GETFD) >= 0))
			return (false);
	close(0), close(1), close(2);
	for (uint32_t i = 0; i < g->hello.files; i++)
		dup2(g->files[i], g->hello.number[i]);
	return (true);
}

static int quiet = -1, notes = -1;

static void
no_files(void)
{
	dup2(quiet, 0);
	dup2(quiet, 1);
	dup2(notes, 2);
	clearerr(stdin);
}

/* For tests: files above 2 that are still open with no guest there. */
static void
list_files(void)
{
	char path[64], name[256];
	ssize_t n;

	for (int fd = 3; fd < KEEP_FDS; fd++)
		if (fcntl(fd, F_GETFD) >= 0) {
			name[0] = 0;
#ifdef __APPLE__
			(void)path, (void)n;
			fcntl(fd, F_GETPATH, name);
#else
			snprintf(path, sizeof(path), "/proc/self/fd/%d", fd);
			if ((n = readlink(path, name, sizeof(name) - 1)) >= 0)
				name[n] = 0;
#endif
			fprintf(stderr, "uvm-keeper: file %d is still open: %s\n", fd, name);
		}
}

static void
on_wake(int sig)
{
	(void)sig;
}

int
main(int argc, char **argv)
{
	struct rlimit files;
	struct sigaction wake = { .sa_handler = on_wake };
	const char *folder, *key, *idle_text = getenv("UVM_VMM_KEEP_IDLE");
	char **own_environ = environ;
	int listener, library, idle = idle_text != NULL ? atoi(idle_text) : 600, count = 0;
	struct keep_guest *next;
	void *next_handle = NULL;
	sigset_t none;

	if (argc != 5) {
		fprintf(stderr, "usage: uvm-keeper SOCKET-FD LIBRARY FOLDER KEY\n");
		return (64);
	}
	if (getrlimit(RLIMIT_NOFILE, &files) == 0 && files.rlim_cur < 4096) {
		files.rlim_cur = files.rlim_max < 4096 ? files.rlim_max : 4096;
		setrlimit(RLIMIT_NOFILE, &files);
	}
	listener = own(atoi(argv[1]));
	library = own(open(argv[2], O_RDONLY));
	quiet = own(open("/dev/null", O_RDWR));
	notes = own(dup(2));
	folder = argv[3];
	key = argv[4];
	if (listener < 0 || library < 0 || quiet < 0 || notes < 0 || pipe(over_pipe) != 0)
		return (1);
	over_pipe[0] = own(over_pipe[0]);
	over_pipe[1] = own(over_pipe[1]);
	no_files();
	sigemptyset(&none);
	sigprocmask(SIG_SETMASK, &none, NULL);
	signal(SIGPIPE, SIG_IGN);
	signal(SIGTERM, SIG_IGN);
	signal(SIGHUP, SIG_IGN);
	sigaction(KEEP_WAKE, &wake, NULL);
	keep.cpu_run = cpu_run;
	keep.cpu_leave = cpu_leave;
	keep.cpus_busy = cpus_busy;
	keep.cpus_wake = cpus_wake;
	keep.over = over;
	if ((next = load(library, folder, &next_handle)) == NULL)
		return (1);

	for (;;) {
		struct pollfd p[3] = { { listener, POLLIN, 0 }, { over_pipe[0], POLLIN, 0 }, { -1, POLLIN, 0 } };
		struct guest g = { .texts = NULL };
		struct timeval soon = { 5, 0 }, never = { 0, 0 };
		struct keep_guest *guest = next;
		void *handle = next_handle;
		uint32_t answer = KEEP_NO;
		const char *left;
		int client, code = -1;
		bool taken = false;

		if (poll(p, 1, idle * 1000) == 0) {
			struct sockaddr_un at;
			socklen_t size = sizeof(at);

			if (getsockname(listener, (struct sockaddr *)&at, &size) == 0)
				unlink(at.sun_path);
			return (0);
		}
		if ((client = accept(listener, NULL, NULL)) < 0)
			continue;
		client = own(client);
		setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &soon, sizeof(soon));
		if (same_user(client) && receive(client, key, &g) && chdir(g.folder) == 0 && place_files(&g)) {
			setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &never, sizeof(never));
			umask((mode_t)g.hello.mask);
			environ = g.envp;
			keep.client = g.hello.pid;
			answer = KEEP_TAKEN;
			(void)!send(client, &answer, sizeof(answer), 0);
			if (!(taken = guest->start(&keep, (int)g.hello.argc, g.argv)))
				code = 71;
		} else {
			(void)!send(client, &answer, sizeof(answer), 0);
		}
		for (uint32_t i = 0; i < g.hello.files; i++)
			close(g.files[i]);
		p[2].fd = client;
		while (taken && code < 0) {
			uint8_t sig;

			if (poll(p, 3, -1) <= 0)
				continue;
			if (p[1].revents != 0) {
				(void)!read(over_pipe[0], &code, sizeof(code));
			} else if (p[2].revents != 0) {
				/* A client that is gone ends its guest, as a kill of the VMM would. */
				if (recv(client, &sig, 1, 0) != 1)
					code = 256 + SIGKILL;
				else if ((code = guest->signal(sig)) > 0)
					code += 256;
				else
					code = -1;
			}
			if (p[0].revents != 0) {
				int other = accept(listener, NULL, NULL);

				if (other >= 0) {
					(void)!send(other, &answer, 0, 0);
					close(other);
				}
			}
		}
		if (code >= 0)
			(void)!send(client, &code, sizeof(code), 0);
		if (taken && (left = guest->end(PATIENCE)) != NULL) {
			dup2(notes, 2);
			fprintf(stderr, "uvm-keeper: guest %d: %s didn't end in %d ms, so the keeper does\n", count + 1, left, PATIENCE);
			_exit(1);
		}
		for (uint32_t i = 0; i < g.hello.files; i++)
			if (g.hello.number[i] > 2 && answer == KEEP_TAKEN)
				close(g.hello.number[i]);
		no_files();
		environ = own_environ;
		(void)!chdir("/");
		if (g.texts != NULL)
			memset(g.texts, 0, g.hello.bytes);
		free(g.texts);
		free(g.argv);
		free(g.envp);
		if (taken) {
			int late;

			while (poll(&p[1], 1, 0) == 1)
				(void)!read(over_pipe[0], &late, sizeof(late));
			count++;
			fprintf(stderr, "uvm-keeper: guest %d ended with %d\n", count, code);
			if (getenv("UVM_VMM_KEEP_CHECK") != NULL)
				list_files();
		}
		close(client);
		if (taken) {
#ifdef __APPLE__
			usleep(20000);	/* the last lines of a block that told the guest that its network is closed */
#endif
			dlclose(handle);
		}
		if (taken && (next = load(library, folder, &next_handle)) == NULL)
			return (1);
	}
}
