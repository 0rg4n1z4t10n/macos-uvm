/*-
 * Copyright (c) 2015 xhyve developers
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY NETAPP, INC ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL NETAPP, INC OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 */

/* makeshift callout implementation based on OSv and FreeBSD */

#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <errno.h>
#include <pthread.h>
#include <sys/time.h>
#include <mach/mach.h>
#include <mach/mach_time.h>

#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_callout.h>

#define callout_cmp(a, b) ((a)->timeout < (b)->timeout)

static mach_timebase_info_data_t timebase_info;
static pthread_t callout_thread;
static pthread_mutex_t callout_mtx;
static pthread_cond_t callout_cnd;
static pthread_cond_t callout_done;
static struct callout *callout_queue;
static struct callout *callout_running;
/* When the thread wakes up by itself; 0: it is up, or on its way. */
static uint64_t callout_wake_at;
/* UVM_VMM_TIMER_SIGNAL=always: wake the thread for every reset, as before. */
static bool callout_always_signal;
static bool initialized = false;

static inline uint64_t nanos_to_abs(uint64_t nanos) {
  return (nanos * timebase_info.denom) / timebase_info.numer;
}

static inline uint64_t abs_to_nanos(uint64_t abs) {
  return (abs * timebase_info.numer) / timebase_info.denom;
}

static inline uint64_t sbt2mat(sbintime_t sbt) {
  uint64_t s, ns;

  s = (((uint64_t) sbt) >> 32);
  ns = (((uint64_t) 1000000000) * (uint32_t) sbt) >> 32;

  return (nanos_to_abs((s * 1000000000) + ns));
}

static inline void mat_to_ts(uint64_t mat, struct timespec *ts) {
  uint64_t ns;

  ns = abs_to_nanos(mat);

  ts->tv_sec = (ns / 1000000000);
  ts->tv_nsec = (ns % 1000000000);
}

void binuptime(struct bintime *bt) {
  uint64_t ns;

  ns = abs_to_nanos(mach_absolute_time());

  bt->sec = (ns / 1000000000);
  bt->frac = (((ns % 1000000000) * (((uint64_t) 1 << 63) / 500000000)));
}

void getmicrotime(struct timeval *tv) {
  uint64_t ns;

  ns = abs_to_nanos(mach_absolute_time());

  tv->tv_sec = (long) (ns / 1000000000);
  tv->tv_usec = (int) ((ns % 1000000000) / 1000);
}

static void callout_insert(struct callout *c) {
  struct callout *node = callout_queue;

  if (!node) {
    callout_queue = c;
    c->prev = NULL;
    c->next = NULL;
    c->queued = 1;
    return;
  }

  if (callout_cmp(c, node)) {
    node->prev = c;
    c->prev = NULL;
    c->next = node;
    callout_queue = c;
    c->queued = 1;
    return;
  }

  while (node->next) {
    if (callout_cmp(c, node->next)) {
      c->prev = node;
      c->next = node->next;
      node->next->prev = c;
      node->next = c;
      c->queued = 1;
      return;
    }
    node = node->next;
  }

  c->prev = node;
  c->next = NULL;
  node->next = c;
  c->queued = 1;
}

static void callout_remove(struct callout *c) {
  if (!c->queued) {
    return;
  }

  if (c->prev) {
    c->prev->next = c->next;
  } else {
    callout_queue = c->next;
  }

  if (c->next) {
    c->next->prev = c->prev;
  }

  c->prev = NULL;
  c->next = NULL;
  c->queued = 0;
}

#ifdef __APPLE__
/*
 * XNU lets an ordinary thread's timed wait run over by an eighth, up to 1 ms, and has it queue behind the busy vCPUs
 * when it wakes. The guest's timers are as late as this thread. UVM_VMM_TIMER_THREAD=ordinary, to compare.
 */
static void callout_thread_realtime(void) {
  thread_time_constraint_policy_data_t policy = {
    .period = 0,
    .computation = (uint32_t)nanos_to_abs(100000),
    .constraint = (uint32_t)nanos_to_abs(500000),
    .preemptible = TRUE,
  };
  const char *kind = getenv("UVM_VMM_TIMER_THREAD");

  if (kind == NULL || strcmp(kind, "ordinary") != 0) {
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY,
      (thread_policy_t)&policy, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
  }
}
#endif

static void *callout_thread_func(UNUSED void *arg) {
  struct callout *c;
  struct timespec ts;
  uint64_t mat;
  void (*handler)(void *);
  void *argument;

  pthread_setname_np("callout");
#ifdef __APPLE__
  callout_thread_realtime();
#endif

  pthread_mutex_lock(&callout_mtx);

  while (true) {
    /* the queue may have changed in any way since the last look at it */
    c = callout_queue;

    if (!c) {
      callout_wake_at = UINT64_MAX;
      pthread_cond_wait(&callout_cnd, &callout_mtx);
      callout_wake_at = 0;
      continue;
    }

    mat = mach_absolute_time();
    if (mat < c->timeout) {
      mat_to_ts(c->timeout - mat, &ts);
      callout_wake_at = c->timeout;
      pthread_cond_timedwait_relative_np(&callout_cnd, &callout_mtx, &ts);
      callout_wake_at = 0;
      continue;
    }

    callout_remove(c);
    __atomic_and_fetch(&c->flags, ~CALLOUT_PENDING, __ATOMIC_ACQ_REL);
    handler = c->callout;
    argument = c->argument;
    callout_running = c;

    pthread_mutex_unlock(&callout_mtx);
    handler(argument);
    pthread_mutex_lock(&callout_mtx);

    /* the handler may have freed the callout: compare it, don't use it */
    callout_running = NULL;
    pthread_cond_broadcast(&callout_done);
  }

  return NULL;
}

void callout_init(struct callout *c, int mpsafe) {
  if (!mpsafe) {
    abort();
  }

  memset(c, 0, sizeof(struct callout));
}

static int callout_stop_locked(struct callout *c) {
  int pending = c->queued;

  callout_remove(c);
  __atomic_and_fetch(&c->flags, ~(CALLOUT_ACTIVE | CALLOUT_PENDING), __ATOMIC_ACQ_REL);

  return (pending);
}

int callout_stop_safe(struct callout *c, int drain) {
  pthread_mutex_lock(&callout_mtx);
  if (drain && !pthread_equal(pthread_self(), callout_thread)) {
    callout_remove(c);
    while (callout_running == c) {
      pthread_cond_wait(&callout_done, &callout_mtx);
    }
  }
  callout_stop_locked(c);
  pthread_mutex_unlock(&callout_mtx);
  return 0;
}

int callout_reset_sbt(struct callout *c, sbintime_t sbt,
  UNUSED sbintime_t precision, void (*ftn)(void *), void *arg, int flags)
{
  int result;
  bool too_late;

  pthread_mutex_lock(&callout_mtx);

  result = callout_stop_locked(c);

  c->timeout = sbt2mat(sbt);

  if (flags != C_ABSOLUTE) {
    c->timeout += mach_absolute_time();
  }

  c->callout = ftn;
  c->argument = arg;
  __atomic_or_fetch(&c->flags, CALLOUT_PENDING | CALLOUT_ACTIVE, __ATOMIC_ACQ_REL);

  callout_insert(c);

  /* A thread that wakes up early looks again, so most resets need no signal. */
  too_late = c->timeout < callout_wake_at || callout_always_signal;
  if (too_late) {
    callout_wake_at = 0;
  }

  pthread_mutex_unlock(&callout_mtx);

  if (too_late) {
    pthread_cond_signal(&callout_cnd);
  }

  return (result);
}

void callout_system_init(void) {
  callout_always_signal = getenv("UVM_VMM_TIMER_SIGNAL") != NULL;
  if (initialized) {
    return;
  }

  mach_timebase_info(&timebase_info);

  if (pthread_mutex_init(&callout_mtx, NULL)) {
    abort();
  }

  if (pthread_cond_init(&callout_cnd, NULL)) {
    abort();
  }

  if (pthread_cond_init(&callout_done, NULL)) {
    abort();
  }

  callout_queue = NULL;

  if (pthread_create(&callout_thread, /*&attr*/ NULL, &callout_thread_func,
    NULL))
  {
    abort();
  }

  initialized = true;
}

//static void callout_queue_print(void) {
//  struct callout *node;
//
//  pthread_mutex_lock(&callout_mtx);
//  for (node = callout_queue; node; node = node->next) {
//    printf("t:%llu -> ", abs_to_nanos(node->timeout));
//    if (!node->next) {
//      break;
//    }
//  }
//  pthread_mutex_unlock(&callout_mtx);
//  printf("NULL\n");
//}

//void fire (void *arg) {
//  printf("fire!\n");
//}
//
//int main(void) {
//  struct callout a;
//  sbintime_t sbt;
//  printf("xhyve_timer\n");
//  callout_system_init();
//  callout_init(&a, 1);
//  sbt = ((sbintime_t) (((uint64_t) 3) << 32));
//  callout_reset_sbt(&a, sbt, 0, &fire, NULL, 0);
//  while (1);
//  return 0;
//}
