/*
 * In the VMM as a library: the C library's calls that leave something behind in a process, under their own names, so that all of
 * the VMM's sources use these. Each keeps count, and end() puts everything back: threads, memory, files, mappings, signals.
 */
#include "keep.h"
#include <err.h>
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <string.h>
#include <dispatch/dispatch.h>
#include <Block.h>
#ifdef __APPLE__
#define __SOCKADDR_ARG struct sockaddr *
#endif

#define STACK ((size_t)8 << 20)

struct keep *uvm_keep;
static struct keep_real real;
static bool ending;
static pthread_mutex_t count_lock = PTHREAD_MUTEX_INITIALIZER;

struct thread {
	struct thread *next;
	pthread_t id;
	void *(*run)(void *);
	void *arg, *stack;
	int cpu;	/* -1: an ordinary thread */
	bool done, detached;
	pthread_cond_t *cond;	/* what it waits for */
};
static struct thread *threads, cpus[KEEP_CPUS];
static __thread struct thread *self;

static bool
is_ending(void)
{
	return (__atomic_load_n(&ending, __ATOMIC_SEQ_CST));
}

static void __attribute__((noreturn))
leave(void)
{
	struct thread *t = self;

	if (t == NULL)
		for (;;)
			real.poll(NULL, 0, 1000);
	self = NULL;
	if (t->cpu >= 0) {
		__atomic_store_n(&t->done, true, __ATOMIC_RELEASE);
		uvm_keep->cpu_leave();
	}
	__atomic_store_n(&t->done, true, __ATOMIC_RELEASE);
	real.pthread_exit(NULL);
	__builtin_unreachable();
}

/* After or before a call that can wait: a guest that ends needs its thread to go. */
static void
go_on(void)
{
	if (self != NULL && is_ending())
		leave();
}

/* Pointers and how much belongs to each. */
struct set {
	struct { uintptr_t key; size_t size; } *at;
	size_t room, used;	/* used: with those that are gone */
};
#define GONE 1
static struct set blocks, files, dirs;

static size_t
place(const struct set *s, uintptr_t key)
{
	size_t i = (key >> 4) * 0x9e3779b97f4a7c15ull >> 20 & (s->room - 1);

	while (s->at[i].key != 0 && s->at[i].key != key)
		i = (i + 1) & (s->room - 1);
	return (i);
}

static void
put_in(struct set *s, const void *p, size_t size)
{
	size_t i;

	pthread_mutex_lock(&count_lock);
	if (2 * (s->used + 1) > s->room) {
		struct set n = { .room = 1024 };

		for (i = 0; i < s->room; i++)
			n.used += s->at[i].key > GONE;
		while (n.room < 4 * (n.used + 1))
			n.room *= 2;
		if ((n.at = real.calloc(n.room, sizeof(*n.at))) == NULL)
			abort();
		for (i = 0; i < s->room; i++)
			if (s->at[i].key > GONE)
				n.at[place(&n, s->at[i].key)] = s->at[i];
		real.free(s->at);
		*s = n;
	}
	i = place(s, (uintptr_t)p);
	s->used += s->at[i].key == 0;
	s->at[i].key = (uintptr_t)p;
	s->at[i].size = size;
	pthread_mutex_unlock(&count_lock);
}

static bool
take_out(struct set *s, const void *p, size_t *size)
{
	bool found = false;

	pthread_mutex_lock(&count_lock);
	if (s->room != 0) {
		size_t i = place(s, (uintptr_t)p);

		if ((found = s->at[i].key != 0)) {
			if (size != NULL)
				*size = s->at[i].size;
			s->at[i].key = GONE;
		}
	}
	pthread_mutex_unlock(&count_lock);
	return (found);
}

void *
calloc(size_t n, size_t size)
{
	void *p = real.calloc(n, size);

	if (p != NULL)
		put_in(&blocks, p, n * size);
	return (p);
}

/* Zeroed, as fresh memory of a new process is: nothing of the guest before can turn up in it. */
void *
malloc(size_t size)
{
	return (calloc(1, size != 0 ? size : 1));
}

void
free(void *p)
{
	size_t size = 0;

	if (p == NULL || is_ending())
		return;
	if (take_out(&blocks, p, &size))
		memset(p, 0, size);
	real.free(p);
}

void *
realloc(void *p, size_t size)
{
	size_t old = 0;
	void *n;

	if (p == NULL)
		return (malloc(size));
	if (!take_out(&blocks, p, &old))
		return (real.realloc(p, size));
	put_in(&blocks, p, old);
	if ((n = malloc(size)) == NULL)
		return (NULL);
	memcpy(n, p, old < size ? old : size);
	free(p);
	return (n);
}

char *
strndup(const char *s, size_t max)
{
	size_t n = strnlen(s, max);
	char *p = malloc(n + 1);

	return (p != NULL ? memcpy(p, s, n) : NULL);
}

char *
strdup(const char *s)
{
	return (strndup(s, strlen(s)));
}

int
vasprintf(char **out, const char *format, va_list args)
{
	va_list again;
	int n;

	va_copy(again, args);
	n = vsnprintf(NULL, 0, format, again);
	va_end(again);
	*out = n >= 0 ? malloc((size_t)n + 1) : NULL;
	return (*out != NULL ? vsnprintf(*out, (size_t)n + 1, format, args) : -1);
}

int
asprintf(char **out, const char *format, ...)
{
	va_list args;
	int n;

	va_start(args, format);
	n = vasprintf(out, format, args);
	va_end(args);
	return (n);
}

/* Mappings. */
static struct range { uintptr_t from, to; } *ranges;
static size_t range_count, range_room;

static void
add_range(uintptr_t from, uintptr_t to)
{
	if (range_count == range_room) {
		range_room = range_room != 0 ? 2 * range_room : 64;
		if ((ranges = real.realloc(ranges, range_room * sizeof(*ranges))) == NULL)
			abort();
	}
	ranges[range_count++] = (struct range){ from, to };
}

static void
cut_range(uintptr_t from, uintptr_t to)
{
	for (size_t i = 0; i < range_count; i++) {
		struct range r = ranges[i];

		if (r.to <= from || r.from >= to)
			continue;
		ranges[i--] = ranges[--range_count];
		if (r.from < from)
			add_range(r.from, from);
		if (r.to > to)
			add_range(to, r.to);
	}
}

void *
mmap(void *at, size_t size, int prot, int flags, int fd, off_t offset)
{
	void *p = real.mmap(at, size, prot, flags, fd, offset);

	if (p != MAP_FAILED) {
		uintptr_t from = (uintptr_t)p, to = from + ((size + 0xfff) & ~(size_t)0xfff);

		pthread_mutex_lock(&count_lock);
		cut_range(from, to);
		add_range(from, to);
		pthread_mutex_unlock(&count_lock);
	}
	return (p);
}

int
munmap(void *at, size_t size)
{
	int error = real.munmap(at, size);

	if (error == 0) {
		pthread_mutex_lock(&count_lock);
		cut_range((uintptr_t)at, (uintptr_t)at + ((size + 0xfff) & ~(size_t)0xfff));
		pthread_mutex_unlock(&count_lock);
	}
	return (error);
}

/* Open files. */
#define FDS 65536
static uint8_t fds[FDS];

static int
mine(int fd)
{
	if (fd >= 0 && fd < FDS)
		__atomic_store_n(&fds[fd], 1, __ATOMIC_RELAXED);
	return (fd);
}

static void
not_mine(int fd)
{
	if (fd >= 0 && fd < FDS)
		__atomic_store_n(&fds[fd], 0, __ATOMIC_RELAXED);
}

int
uvm_keep_opened(int fd)
{
	return (mine(fd));
}

int
uvm_keep_file(int fd)
{
	int high = real.fcntl(fd, F_DUPFD_CLOEXEC, KEEP_FDS);

	close(fd);
	return (high);
}

int
open(const char *path, int flags, ...)
{
	va_list args;
	int mode;

	va_start(args, flags);
	mode = va_arg(args, int);
	va_end(args);
	return (mine(real.open(path, flags, mode)));
}

int
openat(int at, const char *path, int flags, ...)
{
	va_list args;
	int mode;

	va_start(args, flags);
	mode = va_arg(args, int);
	va_end(args);
	return (mine(real.openat(at, path, flags, mode)));
}

int
fcntl(int fd, int cmd, ...)
{
	va_list args;
	void *arg;
	int result;

	va_start(args, cmd);
	arg = va_arg(args, void *);
	va_end(args);
	result = real.fcntl(fd, cmd, arg);
	return (cmd == F_DUPFD || cmd == F_DUPFD_CLOEXEC ? mine(result) : result);
}

int
close(int fd)
{
	not_mine(fd);
	return (real.close(fd));
}

int
dup(int fd)
{
	return (mine(real.dup(fd)));
}

int
dup2(int fd, int to)
{
	return (mine(real.dup2(fd, to)));
}

int
socket(int domain, int type, int protocol)
{
	return (mine(real.socket(domain, type, protocol)));
}

int
pipe(int fd[2])
{
	int error = real.pipe(fd);

	if (error == 0)
		mine(fd[0]), mine(fd[1]);
	return (error);
}

FILE *
fopen(const char *path, const char *how)
{
	FILE *f = real.fopen(path, how);

	if (f != NULL)
		put_in(&files, f, 0);
	return (f);
}

int
fclose(FILE *f)
{
	take_out(&files, f, NULL);
	return (real.fclose(f));
}

DIR *
opendir(const char *path)
{
	DIR *d = real.opendir(path);

	if (d != NULL)
		put_in(&dirs, d, 0);
	return (d);
}

DIR *
fdopendir(int fd)
{
	DIR *d = real.fdopendir(fd);

	if (d != NULL) {
		not_mine(fd);
		put_in(&dirs, d, 0);
	}
	return (d);
}

int
closedir(DIR *d)
{
	take_out(&dirs, d, NULL);
	return (real.closedir(d));
}

pid_t
getpid(void)
{
	return (uvm_keep->client);
}

/* Calls that wait. */
int
accept(int fd, __SOCKADDR_ARG address, socklen_t *size)
{
	int got;

	go_on();
	got = mine(real.accept(fd, address, size));
	go_on();
	return (got);
}

int
poll(struct pollfd *p, nfds_t n, int ms)
{
	int got;

	go_on();
	got = real.poll(p, n, ms);
	go_on();
	return (got);
}

int
select(int n, fd_set *r, fd_set *w, fd_set *e, struct timeval *t)
{
	int got;

	go_on();
	got = real.select(n, r, w, e, t);
	go_on();
	return (got);
}

int
usleep(useconds_t us)
{
	int error;

	go_on();
	error = real.usleep(us);
	go_on();
	return (error);
}

int
nanosleep(const struct timespec *t, struct timespec *left)
{
	int error;

	go_on();
	error = real.nanosleep(t, left);
	go_on();
	return (error);
}

#define INTERRUPTED(got) do { if ((got) < 0 && errno == EINTR) go_on(); } while (0)

ssize_t
read(int fd, void *to, size_t n)
{
	ssize_t got = real.read(fd, to, n);

	INTERRUPTED(got);
	return (got);
}

ssize_t
readv(int fd, const struct iovec *v, int n)
{
	ssize_t got = real.readv(fd, v, n);

	INTERRUPTED(got);
	return (got);
}

ssize_t
recv(int fd, void *to, size_t n, int flags)
{
	ssize_t got = real.recv(fd, to, n, flags);

	INTERRUPTED(got);
	return (got);
}

#ifdef __APPLE__
static bool watches_sigterm;

int
kqueue(void)
{
	return (mine(real.kqueue()));
}

int
kevent(int kq, const struct kevent *in, int n, struct kevent *out, int room, const struct timespec *t)
{
	int got;

	for (int i = 0; i < n; i++)
		if (in[i].filter == EVFILT_SIGNAL && in[i].ident == SIGTERM)
			watches_sigterm = (in[i].flags & EV_DELETE) == 0;
	go_on();
	got = real.kevent(kq, in, n, out, room, t);
	if (room > 0)
		go_on();
	return (got);
}
#else
int
epoll_create1(int flags)
{
	return (mine(real.epoll_create1(flags)));
}

int
epoll_wait(int fd, struct epoll_event *e, int room, int ms)
{
	int got;

	go_on();
	got = real.epoll_wait(fd, e, room, ms);
	go_on();
	return (got);
}

int
eventfd(unsigned int n, int flags)
{
	return (mine(real.eventfd(n, flags)));
}

int
timerfd_create(clockid_t clock, int flags)
{
	return (mine(real.timerfd_create(clock, flags)));
}
#endif

/* The one that ends the guest wakes the condition again and again, so a wait that begins just then isn't missed. */
#define WAIT(what, mutex, call) do { \
	struct thread *t_ = self; \
	int error_; \
	if (t_ == NULL) \
		return (call); \
	__atomic_store_n(&t_->cond, (what), __ATOMIC_SEQ_CST); \
	error_ = is_ending() ? 0 : (call); \
	__atomic_store_n(&t_->cond, NULL, __ATOMIC_SEQ_CST); \
	if (is_ending()) { \
		pthread_mutex_unlock(mutex); \
		leave(); \
	} \
	return (error_); \
} while (0)

int
pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m)
{
	WAIT(c, m, real.pthread_cond_wait(c, m));
}

int
pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *until)
{
	WAIT(c, m, real.pthread_cond_timedwait(c, m, until));
}

#ifdef __APPLE__
int
pthread_cond_timedwait_relative_np(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *t)
{
	WAIT(c, m, real.pthread_cond_timedwait_relative_np(c, m, t));
}
#else
int
pthread_cond_clockwait(pthread_cond_t *c, pthread_mutex_t *m, clockid_t clock, const struct timespec *until)
{
	WAIT(c, m, real.pthread_cond_clockwait(c, m, clock, until));
}
#endif

/* Threads. */
static void *
begin(void *arg)
{
	struct thread *t = arg;

	self = t;
	t->run(t->arg);
	leave();
}

static void
collect(struct thread *t)
{
	real.pthread_join(t->id, NULL);
	real.munmap(t->stack, STACK);
	real.free(t);
}

static int
start_thread(pthread_t *out, void *(*run)(void *), void *arg, bool detached)
{
	struct thread *t, **p;
	pthread_attr_t attr;
	int error;

	pthread_mutex_lock(&count_lock);
	for (p = &threads; (t = *p) != NULL;)
		if (t->detached && __atomic_load_n(&t->done, __ATOMIC_ACQUIRE)) {
			*p = t->next;
			collect(t);
		} else {
			p = &t->next;
		}
	pthread_mutex_unlock(&count_lock);
	if ((t = real.calloc(1, sizeof(*t))) == NULL)
		return (ENOMEM);
	*t = (struct thread){ .run = run, .arg = arg, .cpu = -1, .detached = detached };
	t->stack = real.mmap(NULL, STACK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (t->stack == MAP_FAILED) {
		real.free(t);
		return (EAGAIN);
	}
	mprotect(t->stack, 0x4000, PROT_NONE);
	pthread_attr_init(&attr);
	pthread_attr_setstack(&attr, t->stack, STACK);
	pthread_mutex_lock(&count_lock);
	if ((error = real.pthread_create(&t->id, &attr, begin, t)) == 0) {
		if (out != NULL)
			*out = t->id;
		t->next = threads;
		threads = t;
	} else {
		real.munmap(t->stack, STACK);
		real.free(t);
	}
	pthread_mutex_unlock(&count_lock);
	pthread_attr_destroy(&attr);
	return (error);
}

int
pthread_create(pthread_t *out, const pthread_attr_t *attr, void *(*run)(void *), void *arg)
{
	(void)attr;
	go_on();
	return (start_thread(out, run, arg, false));
}

static struct thread *
find_thread(pthread_t id)
{
	struct thread *t;

	pthread_mutex_lock(&count_lock);
	for (t = threads; t != NULL && !pthread_equal(t->id, id); t = t->next)
		;
	pthread_mutex_unlock(&count_lock);
	return (t);
}

int
pthread_detach(pthread_t id)
{
	struct thread *t = find_thread(id);

	if (t == NULL)
		return (ESRCH);
	t->detached = true;
	return (0);
}

/* The thread's own result isn't kept: nothing in the VMM asks for one. */
int
pthread_join(pthread_t id, void **result)
{
	struct thread *t = find_thread(id), **p;

	if (result != NULL)
		*result = NULL;
	if (t == NULL)
		return (ESRCH);
	while (!__atomic_load_n(&t->done, __ATOMIC_ACQUIRE))
		usleep(100);
	pthread_mutex_lock(&count_lock);
	for (p = &threads; *p != t; p = &(*p)->next)
		;
	*p = t->next;
	pthread_mutex_unlock(&count_lock);
	collect(t);
	return (0);
}

void
pthread_exit(void *result)
{
	(void)result;
	leave();
}

int
uvm_keep_cpu(int cpu, void *(*run)(void *), void *arg)
{
	if (cpu < 0 || cpu >= KEEP_CPUS)
		return (EINVAL);
	cpus[cpu] = (struct thread){ .run = run, .arg = arg, .cpu = cpu };
	return (uvm_keep->cpu_run(cpu, begin, &cpus[cpu]) ? 0 : EAGAIN);
}

/* The guest's end. */
static void (*at_exit[32])(void);
static int at_exits;
static bool over, exiting;

int
atexit(void (*f)(void))
{
	int i = __atomic_fetch_add(&at_exits, 1, __ATOMIC_SEQ_CST);

	if (i >= 32)
		return (-1);
	at_exit[i] = f;
	return (0);
}

static void
run_at_exits(void)
{
	if (!__atomic_exchange_n(&exiting, true, __ATOMIC_SEQ_CST))
		while (at_exits > 0)
			at_exit[--at_exits]();
}

void
_exit(int code)
{
	if (!__atomic_exchange_n(&over, true, __ATOMIC_SEQ_CST))
		uvm_keep->over(code & 255);
	leave();
}

void
exit(int code)
{
	run_at_exits();
	_exit(code);
}

void
errx(int code, const char *format, ...)
{
	va_list args;

	va_start(args, format);
	fprintf(stderr, "uvm-vmm-core: ");
	vfprintf(stderr, format, args);
	fprintf(stderr, "\n");
	va_end(args);
	exit(code);
}

/* Signals come from the client, by way of the keeper. Only those for faults and the ones between threads are the process's. */
static struct { void (*handler)(int); bool set, ours; struct sigaction before; } signals[NSIG];

static bool
of_the_process(int sig)
{
	return (sig == SIGSEGV || sig == SIGBUS || sig == SIGPIPE || sig >= 32);
}

int
sigaction(int sig, const struct sigaction *new, struct sigaction *old)
{
	struct sigaction before;

	if (sig <= 0 || sig >= NSIG)
		return (-1);
	if (!of_the_process(sig)) {
		if (old != NULL)
			*old = (struct sigaction){ .sa_handler = signals[sig].handler };
		if (new != NULL) {
			signals[sig].handler = new->sa_handler;
			signals[sig].set = new->sa_handler != SIG_DFL;
		}
		return (0);
	}
	if (real.sigaction(sig, new, &before) != 0)
		return (-1);
	if (new != NULL && !signals[sig].ours) {
		signals[sig].ours = true;
		signals[sig].before = before;
	}
	if (old != NULL)
		*old = before;
	return (0);
}

void (*
signal(int sig, void (*handler)(int)))(int)
{
	struct sigaction new = { .sa_handler = handler }, old;

	return (sigaction(sig, &new, &old) == 0 ? old.sa_handler : SIG_ERR);
}

/* Dispatch's signals and timers, on threads that are counted. */
struct source {
	struct source *next;
	bool is_signal, on;
	int sig;
	dispatch_queue_t queue;
	dispatch_block_t block;
	uint64_t first, every;	/* ns */
};
static struct source *sources;
static pthread_mutex_t one_at_a_time = PTHREAD_MUTEX_INITIALIZER;

static void *
run_source(void *arg)
{
	struct source *s = arg;

	if (s->queue != NULL)
		pthread_mutex_lock(&one_at_a_time);
	s->block();
	if (s->queue != NULL)
		pthread_mutex_unlock(&one_at_a_time);
	return (NULL);
}

static void *
timer(void *arg)
{
	struct source *s = arg;
	struct timespec t = { (time_t)(s->first / NSEC_PER_SEC), (long)(s->first % NSEC_PER_SEC) };

	for (;;) {
		while (nanosleep(&t, &t) != 0)
			;
		run_source(s);
		if (s->every == 0)
			return (NULL);
		t = (struct timespec){ (time_t)(s->every / NSEC_PER_SEC), (long)(s->every % NSEC_PER_SEC) };
	}
}

static struct source *
new_source(dispatch_queue_t queue)
{
	struct source *s = calloc(1, sizeof(*s));

	if (s == NULL)
		abort();
	s->queue = queue;
	return (s);
}

static uint64_t
from_now(dispatch_time_t when)
{
#ifdef __APPLE__
	dispatch_time_t now = dispatch_time(DISPATCH_TIME_NOW, 0);

	return (when > now ? when - now : 0);
#else
	return (when);
#endif
}

#ifdef __APPLE__
#define SOURCE(s) ((struct source *)(void *)(s))
#define AS_SOURCE(s) ((dispatch_source_t)(void *)(s))

dispatch_source_t
dispatch_source_create(dispatch_source_type_t type, uintptr_t handle, uintptr_t mask, dispatch_queue_t queue)
#else
#define SOURCE(s) ((struct source *)(s))
#define AS_SOURCE(s) ((dispatch_source_t)(s))

dispatch_source_t
dispatch_source_create(int type, uintptr_t handle, unsigned long mask, dispatch_queue_t queue)
#endif
{
	struct source *s = new_source(queue == dispatch_get_global_queue(0, 0) ? NULL : queue);

	(void)mask;
	s->is_signal = type == DISPATCH_SOURCE_TYPE_SIGNAL;
	s->sig = (int)handle;
	return (AS_SOURCE(s));
}

void
dispatch_source_set_event_handler(dispatch_source_t source, dispatch_block_t block)
{
	SOURCE(source)->block = Block_copy(block);
}

void
dispatch_source_set_timer(dispatch_source_t source, dispatch_time_t start, uint64_t every, uint64_t leeway)
{
	(void)leeway;
	SOURCE(source)->first = from_now(start);
	SOURCE(source)->every = every;
}

#ifdef __APPLE__
void
dispatch_resume(dispatch_object_t object)
{
	struct source *s = SOURCE(object._ds);
#else
void
dispatch_resume(dispatch_source_t object)
{
	struct source *s = SOURCE(object);
#endif

	if (!s->is_signal) {
		start_thread(NULL, timer, s, true);
		return;
	}
	pthread_mutex_lock(&count_lock);
	s->next = sources;
	sources = s;
	pthread_mutex_unlock(&count_lock);
}

void
dispatch_after(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block)
{
	struct source *s = new_source(queue == dispatch_get_global_queue(0, 0) ? NULL : queue);

	s->block = Block_copy(block);
	s->first = from_now(when);
	start_thread(NULL, timer, s, true);
}

#ifdef __APPLE__
/* A queue is done with the guest's blocks once an empty one that came last has run. */
static dispatch_queue_t queues[64];
static int queue_count;

dispatch_queue_t
dispatch_queue_create(const char *name, dispatch_queue_attr_t attr)
{
	dispatch_queue_t q = real.dispatch_queue_create(name, attr);

	pthread_mutex_lock(&count_lock);
	if (queue_count == 64)
		abort();
	queues[queue_count++] = q;
	pthread_mutex_unlock(&count_lock);
	return (q);
}

static void
nothing(void *arg)
{
	(void)arg;
}

/* What the guest has in the VM's memory map. */
static struct { uint64_t gpa; size_t size; } maps[256];
static int map_count;

hv_return_t
hv_vm_map(hv_uvaddr_t at, hv_gpaddr_t gpa, size_t size, hv_memory_flags_t flags)
{
	hv_return_t error = real.hv_vm_map(at, gpa, size, flags);

	if (error == HV_SUCCESS) {
		pthread_mutex_lock(&count_lock);
		if (map_count == 256)
			abort();
		maps[map_count].gpa = gpa;
		maps[map_count++].size = size;
		pthread_mutex_unlock(&count_lock);
	}
	return (error);
}

/* What is unmapped may be part of what was mapped. */
hv_return_t
hv_vm_unmap(hv_gpaddr_t gpa, size_t size)
{
	hv_return_t error = real.hv_vm_unmap(gpa, size);

	pthread_mutex_lock(&count_lock);
	for (int i = 0; error == HV_SUCCESS && i < map_count; i++) {
		uint64_t from = maps[i].gpa, to = from + maps[i].size;

		if (to <= gpa || from >= gpa + size)
			continue;
		maps[i--] = maps[--map_count];
		if (map_count > 254)
			abort();
		if (from < gpa) {
			maps[map_count].gpa = from;
			maps[map_count++].size = gpa - from;
		}
		if (to > gpa + size) {
			maps[map_count].gpa = gpa + size;
			maps[map_count++].size = to - gpa - size;
		}
	}
	pthread_mutex_unlock(&count_lock);
	return (error);
}

void
uvm_keep_unmap(void)
{
	while (map_count > 0) {
		map_count--;
		real.hv_vm_unmap(maps[map_count].gpa, maps[map_count].size);
	}
}
#endif

/* What the keeper calls. */
struct program { int argc; char **argv; };

static void *
run_main(void *arg)
{
	struct program *p = arg;

	exit(uvm_main(p->argc, p->argv));
}

static bool
start(struct keep *k, int argc, char **argv)
{
	static struct program p;

	if (k->size != sizeof(*k))
		return (false);
	uvm_keep = k;
	real = k->real;
	p = (struct program){ argc, argv };
#ifdef __APPLE__
	optreset = 1;
	optind = 1;
#else
	optind = 0;
#endif
	return (start_thread(NULL, run_main, &p, true) == 0);
}

struct call { void (*handler)(int); int sig; };

static void *
run_handler(void *arg)
{
	struct call *c = arg;

	c->handler(c->sig);
	return (NULL);
}

static int
take_signal(int sig)
{
	struct call *c;

	if (sig <= 0 || sig >= NSIG)
		return (0);
	for (struct source *s = sources; s != NULL; s = s->next)
		if (s->sig == sig)
			return (start_thread(NULL, run_source, s, true) == 0 ? 0 : sig);
#ifdef __APPLE__
	if (sig == SIGTERM && watches_sigterm) {
		kill(real.getpid(), sig);
		return (0);
	}
#else
	if (sig == SIGTERM && uvm_keep_sigterm())
		return (0);
#endif
	if (!signals[sig].set)
		return (sig);
	if (signals[sig].handler != SIG_IGN && (c = calloc(1, sizeof(*c))) != NULL) {
		*c = (struct call){ signals[sig].handler, sig };
		start_thread(NULL, run_handler, c, true);
	}
	return (0);
}

static int
wake_all(void)
{
	int left = 0;

	pthread_mutex_lock(&count_lock);
	for (struct thread *t = threads; t != NULL; t = t->next)
		if (!__atomic_load_n(&t->done, __ATOMIC_ACQUIRE)) {
			pthread_cond_t *c = __atomic_load_n(&t->cond, __ATOMIC_SEQ_CST);

			if (c != NULL)
				pthread_cond_broadcast(c);
			pthread_kill(t->id, KEEP_WAKE);
			left++;
		}
	pthread_mutex_unlock(&count_lock);
	for (int i = 0; i < KEEP_CPUS; i++) {
		pthread_cond_t *c = __atomic_load_n(&cpus[i].cond, __ATOMIC_SEQ_CST);

		if (c != NULL)
			pthread_cond_broadcast(c);
	}
	return (left);
}

static const char *
end(int ms)
{
	int left = 0, busy = 0;

	run_at_exits();
	__atomic_store_n(&ending, true, __ATOMIC_SEQ_CST);
	for (int i = 0; ; i++) {
		if (i % 20 == 0)
			uvm_stop_cpus();
		uvm_keep->cpus_wake();
		left = wake_all();
		busy = uvm_keep->cpus_busy();
		if (left == 0 && busy == 0)
			break;
		if (i >= ms)
			return (busy != 0 ? "a processor" : "a thread");
		real.usleep(1000);
	}
	while (threads != NULL) {
		struct thread *t = threads;

		threads = t->next;
		collect(t);
	}
#ifdef __APPLE__
	while (queue_count > 0) {
		dispatch_sync_f(queues[--queue_count], NULL, nothing);
		dispatch_release(queues[queue_count]);
	}
#endif
	uvm_keep_unmap();
	fflush(stdout);
	for (size_t i = 0; i < files.room; i++)
		if (files.at[i].key > GONE)
			real.fclose((FILE *)files.at[i].key);
	for (size_t i = 0; i < dirs.room; i++)
		if (dirs.at[i].key > GONE)
			real.closedir((DIR *)dirs.at[i].key);
	for (int fd = 0; fd < FDS; fd++)
		if (fds[fd])
			real.close(fd);
	for (size_t i = 0; i < range_count; i++)
		real.munmap((void *)ranges[i].from, ranges[i].to - ranges[i].from);
	for (size_t i = 0; i < blocks.room; i++)
		if (blocks.at[i].key > GONE) {
			memset((void *)blocks.at[i].key, 0, blocks.at[i].size);
			real.free((void *)blocks.at[i].key);
		}
	real.free(ranges);
	real.free(files.at);
	real.free(dirs.at);
	real.free(blocks.at);
	for (int sig = 1; sig < NSIG; sig++)
		if (signals[sig].ours)
			real.sigaction(sig, &signals[sig].before, NULL);
	return (NULL);
}

__attribute__((visibility("default"))) struct keep_guest uvm_keep_guest = {
	.size = sizeof(struct keep_guest), .start = start, .signal = take_signal, .end = end,
};
