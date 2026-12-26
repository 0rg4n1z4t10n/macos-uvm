/* UVM_VMM_MARKS=1: print how long each step of a start takes. */
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <mach/mach_time.h>
#include <xhyve/marks.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static mach_timebase_info_data_t base;
static uint64_t first, last;
static bool on;

static void
begin(void)
{
	mach_timebase_info(&base);
	on = getenv("UVM_VMM_MARKS") != NULL;
	first = last = mach_absolute_time();
}

void
uvm_mark(const char *done)
{
	uint64_t now, step, total;

	pthread_once(&once, begin);
	if (!on)
		return;
	now = mach_absolute_time();
	step = (now - last) * base.numer / base.denom / 1000;
	total = (now - first) * base.numer / base.denom / 1000;
	last = now;
	fprintf(stderr, "uvm-vmm: mark %7llu us (+%6llu) %s\r\n", (unsigned long long)total,
	    (unsigned long long)step, done);
}
