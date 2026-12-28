#pragma once
#include <pthread.h>
#include <stdlib.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif

/* Whoever the guest or the person waits for runs with the priority of the guest's processors. UVM_THREADS=plain: as macOS sees fit. */
static inline void quick_thread(void) {
#ifdef __APPLE__
    if (!getenv("UVM_THREADS")) pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
}
