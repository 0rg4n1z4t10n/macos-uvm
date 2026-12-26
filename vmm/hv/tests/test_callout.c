/*
 * vmm_callout.c, the timers behind every emulated clock: a callout runs once,
 * at the last time it was given.
 */
#include "check.h"
#include <pthread.h>
#include <stdbool.h>
#include <unistd.h>
#include <xhyve/vmm/vmm_callout.h>

struct timer {
	struct callout c;
	pthread_mutex_t mtx;
	sbintime_t due;
	int fired, early, handler_ms;
	bool running;
};

/* The same steps as the handlers of the emulated timers. */
static void
handler(void *arg)
{
	struct timer *t = arg;

	__atomic_store_n(&t->running, true, __ATOMIC_SEQ_CST);
	pthread_mutex_lock(&t->mtx);
	if (!callout_pending(&t->c) && callout_active(&t->c)) {
		callout_deactivate(&t->c);
		if (sbinuptime() + SBT_1US < t->due)
			t->early++;
		t->fired++;
	}
	pthread_mutex_unlock(&t->mtx);
	usleep((useconds_t)t->handler_ms * 1000);
	__atomic_store_n(&t->running, false, __ATOMIC_SEQ_CST);
}

static void
init(struct timer *t)
{
	*t = (struct timer){ 0 };
	pthread_mutex_init(&t->mtx, NULL);
	callout_init(&t->c, 1);
}

static void
arm(struct timer *t, int us)
{
	pthread_mutex_lock(&t->mtx);
	t->due = sbinuptime() + us * SBT_1US;
	t->fired = 0;
	callout_reset_sbt(&t->c, t->due, 0, handler, t, C_ABSOLUTE);
	pthread_mutex_unlock(&t->mtx);
}

static int
fired(struct timer *t)
{
	pthread_mutex_lock(&t->mtx);
	int n = t->fired;
	pthread_mutex_unlock(&t->mtx);
	return (n);
}

static bool
fires(struct timer *t, int ms)
{
	for (; ms > 0 && fired(t) == 0; ms--)
		usleep(1000);
	return (fired(t) == 1);
}

static void
test_moved_behind_another(void)
{
	struct timer a, b;

	init(&a);
	init(&b);
	arm(&a, 40000);
	arm(&b, 80000);
	usleep(5000);
	arm(&a, 150000);
	usleep(70000);
	CHECK(fired(&a) == 0);
	CHECK(fires(&b, 500) && b.early == 0);
	CHECK(fires(&a, 500) && a.early == 0);
	callout_drain(&a.c);
	callout_drain(&b.c);
}

static void
test_moved_as_it_expires(int rounds)
{
	struct timer t;

	init(&t);
	for (int i = 0; i < rounds; i++) {
		arm(&t, 200);
		usleep(100 + (useconds_t)(rand() % 100));
		arm(&t, 1000);
		CHECK(fires(&t, 500));
		CHECK(t.early == 0);
	}
	callout_drain(&t.c);
}

static void
test_stop(void)
{
	struct timer t;

	init(&t);
	arm(&t, 20000);
	callout_stop(&t.c);
	usleep(40000);
	CHECK(fired(&t) == 0);
	arm(&t, 1000);
	CHECK(fires(&t, 500));
	callout_drain(&t.c);
}

static void
test_drain(void)
{
	struct timer t;
	double start = now_s();

	init(&t);
	arm(&t, 60000000);
	callout_drain(&t.c);
	CHECK(fired(&t) == 0 && now_s() - start < 1);
	t.handler_ms = 50;
	for (int i = 0; i < 5; i++) {
		arm(&t, 0);
		while (!__atomic_load_n(&t.running, __ATOMIC_SEQ_CST))
			;
		callout_drain(&t.c);
		CHECK(!__atomic_load_n(&t.running, __ATOMIC_SEQ_CST));
	}
	callout_drain(&t.c);
}

static void
test_getmicrotime(void)
{
	struct timeval tv;
	double diff;

	getmicrotime(&tv);
	diff = now_s() - (double)tv.tv_sec - tv.tv_usec / 1e6;
	CHECK(tv.tv_usec >= 0 && tv.tv_usec < 1000000 && diff >= -1e-3 && diff < 1);
}

int
main(void)
{
	int scale = getenv("TEST_SCALE") ? atoi(getenv("TEST_SCALE")) : 1;

	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(30);
	callout_system_init();
	RUN(test_moved_behind_another());
	RUN(test_moved_as_it_expires(1000 / scale));
	RUN(test_stop());
	RUN(test_drain());
	RUN(test_getmicrotime());
	return (0);
}
