/* The macOS calls the VMM makes, on Linux. */
#include <errno.h>
#include <fcntl.h>
#include <linux/if.h>
#include <linux/if_tun.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/eventfd.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/event.h>
#include <sys/sysctl.h>
#include <Block.h>
#include "kvm.h"
#ifdef UVM_KEPT
#include "../keep/keep.h"
#endif

int
mach_timebase_info(mach_timebase_info_data_t *i)
{
	i->numer = i->denom = 1;
	return (0);
}

uint64_t
mach_absolute_time(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ((uint64_t)ts.tv_sec * NSEC_PER_SEC + (uint64_t)ts.tv_nsec);
}

int
clock_get_time(clock_serv_t c, mach_timespec_t *out)
{
	struct timespec ts;

	(void)c;
	clock_gettime(CLOCK_REALTIME, &ts);
	out->tv_sec = (unsigned)ts.tv_sec;
	out->tv_nsec = (int)ts.tv_nsec;
	return (0);
}

int
pthread_cond_timedwait_relative_np(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *rel)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	ts.tv_sec += rel->tv_sec;
	ts.tv_nsec += rel->tv_nsec;
	if (ts.tv_nsec >= (long)NSEC_PER_SEC) {
		ts.tv_nsec -= (long)NSEC_PER_SEC;
		ts.tv_sec++;
	}
	return (pthread_cond_clockwait(c, m, CLOCK_MONOTONIC, &ts));
}

int
sysctlbyname(const char *name, void *old, size_t *oldlen, void *new, size_t newlen)
{
	(void)new, (void)newlen;
	if (strcmp(name, "machdep.tsc.frequency") == 0 && *oldlen == sizeof(uint64_t)) {
		*(uint64_t *)old = uvm_kvm_tsc_hz();
		return (0);
	}
	if (strcmp(name, "hw.optional.avx1_0") == 0 && *oldlen == sizeof(uint32_t)) {
		*(uint32_t *)old = __builtin_cpu_supports("avx") != 0;
		return (0);
	}
	errno = ENOENT;
	return (-1);
}

/*
 * kqueue on epoll, for mevent.c: level-triggered descriptors, periodic timers
 * and SIGTERM. A regular file or /dev/null, which epoll refuses, is reported
 * as an error like macOS does for /dev/null.
 */
struct knote {
	struct kevent ev;
	int fd;		/* what epoll watches */
		struct knote *next;
};
static struct knote *notes;

/* SIGTERM is the guest's power button once pm.c watches it. */
static int term_fd = -1;

#ifdef UVM_KEPT
bool
uvm_keep_sigterm(void)
{
	int fd = __atomic_load_n(&term_fd, __ATOMIC_ACQUIRE);

	return (fd >= 0 && eventfd_write(fd, 1) == 0);
}
#else
static void *
term_thread(void *arg)
{
	sigset_t set;
	int fd, sig;

	(void)arg;
	sigemptyset(&set);
	sigaddset(&set, SIGTERM);
	while (sigwait(&set, &sig) == 0) {
		if ((fd = __atomic_load_n(&term_fd, __ATOMIC_ACQUIRE)) < 0)
			_exit(128 + SIGTERM);
		eventfd_write(fd, 1);
	}
	return (NULL);
}
#endif

static uint32_t
events_of(const struct knote *k)
{
	return (k->ev.filter == EVFILT_WRITE ? EPOLLOUT : EPOLLIN);
}

static int
change(int kq, const struct kevent *c)
{
	struct knote *k, **p;
	struct epoll_event e;

	for (p = &notes; (k = *p) != NULL; p = &k->next)
		if (k->ev.ident == c->ident && k->ev.filter == c->filter)
			break;
	if (c->flags & EV_DELETE) {
		if (k == NULL)
			return (ENOENT);
		epoll_ctl(kq, EPOLL_CTL_DEL, k->fd, NULL);
		if (k->ev.filter == EVFILT_SIGNAL)
			__atomic_store_n(&term_fd, -1, __ATOMIC_RELEASE);
		close(k->fd);
		*p = k->next;
		free(k);
		return (0);
	}
	if (k == NULL) {
		if ((c->flags & EV_ADD) == 0)
			return (ENOENT);
		k = calloc(1, sizeof(*k));
		k->ev = *c;
		k->fd = -1;
		if (c->filter == EVFILT_TIMER) {
			struct itimerspec it = { .it_interval = { c->data / 1000, c->data % 1000 * 1000000 } };

			it.it_value = it.it_interval;
			k->fd = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
			timerfd_settime(k->fd, 0, &it, NULL);
		} else if (c->filter == EVFILT_SIGNAL && c->ident == SIGTERM) {
			k->fd = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
			__atomic_store_n(&term_fd, k->fd, __ATOMIC_RELEASE);
		} else {
			/* A second registration of one descriptor (read and write) needs its own number. */
			k->fd = dup((int)c->ident);
		}
		e = (struct epoll_event){ .events = c->flags & EV_DISABLE ? 0 : events_of(k), .data.ptr = k };
		if (k->fd < 0 || epoll_ctl(kq, EPOLL_CTL_ADD, k->fd, &e) != 0) {
			int err = errno;

			if (k->fd >= 0)
				close(k->fd);
			free(k);
			return (err == EPERM ? EINVAL : err);
		}
		k->next = notes;
		notes = k;
		return (0);
	}
	k->ev.udata = c->udata;
	e = (struct epoll_event){ .events = c->flags & EV_DISABLE ? 0 : events_of(k), .data.ptr = k };
	return (epoll_ctl(kq, EPOLL_CTL_MOD, k->fd, &e) == 0 ? 0 : errno);
}

int
kqueue(void)
{
#ifndef UVM_KEPT
	pthread_t t;

	pthread_create(&t, NULL, term_thread, NULL);
	pthread_detach(t);
#endif
	return (epoll_create1(EPOLL_CLOEXEC));
}

int
kevent(int kq, const struct kevent *changes, int nchanges, struct kevent *events, int nevents, const struct timespec *ts)
{
	struct epoll_event got[64];
	char drain[1024];
	int e, n, out = 0;

	(void)ts;
	for (int i = 0; i < nchanges; i++)
		if ((e = change(kq, &changes[i])) != 0) {
			errno = e;
			return (-1);
		}
	if (nevents == 0)
		return (0);
	if ((n = epoll_wait(kq, got, nevents < 64 ? nevents : 64, -1)) < 0)
		return (-1);
	for (int i = 0; i < n; i++) {
		struct knote *k = got[i].data.ptr;

		if (k->ev.filter == EVFILT_TIMER || k->ev.filter == EVFILT_SIGNAL)
			while (read(k->fd, drain, sizeof(drain)) > 0)
				;
		events[out] = k->ev;
		events[out].flags = got[i].events & (EPOLLHUP | EPOLLRDHUP) ? EV_EOF : 0;
		out++;
	}
	return (out);
}

struct dispatch_queue {
	pthread_mutex_t one;
};
#ifndef UVM_KEPT
struct dispatch_source {
	int type, signal;
	dispatch_queue_t queue;
	dispatch_block_t block;
	uint64_t start, every;
};

static void
sleep_ns(uint64_t ns)
{
	struct timespec ts = { (time_t)(ns / NSEC_PER_SEC), (long)(ns % NSEC_PER_SEC) };

	while (nanosleep(&ts, &ts) != 0 && errno == EINTR)
		;
}

static void
run_block(struct dispatch_source *s)
{
	if (s->queue != NULL)
		pthread_mutex_lock(&s->queue->one);
	s->block();
	if (s->queue != NULL)
		pthread_mutex_unlock(&s->queue->one);
}

static void *
source_thread(void *arg)
{
	struct dispatch_source *s = arg;
	sigset_t set;
	int sig;

	if (s->type == DISPATCH_SOURCE_TYPE_SIGNAL) {
		sigemptyset(&set);
		sigaddset(&set, s->signal);
		while (sigwait(&set, &sig) == 0)
			run_block(s);
	}
	sleep_ns(s->start);
	run_block(s);
	while (s->every != 0) {
		sleep_ns(s->every);
		run_block(s);
	}
	Block_release(s->block);
	free(s);
	return (NULL);
}

#endif

dispatch_queue_t
dispatch_queue_create(const char *name, int kind)
{
	dispatch_queue_t q = calloc(1, sizeof(*q));

	(void)name, (void)kind;
	pthread_mutex_init(&q->one, NULL);
	return (q);
}

#ifndef UVM_KEPT
dispatch_source_t
dispatch_source_create(int type, uintptr_t handle, unsigned long mask, dispatch_queue_t q)
{
	struct dispatch_source *s = calloc(1, sizeof(*s));

	(void)mask;
	s->type = type;
	s->queue = q;
	s->signal = (int)handle;
	return (s);
}

void
dispatch_source_set_event_handler(dispatch_source_t s, dispatch_block_t block)
{
	s->block = Block_copy(block);
}

void
dispatch_source_set_timer(dispatch_source_t s, dispatch_time_t start, uint64_t every, uint64_t leeway)
{
	(void)leeway;
	s->start = start;
	s->every = every;
}

void
dispatch_resume(dispatch_source_t s)
{
	pthread_t t;

	pthread_create(&t, NULL, source_thread, s);
	pthread_detach(t);
}

void
dispatch_after(dispatch_time_t ns, dispatch_queue_t q, dispatch_block_t block)
{
	dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);

	dispatch_source_set_event_handler(s, block);
	dispatch_source_set_timer(s, ns, 0, 0);
	dispatch_resume(s);
}

/* sigwait takes signals that every thread blocks. */
__attribute__((constructor)) static void
block_signals(void)
{
	sigset_t set;

	sigemptyset(&set);
	sigaddset(&set, SIGUSR1);
	sigaddset(&set, SIGUSR2);
	sigaddset(&set, SIGQUIT);
	sigaddset(&set, SIGTERM);
	sigprocmask(SIG_BLOCK, &set, NULL);
}
#endif

/* pci_virtio_net_tap.c opens /dev/NAME, a tap device on macOS. */
int
net_tap_open(const char *path)
{
	struct ifreq ifr = { .ifr_flags = IFF_TAP | IFF_NO_PI };
	int fd = open("/dev/net/tun", O_RDWR | O_CLOEXEC);

	if (fd < 0)
		return (-1);
	snprintf(ifr.ifr_name, sizeof(ifr.ifr_name), "%s", strrchr(path, '/') + 1);
	if (ioctl(fd, TUNSETIFF, &ifr) != 0) {
		close(fd);
		return (-1);
	}
	return (fd);
}
