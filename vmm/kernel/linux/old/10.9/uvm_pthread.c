/* uvm_pthread.c: placeholder for the function table that pthread.kext registers. */
#include <sys/errno.h>
#include <sys/param.h>
#include <sys/proc_internal.h>
#include <sys/pthread_shims.h>
#include <kern/thread.h>

static void
nothing(void)
{
}

static int
unsupported(void)
{
	return ENOTSUP;
}

static int
uvm_thread_selfid(__unused struct proc *p, uint64_t *retval)
{
	*retval = thread_tid(current_thread());
	return 0;
}

static struct pthread_functions_s uvm_pthread_functions = {
	.version = 1,
	.pthread_init = nothing,
	.fill_procworkqueue = (void *)unsupported,
	.workqueue_init_lock = (void *)nothing,
	.workqueue_destroy_lock = (void *)nothing,
	.workqueue_exit = (void *)nothing,
	.workqueue_mark_exiting = (void *)nothing,
	.workqueue_thread_yielded = nothing,
	.pth_proc_hashinit = (void *)nothing,
	.pth_proc_hashdelete = (void *)nothing,
	.bsdthread_create = (void *)unsupported,
	.bsdthread_register = (void *)unsupported,
	.bsdthread_terminate = (void *)unsupported,
	.thread_selfid = uvm_thread_selfid,
	.workq_kernreturn = (void *)unsupported,
	.workq_open = (void *)unsupported,
	.psynch_mutexwait = (void *)unsupported,
	.psynch_mutexdrop = (void *)unsupported,
	.psynch_cvbroad = (void *)unsupported,
	.psynch_cvsignal = (void *)unsupported,
	.psynch_cvwait = (void *)unsupported,
	.psynch_cvclrprepost = (void *)unsupported,
	.psynch_rw_longrdlock = (void *)unsupported,
	.psynch_rw_rdlock = (void *)unsupported,
	.psynch_rw_unlock = (void *)unsupported,
	.psynch_rw_wrlock = (void *)unsupported,
	.psynch_rw_yieldwrlock = (void *)unsupported,
};

__attribute__((constructor)) static void
uvm_pthread_start(void)
{
	static pthread_callbacks_t callbacks;

	pthread_kext_register(&uvm_pthread_functions, &callbacks);
}
