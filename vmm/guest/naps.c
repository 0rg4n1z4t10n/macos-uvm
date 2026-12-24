/* Test tool: naps [SECONDS]... Do timers go off, and on time? Sleeps with select and kevent, short ones in four processes at once, first with
 * idle processors and then with busy ones; a short timer beside a long one; then idle sleeps of SECONDS. One line for each kind:
 * how many, the median and the worst lateness in ms, and how many came early. */
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define TASKS 4

static double now(void)
{
	struct timespec t;
	clock_gettime(CLOCK_UPTIME_RAW, &t);
	return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6;
}

static int compare(const void *a, const void *b)
{
	double x = *(const double *)a, y = *(const double *)b;
	return (x > y) - (x < y);
}

static void nap(int kq, double ms, int beside)
{
	if (kq < 0) {
		struct timeval tv = {(time_t)(ms / 1e3), (suseconds_t)((ms - 1e3 * (int)(ms / 1e3)) * 1e3)};
		select(0, NULL, NULL, NULL, &tv);
		return;
	}
	struct kevent e[2], got;
	EV_SET(&e[0], 1, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_USECONDS | NOTE_CRITICAL, (intptr_t)(ms * 1e3), NULL);
	EV_SET(&e[1], 2, EVFILT_TIMER, EV_ADD | EV_ONESHOT, NOTE_USECONDS | NOTE_CRITICAL, 1000000, NULL);
	kevent(kq, beside ? &e[1] : e, 1, NULL, 0, NULL);
	if (beside)
		kevent(kq, e, 1, NULL, 0, NULL);
	do
		kevent(kq, NULL, 0, &got, 1, NULL);
	while (got.ident != 1);
	if (beside) {
		EV_SET(&e[1], 2, EVFILT_TIMER, EV_DELETE, 0, 0, NULL);
		kevent(kq, &e[1], 1, NULL, 0, NULL);
	}
}

static void series(const char *name, double ms, int count, int with_kevent, int beside)
{
	double *late = malloc((size_t)count * TASKS * sizeof *late);
	int out[2], early = 0, n = 0;
	pid_t tasks[TASKS];

	pipe(out);
	for (int task = 0; task < TASKS; task++)
		if ((tasks[task] = fork()) == 0) {
			int kq = with_kevent ? kqueue() : -1;
			for (int i = 0; i < count; i++) {
				double began = now(), lateness;
				nap(kq, ms, beside);
				lateness = now() - began - ms;
				write(out[1], &lateness, sizeof lateness);
			}
			_exit(0);
		}
	close(out[1]);
	while (n < count * TASKS && read(out[0], &late[n], sizeof *late) == sizeof *late)
		early += late[n++] < -0.001;
	close(out[0]);
	for (int task = 0; task < TASKS; task++)
		waitpid(tasks[task], NULL, 0);
	qsort(late, (size_t)n, sizeof *late, compare);
	if (n > 0)
		printf("%-28s %8.1f ms: %4d of %4d, late by %.3f, 99%% %.3f, worst %.3f, early %d\n", name, ms, n, count * TASKS,
		    late[n / 2], late[n * 99 / 100], late[n - 1], early);
	fflush(stdout);
	free(late);
}

int main(int argc, char **argv)
{
	pid_t busy[TASKS];

	setvbuf(stdout, NULL, _IOLBF, 0);
	for (int round = 0; round < 2; round++) {
		const char *kinds[2][3] = {{"select", "kevent", "kevent beside a longer one"}, {"select, busy", "kevent, busy", "beside a longer one, busy"}};
		for (int k = 0; k < 3; k++) {
			series(kinds[round][k], 0.1, 300, k > 0, k == 2);
			series(kinds[round][k], 1, 300, k > 0, k == 2);
			series(kinds[round][k], 10, 100, k > 0, k == 2);
		}
		series(kinds[round][0], 1000, 3, 0, 0);
		if (round == 0)
			for (int i = 0; i < TASKS; i++)
				if ((busy[i] = fork()) == 0)
					for (;;)
						;
	}
	for (int i = 0; i < TASKS; i++) {
		kill(busy[i], SIGKILL);
		waitpid(busy[i], NULL, 0);
	}
	for (int i = 1; i < argc; i++) {
		double ms = atof(argv[i]) * 1e3, began = now();
		nap(-1, ms, 0);
		printf("idle %.1f s: late by %.3f ms\n", ms / 1e3, now() - began - ms);
	}
	return 0;
}
