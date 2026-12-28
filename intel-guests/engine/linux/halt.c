/* The engine's halt.h with a futex in place of Apple's kqueue. Its hints to Apple's scheduler do nothing here. */
#include "halt.h"
#include <linux/futex.h>
#include <mach/mach_time.h>
#include <stddef.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

bool engine_sleeper_init(EngineSleeper *s) {
	s->asleep = false;
	s->queue = 0;
	return true;
}

void engine_sleeper_begin(EngineSleeper *s) {
	__atomic_store_n(&s->asleep, true, __ATOMIC_SEQ_CST);
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
}

void engine_sleeper_wait(EngineSleeper *s, uint64_t deadline) {
	struct timespec t;
	uint64_t now = mach_absolute_time(), ns;

	if (__atomic_exchange_n(&s->queue, 0, __ATOMIC_SEQ_CST) != 0 || (deadline != 0 && deadline <= now))
		return;
	ns = (deadline - now) * 125 / 3;
	t = (struct timespec){ .tv_sec = (time_t)(ns / 1000000000), .tv_nsec = (long)(ns % 1000000000) };
	syscall(SYS_futex, &s->queue, FUTEX_WAIT_PRIVATE, 0, deadline != 0 ? &t : NULL, NULL, 0);
	__atomic_store_n(&s->queue, 0, __ATOMIC_SEQ_CST);
}

void engine_sleeper_end(EngineSleeper *s) { __atomic_store_n(&s->asleep, false, __ATOMIC_RELAXED); }

void engine_sleeper_wake(EngineSleeper *s) {
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	if (!__atomic_load_n(&s->asleep, __ATOMIC_RELAXED))
		return;
	__atomic_store_n(&s->queue, 1, __ATOMIC_SEQ_CST);
	syscall(SYS_futex, &s->queue, FUTEX_WAKE_PRIVATE, 1, NULL, NULL, 0);
}

void engine_burst_configure(uint64_t deadline_ns) { (void)deadline_ns; }
void engine_burst_halt(void) {}
void engine_burst_resume(void) {}
