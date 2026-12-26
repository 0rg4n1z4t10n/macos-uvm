#pragma once
#include <time.h>
typedef int clock_serv_t;
typedef struct { unsigned int tv_sec; int tv_nsec; } mach_timespec_t;
#define CALENDAR_CLOCK 1
#define mach_host_self() 0
#define mach_task_self() 0
#define host_get_clock_service(h, c, p) ((void)(*(p) = 0))
#define mach_port_deallocate(t, p) ((void)(p))
int clock_get_time(clock_serv_t c, mach_timespec_t *ts);
