#pragma once
/* Forced into every VMM source: what macOS's headers give them unasked. */
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/file.h>
#include <sys/param.h>
#include <sys/queue.h>
#include <sys/types.h>
#include <sys/vfs.h>
#include <time.h>
/* The VMM has its own. */
#undef powerof2
#undef CPU_AND
#undef CPU_CLR
#undef CPU_ISSET
#undef CPU_SET
#undef CPU_ZERO
#undef roundup
#define roundup(x, y) ((((x) + ((y) - 1)) / (y)) * (y))
#ifndef MAXPHYS
#define MAXPHYS (128 * 1024)
#endif
#ifndef OFF_MAX
#define OFF_MAX INT64_MAX
#endif
#define pthread_setname_np(name) ((void)(name))
int pthread_cond_timedwait_relative_np(pthread_cond_t *c, pthread_mutex_t *m,
    const struct timespec *rel);
static inline int compat_fls(int x) { return (x ? 32 - __builtin_clz((unsigned)x) : 0); }
static inline int compat_flsll(long long x) { return (x ? 64 - __builtin_clzll((unsigned long long)x) : 0); }
#define fls compat_fls
#define flsll compat_flsll
#define ffsl(x) __builtin_ffsl(x)
#define ffsll(x) __builtin_ffsll(x)
#ifdef NET_TAP
int net_tap_open(const char *path);
#define open(path, flags) net_tap_open(path)
#endif
