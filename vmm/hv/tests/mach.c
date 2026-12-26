/* The mach and Darwin calls that the VMM's sources make, on Linux. */
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <time.h>
#include <mach/mach.h>
#include <mach/mach_time.h>

#define NS 1000000000ull

int
mach_timebase_info(mach_timebase_info_data_t *i)
{
	/* As on Apple silicon, where a tick is not a nanosecond. */
	i->numer = 125;
	i->denom = 3;
	return (0);
}

uint64_t
mach_absolute_time(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (((uint64_t)ts.tv_sec * NS + (uint64_t)ts.tv_nsec) * 3 / 125);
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
	uint64_t ns;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	ns = (uint64_t)ts.tv_nsec + (uint64_t)rel->tv_nsec;
	ts.tv_nsec = (long)(ns % NS);
	/* glibc rejects what doesn't fit; nobody waits that long. */
	ts.tv_sec += (time_t)(ns / NS) + (rel->tv_sec > 1 << 30 ? 1 << 30 : rel->tv_sec);
	return (pthread_cond_clockwait(c, m, CLOCK_MONOTONIC, &ts));
}
