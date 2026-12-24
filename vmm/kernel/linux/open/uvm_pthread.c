/* uvm_pthread.c: placeholder for the function table pthread.kext registers. */
#include <sys/errno.h>
#include <sys/param.h>
#include <sys/proc_internal.h>
#include <sys/pthread_shims.h>
#include <kern/startup.h>
#include <kern/thread.h>
#include "uvm_crypto.h"

static pthread_callbacks_t uvm_callbacks;

static void
stub_pthread_init(void)
{
}

static void
stub_hashinit(__unused proc_t p)
{
}

static void
stub_hashdelete(__unused proc_t p)
{
}

static int
stub_bsdthread_create(__unused struct proc *p, __unused user_addr_t user_func,
    __unused user_addr_t user_funcarg, __unused user_addr_t user_stack,
    __unused user_addr_t user_pthread, __unused uint32_t flags,
    __unused user_addr_t *retval)
{
	return ENOTSUP;
}

static int
stub_bsdthread_register(__unused struct proc *p, __unused user_addr_t threadstart,
    __unused user_addr_t wqthread, __unused int pthsize, __unused user_addr_t dummy_value,
    __unused user_addr_t targetconc_ptr, __unused uint64_t dispatchqueue_offset,
    __unused int32_t *retval)
{
	return ENOTSUP;
}

static int
stub_bsdthread_register2(__unused struct proc *p, __unused user_addr_t threadstart,
    __unused user_addr_t wqthread, __unused uint32_t flags,
    __unused user_addr_t stack_addr_hint, __unused user_addr_t targetconc_ptr,
    __unused uint32_t dispatchqueue_offset, __unused uint32_t tsd_offset,
    __unused int32_t *retval)
{
	return ENOTSUP;
}

static int
stub_bsdthread_terminate(__unused struct proc *p, __unused user_addr_t stackaddr,
    __unused size_t size, __unused uint32_t kthport, __unused uint32_t sem,
    __unused int32_t *retval)
{
	return ENOTSUP;
}

static int
uvm_thread_selfid(__unused struct proc *p, uint64_t *retval)
{
	*retval = thread_tid(current_thread());
	return 0;
}

static int
stub_mutex(__unused proc_t p, __unused user_addr_t mutex, __unused uint32_t mgen,
    __unused uint32_t ugen, __unused uint64_t tid, __unused uint32_t flags,
    __unused uint32_t *retval)
{
	return ENOTSUP;
}

static int
stub_cvbroad(__unused proc_t p, __unused user_addr_t cv, __unused uint64_t cvlsgen,
    __unused uint64_t cvudgen, __unused uint32_t flags, __unused user_addr_t mutex,
    __unused uint64_t mugen, __unused uint64_t tid, __unused uint32_t *retval)
{
	return ENOTSUP;
}

static int
stub_cvsignal(__unused proc_t p, __unused user_addr_t cv, __unused uint64_t cvlsgen,
    __unused uint32_t cvugen, __unused int thread_port, __unused user_addr_t mutex,
    __unused uint64_t mugen, __unused uint64_t tid, __unused uint32_t flags,
    __unused uint32_t *retval)
{
	return ENOTSUP;
}

static int
stub_cvwait(__unused proc_t p, __unused user_addr_t cv, __unused uint64_t cvlsgen,
    __unused uint32_t cvugen, __unused user_addr_t mutex, __unused uint64_t mugen,
    __unused uint32_t flags, __unused int64_t sec, __unused uint32_t nsec,
    __unused uint32_t *retval)
{
	return ENOTSUP;
}

static int
stub_cvclrprepost(__unused proc_t p, __unused user_addr_t cv, __unused uint32_t cvgen,
    __unused uint32_t cvugen, __unused uint32_t cvsgen, __unused uint32_t prepocnt,
    __unused uint32_t preposeq, __unused uint32_t flags, __unused int *retval)
{
	return ENOTSUP;
}

static int
stub_rwlock(__unused proc_t p, __unused user_addr_t rwlock, __unused uint32_t lgenval,
    __unused uint32_t ugenval, __unused uint32_t rw_wc, __unused int flags,
    __unused uint32_t *retval)
{
	return ENOTSUP;
}

static void
stub_find_owner(__unused thread_t thread, __unused struct stackshot_thread_waitinfo *waitinfo)
{
}

static void *
stub_get_thread_kwq(__unused thread_t thread)
{
	return NULL;
}

static int
stub_handle_stack_events(__unused proc_t p, __unused thread_t th, __unused vm_map_t map,
    __unused user_addr_t stackaddr, __unused mach_port_name_t kport,
    __unused user_addr_t events, __unused int nevents, __unused int upcall_flags)
{
	return ENOTSUP;
}

static int
stub_create_threadstack(__unused proc_t p, __unused vm_map_t vmap,
    __unused mach_vm_offset_t *out_addr)
{
	return ENOTSUP;
}

static int
stub_destroy_threadstack(__unused proc_t p, __unused vm_map_t vmap,
    __unused mach_vm_offset_t stackaddr)
{
	return ENOTSUP;
}

static void
stub_setup_thread(__unused proc_t p, __unused thread_t th, __unused vm_map_t map,
    __unused user_addr_t stackaddr, __unused mach_port_name_t kport,
    __unused int th_qos, __unused int setup_flags, __unused int upcall_flags)
{
}

static void
stub_markfree_threadstack(__unused proc_t p, __unused thread_t th, __unused vm_map_t map,
    __unused user_addr_t stackaddr)
{
}

static const struct pthread_functions_s uvm_pthread_functions = {
	.version = PTHREAD_FUNCTIONS_TABLE_VERSION,
	.pthread_init = stub_pthread_init,
	.pth_proc_hashinit = stub_hashinit,
	.pth_proc_hashdelete = stub_hashdelete,
	.bsdthread_create = stub_bsdthread_create,
	.bsdthread_register = stub_bsdthread_register,
	.bsdthread_register2 = stub_bsdthread_register2,
	.bsdthread_terminate = stub_bsdthread_terminate,
	.thread_selfid = uvm_thread_selfid,
	.psynch_mutexwait = stub_mutex,
	.psynch_mutexdrop = stub_mutex,
	.psynch_cvbroad = stub_cvbroad,
	.psynch_cvsignal = stub_cvsignal,
	.psynch_cvwait = stub_cvwait,
	.psynch_cvclrprepost = stub_cvclrprepost,
	.psynch_rw_longrdlock = stub_rwlock,
	.psynch_rw_rdlock = stub_rwlock,
	.psynch_rw_unlock = stub_rwlock,
	.psynch_rw_wrlock = stub_rwlock,
	.psynch_rw_yieldwrlock = stub_rwlock,
	.pthread_find_owner = stub_find_owner,
	.pthread_get_thread_kwq = stub_get_thread_kwq,
	.workq_handle_stack_events = stub_handle_stack_events,
	.workq_create_threadstack = stub_create_threadstack,
	.workq_destroy_threadstack = stub_destroy_threadstack,
	.workq_setup_thread = stub_setup_thread,
	.workq_markfree_threadstack = stub_markfree_threadstack,
};

void
uvm_pthread_register(void)
{
	pthread_kext_register(&uvm_pthread_functions, &uvm_callbacks);
}

STARTUP(SYSCTL, STARTUP_RANK_LATE_NTH(2), uvm_pthread_register);
