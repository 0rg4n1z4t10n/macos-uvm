/*
 * One kqueue on Linux, with what mevent.c can run into on macOS: a change to
 * an event that isn't there fails, as does watching /dev/null, and the first
 * failed change ends the call when there is no room to report it. A readable
 * descriptor is reported for as long as it is readable.
 */
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <string.h>
#include <sys/event.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

struct knote { struct kevent ev; int on, used; };
static struct knote notes[64];
static int signals[65];

static void on_signal(int s) { __atomic_fetch_add(&signals[s], 1, __ATOMIC_SEQ_CST); }

int kqueue(void) { return (dup(2)); }

static struct knote *
find(const struct kevent *c)
{
	for (int i = 0; i < 64; i++)
		if (notes[i].used && notes[i].ev.ident == c->ident && notes[i].ev.filter == c->filter)
			return (&notes[i]);
	return (NULL);
}

static int
change(const struct kevent *c)
{
	struct knote *k = find(c);
	struct stat st;

	if (k == NULL && (c->flags & EV_ADD) == 0)
		return (ENOENT);
	if (c->flags & EV_DELETE) {
		k->used = 0;
		return (0);
	}
	if (c->filter == EVFILT_READ && fstat((int)c->ident, &st) != 0)
		return (EBADF);
	if (c->filter == EVFILT_READ && S_ISCHR(st.st_mode) && st.st_rdev == makedev(1, 3))
		return (EINVAL);
	if (k == NULL) {
		for (k = notes; k->used; k++)
			;
		k->used = k->on = 1;
		k->ev = *c;
	}
	if (c->flags & EV_ADD)
		k->ev.udata = c->udata;
	if (c->flags & EV_ENABLE)
		k->on = 1;
	if (c->flags & EV_DISABLE)
		k->on = 0;
	return (0);
}

int
kevent(int kq, const struct kevent *changes, int nchanges, struct kevent *events, int nevents, const struct timespec *ts)
{
	struct pollfd p[64];
	struct knote *of[64];
	int e, got = 0, n;

	(void)kq, (void)ts;
	for (int i = 0; i < nchanges; i++)
		if ((e = change(&changes[i])) != 0) {
			errno = e;
			return (-1);
		}
	if (nevents == 0)
		return (0);
	while (got == 0) {
		n = 0;
		for (int i = 0; i < 64; i++) {
			struct knote *k = &notes[i];

			if (!k->used || !k->on)
				continue;
			if (k->ev.filter == EVFILT_SIGNAL) {
				struct sigaction sa;

				/* macOS also counts signals that are ignored. */
				sigaction((int)k->ev.ident, NULL, &sa);
				if (sa.sa_handler != on_signal)
					signal((int)k->ev.ident, on_signal);
				if (__atomic_exchange_n(&signals[k->ev.ident], 0, __ATOMIC_SEQ_CST) > 0)
					events[got++] = k->ev;
			} else if (k->ev.filter == EVFILT_READ) {
				p[n] = (struct pollfd){ .fd = (int)k->ev.ident, .events = POLLIN };
				of[n++] = k;
			}
		}
		/* The timeout is for signals. */
		if (poll(p, (nfds_t)n, got > 0 ? 0 : 5) > 0)
			for (int i = 0; i < n && got < nevents; i++)
				if (p[i].revents != 0)
					events[got++] = of[i]->ev;
	}
	return (got);
}
