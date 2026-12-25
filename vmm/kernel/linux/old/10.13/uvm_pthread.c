/* uvm_pthread.c: placeholder for the function table that pthread.kext registers: no threads in user space. */
#define PTHREAD_INTERNAL 1
#include <kern/debug.h>
#include <kern/thread.h>
#include <sys/errno.h>
#include <sys/param.h>
#include <sys/eventvar.h>
#include <sys/pthread_shims.h>
#include <sys/proc_internal.h>
#include "uvm_crypto.h"

static pthread_callbacks_t uvm_callbacks;

static int
not_supported(void)
{
	return ENOTSUP;
}

static void
nothing(void)
{
}

static int
own_thread_id(__unused struct proc *p, uint64_t *retval)
{
	*retval = thread_tid(current_thread());
	return 0;
}

static integer_t
qos_none(__unused unsigned long priority, unsigned long *flags)
{
	if (flags != NULL) {
		*flags = 0;
	}
	return 0;
}

static unsigned long
priority_as_is(unsigned long priority, __unused boolean_t propagation)
{
	return priority;
}

static const struct pthread_functions_s uvm_pthread_functions = {
	.version = PTHREAD_FUNCTIONS_TABLE_VERSION,
	.pthread_init = nothing,
	.fill_procworkqueue = (void *)not_supported,
	.workqueue_exit = (void *)nothing,
	.workqueue_mark_exiting = (void *)nothing,
	.workqueue_thread_yielded = nothing,
	.pth_proc_hashinit = (void *)nothing,
	.pth_proc_hashdelete = (void *)nothing,
	.bsdthread_create = (void *)not_supported,
	.bsdthread_register = (void *)not_supported,
	.bsdthread_register2 = (void *)not_supported,
	.bsdthread_terminate = (void *)not_supported,
	.bsdthread_ctl = (void *)not_supported,
	.thread_selfid = own_thread_id,
	.workq_kernreturn = (void *)not_supported,
	.workq_open = (void *)not_supported,
	.psynch_mutexwait = (void *)not_supported,
	.psynch_mutexdrop = (void *)not_supported,
	.psynch_cvbroad = (void *)not_supported,
	.psynch_cvsignal = (void *)not_supported,
	.psynch_cvwait = (void *)not_supported,
	.psynch_cvclrprepost = (void *)not_supported,
	.psynch_rw_longrdlock = (void *)not_supported,
	.psynch_rw_rdlock = (void *)not_supported,
	.psynch_rw_unlock = (void *)not_supported,
	.psynch_rw_wrlock = (void *)not_supported,
	.psynch_rw_yieldwrlock = (void *)not_supported,
	.thread_qos_from_pthread_priority = qos_none,
	.pthread_priority_canonicalize2 = priority_as_is,
	.workq_threadreq = (void *)not_supported,
	.workq_threadreq_modify = (void *)not_supported,
};

void
uvm_pthread_register(void)
{
	pthread_kext_register(&uvm_pthread_functions, &uvm_callbacks);
}
