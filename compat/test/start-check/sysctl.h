#include <stddef.h>
#include <string.h>
#define CTL_KERN 1
#define KERN_PROC 1
#define KERN_PROC_ALL 1
#define MAXCOMLEN 16
struct kinfo_proc { struct { char p_comm[17]; } kp_proc; };
static inline int sysctl(int *a, int b, void *c, size_t *d, void *e, size_t f) { (void)a;(void)b;(void)c;(void)d;(void)e;(void)f; return -1; }
#ifndef MAX
#endif
