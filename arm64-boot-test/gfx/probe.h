#pragma once
#include <IOSurface/IOSurfaceRef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
/* lab only: UVM_PROBE=X,Y says when a picture is another one, that point's color, and each second this program's processor time */
static void probe(IOSurfaceRef s) {
    static int x = -1, y; static uint64_t was; static long second; static unsigned long all, other;
    if (x == -1) { const char *e = getenv("UVM_PROBE"); if (!e || sscanf(e, "%d,%d", &x, &y) != 2) x = -2; }
    if (x < 0) return;
    struct timeval t; gettimeofday(&t, NULL); all++;
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *p = IOSurfaceGetBaseAddress(s); size_t line = IOSurfaceGetBytesPerRow(s); int w = (int)IOSurfaceGetWidth(s), h = (int)IOSurfaceGetHeight(s);
    uint64_t sum = 0; uint32_t at; memcpy(&at, p + line * (size_t)y + (size_t)x * 4, 4);
    for (int i = 24; i < h; i += 5) { const uint32_t *r = (const uint32_t *)(p + line * (size_t)i); for (int k = 8; k < w; k += 11) sum = sum * 1099511628211u + r[k]; }
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    if (sum != was) was = sum, other++, printf("probe %.1f %06x\n", t.tv_sec % 100000 * 1000.0 + t.tv_usec / 1000.0, at & 0xffffff);
    if (t.tv_sec != second) { struct rusage r; getrusage(RUSAGE_SELF, &r); second = t.tv_sec; printf("probe-cpu %ld %.3f pictures %lu different %lu\n", second % 100000, (double)(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + (r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6, all, other); }
}
