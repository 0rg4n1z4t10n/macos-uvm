/*
 * mevent.c: what is asked of it before its thread runs, and from other
 * threads while it does, takes effect.
 */
#include "check.h"
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <unistd.h>
#include <xhyve/mevent.h>

#define GET(x) __atomic_load_n(&(x), __ATOMIC_SEQ_CST)
#define ADD(x, n) __atomic_add_fetch(&(x), n, __ATOMIC_SEQ_CST)

struct source {
	int fd[2];
	struct mevent *ev;
	int bytes;
};

static int sigs;

static void
on_read(int fd, enum ev_type type, void *arg)
{
	struct source *s = arg;
	char c;

	CHECK(type == EVF_READ && fd == s->fd[0]);
	if (read(fd, &c, 1) == 1)
		ADD(s->bytes, 1);
}

static void on_sig(int s, enum ev_type t, void *arg) { (void)s, (void)t, (void)arg; ADD(sigs, 1); }

static void
add(struct source *s)
{
	*s = (struct source){ 0 };
	CHECK(pipe(s->fd) == 0);
	s->ev = mevent_add(s->fd[0], EVF_READ, on_read, s);
	CHECK(s->ev != NULL);
}

static void put(struct source *s) { CHECK(write(s->fd[1], "x", 1) == 1); }

static bool
reaches(int *v, int n)
{
	for (int ms = 0; ms < 1000 && GET(*v) < n; ms++)
		usleep(1000);
	return (GET(*v) == n);
}

static void *dispatch(void *arg) { (void)arg; mevent_dispatch(); return (NULL); }

/* The guest programs its serial port before the main thread gets here. */
static void
test_before_dispatch(void)
{
	static struct source enabled, disabled, both, null;
	pthread_t t;

	mevent_add(SIGCONT, EVF_SIGNAL, on_sig, NULL);
	add(&enabled);
	add(&disabled);
	add(&both);
	null.fd[0] = open("/dev/null", O_RDWR);
	null.ev = mevent_add(null.fd[0], EVF_READ, on_read, &null);
	CHECK(mevent_enable(enabled.ev) == 0);
	CHECK(mevent_disable(disabled.ev) == 0);
	CHECK(mevent_disable(both.ev) == 0 && mevent_enable(both.ev) == 0);
	pthread_create(&t, NULL, dispatch, NULL);
	put(&enabled);
	put(&disabled);
	put(&both);
	CHECK(reaches(&enabled.bytes, 1));
	CHECK(reaches(&both.bytes, 1));
	usleep(20000);
	CHECK(GET(disabled.bytes) == 0);
	CHECK(mevent_enable(disabled.ev) == 0);
	CHECK(reaches(&disabled.bytes, 1));
	usleep(20000);
	kill(getpid(), SIGCONT);
	CHECK(reaches(&sigs, 1));
}

static void *
toggle(void *arg)
{
	struct source *s = arg;

	for (int i = 0; i < 3000; i++) {
		CHECK(mevent_disable(s->ev) == 0);
		CHECK(mevent_enable(s->ev) == 0);
	}
	return (NULL);
}

static void
test_toggle(void)
{
	static struct source s[4];
	pthread_t t[4];

	for (int i = 0; i < 4; i++) {
		add(&s[i]);
		pthread_create(&t[i], NULL, toggle, &s[i]);
	}
	for (int n = 0; n < 200; n++)
		for (int i = 0; i < 4; i++)
			put(&s[i]);
	for (int i = 0; i < 4; i++) {
		pthread_join(t[i], NULL);
		CHECK(reaches(&s[i].bytes, 200));
		CHECK(mevent_delete(s[i].ev) == 0);
	}
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(60);
	RUN(test_before_dispatch());
	RUN(test_toggle());
	return (0);
}
