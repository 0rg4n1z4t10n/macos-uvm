/*
 * Stands in for mevent.c and its kqueue: a thread that polls the readable
 * descriptors and calls the SIGCONT handler of block_if.c all the time.
 */
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>
#include <xhyve/mevent.h>

struct mevent {
	int fd, on;
	enum ev_type type;
	void (*func)(int, enum ev_type, void *);
	void *param;
};
static struct mevent *events[16];
static int count;

static void *
run(void *arg)
{
	(void)arg;
	for (;;) {
		int n = __atomic_load_n(&count, __ATOMIC_ACQUIRE);

		for (int i = 0; i < n; i++) {
			struct mevent *e = events[i];
			struct pollfd p = { .fd = e->fd, .events = POLLIN };

			if (e->type == EVF_READ && (!__atomic_load_n(&e->on, __ATOMIC_ACQUIRE) || poll(&p, 1, 0) != 1))
				continue;
			e->func(e->fd, e->type, e->param);
		}
		usleep(50);
	}
	return (NULL);
}

struct mevent *
mevent_add(int fd, enum ev_type type, void (*func)(int, enum ev_type, void *), void *param)
{
	struct mevent *e = calloc(1, sizeof(*e));
	pthread_t t;

	*e = (struct mevent){ .fd = fd, .on = 1, .type = type, .func = func, .param = param };
	events[count] = e;
	__atomic_store_n(&count, count + 1, __ATOMIC_RELEASE);
	if (count == 1)
		pthread_create(&t, NULL, run, NULL);
	return (e);
}

int mevent_enable(struct mevent *e) { __atomic_store_n(&e->on, 1, __ATOMIC_RELEASE); return (0); }
int mevent_disable(struct mevent *e) { __atomic_store_n(&e->on, 0, __ATOMIC_RELEASE); return (0); }
int mevent_delete(struct mevent *e) { return (mevent_disable(e)); }
