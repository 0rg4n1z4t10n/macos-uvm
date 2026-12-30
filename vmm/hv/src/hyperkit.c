/*-
 * Copyright (c) 2011 NetApp, Inc.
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
 * $FreeBSD$
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <err.h>
#include <fcntl.h>
#include <libgen.h>
#include <unistd.h>
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <sysexits.h>
#include <ctype.h>
#include <inttypes.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <sys/param.h>

#include <dispatch/dispatch.h>

#include <xhyve/support/misc.h>
#include <xhyve/support/atomic.h>
#include <xhyve/support/segments.h>
#include <xhyve/support/cpuset.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/block_if.h>

#include <xhyve/xhyve.h>
#include <xhyve/acpi.h>
#include <xhyve/inout.h>
#include <xhyve/dbgport.h>
#include <xhyve/ioapic.h>
#include <xhyve/mem.h>
#include <xhyve/mevent.h>
#include <xhyve/mptbl.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>
#include <xhyve/pci_irq.h>
#include <xhyve/pci_lpc.h>
#include <xhyve/smbiostbl.h>
#include <xhyve/xmsr.h>
#include <xhyve/rtc.h>
#include <xhyve/fwctl.h>

#include <xhyve/firmware/kexec.h>
#include <xhyve/firmware/fbsd.h>
#include <xhyve/firmware/bootrom.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/marks.h>
#include <xhyve/publish.h>
#include <xhyve/uvm_kboot.h>
#include <xhyve/ahead.h>
#include <xhyve/uvm_prof.h>
#include <xhyve/uvm_threads.h>
#include <xhyve/firmware/multiboot.h>

#ifdef HAVE_OCAML
#include <caml/callback.h>
#include <caml/threads.h>
#endif

#define GUEST_NIO_PORT 0x488 /* guest upcalls via i/o port */

#define MB (1024UL * 1024)

typedef int (*vmexit_handler_t)(struct vm_exit *, int *vcpu);
extern int vmexit_task_switch(struct vm_exit *, int *vcpu);

char *vmname = "vm";

int guest_ncpus;
int print_mac;
char *guest_uuid_str;
static char *pidfile;

static int guest_vmexit_on_hlt, guest_vmexit_on_pause;
static int virtio_msix = 1;
static int x2apic_mode = 0;	/* default is xAPIC */

static int strictio;
static int strictmsr = 1;

static int acpi;

static char *progname;
static const int BSP = 0;

static cpuset_t cpumask;

static void vcpu_loop(int vcpu, uint64_t rip);

static struct vm_exit vmexit[VM_MAXCPU];

static struct bhyvestats {
	uint64_t vmexit_bogus;
	uint64_t vmexit_bogus_switch;
	uint64_t vmexit_hlt;
	uint64_t vmexit_pause;
	uint64_t vmexit_mtrap;
	uint64_t vmexit_inst_emul;
	uint64_t cpu_switch_rotate;
	uint64_t cpu_switch_direct;
} stats;

static struct mt_vmm_info {
	pthread_t mt_thr;
	int mt_vcpu;
	bool mt_created, mt_started;
} mt_vmm_info[VM_MAXCPU];
static pthread_mutex_t ap_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ap_cond = PTHREAD_COND_INITIALIZER;

static uint64_t (*fw_func)(void);

__attribute__ ((noreturn)) static void
usage(int code)
{

        fprintf(stderr,
                "Usage: %s [-behuwxMACHPWY] [-c vcpus] [-F <pidfile>] [-g <gdb port>] [-l <lpc>]\n"
		"       %*s [-m mem] [-p [ip:]port:guestport] [-s <pci>] [-U uuid] -f <fw>\n"
		"       -A: create ACPI tables\n"
		"       -c: # cpus (default 1)\n"
		"       -C: include guest memory in core file\n"
		"       -e: exit on unhandled I/O access\n"
		"       -f: firmware\n"
		"       -F: pidfile\n"
		"       -g: gdb port\n"
		"       -h: help\n"
		"       -H: vmexit from the guest on hlt\n"
		"       -l: LPC device configuration. Ex: -l com1,stdio -l com2,autopty -l com2,/dev/myownpty\n"
		"       -m: memory size in MB, may be suffixed with one of K, M, G or T\n"
		"       -M: print MAC address and exit if using vmnet\n"
		"       -p: publish a TCP port of the guest on the host, by default at 127.0.0.1; may be repeated.\n"
		"           Ex: -p 8080:80 -p 0.0.0.0:2222:22/tcp -p [::1]:0:80 (0: any free port). Needs virtio-sock and our agent\n"
		"       -P: vmexit from the guest on pause\n"
		"       -s: <slot,driver,configinfo> PCI slot config\n"
		"       -u: RTC keeps UTC time\n"
		"       -U: uuid\n"
		"       -v: show build version\n"
		"       -w: ignore unimplemented MSRs\n"
		"       -W: force virtio to use single-vector MSI\n"
		"       -x: local apic is in x2APIC mode\n"
		"       -Y: disable MPtable generation\n",
		progname, (int)strlen(progname), "");

	exit(code);
}

__attribute__ ((noreturn)) static void
show_version()
{
        fprintf(stderr, "%s: %s\n\n%s\n",progname, VERSION,
		"Homepage: https://github.com/docker/hyperkit\n"
		"License: BSD\n");
		exit(0);
}

void
xh_vm_inject_fault(int vcpu, int vector, int errcode_valid,
    uint32_t errcode)
{
	int error, restart_instruction;

	restart_instruction = 1;

	error = xh_vm_inject_exception(vcpu, vector, errcode_valid, errcode,
	    restart_instruction);
	assert(error == 0);
}

void *
paddr_guest2host(uintptr_t gaddr, size_t len)
{
	return (xh_vm_map_gpa(gaddr, len));
}

int
fbsdrun_vmexit_on_pause(void)
{
	return (guest_vmexit_on_pause);
}

int
fbsdrun_vmexit_on_hlt(void)
{
	return (guest_vmexit_on_hlt);
}

int
fbsdrun_virtio_msix(void)
{
	return (virtio_msix);
}

static void
spinup_ap_realmode(int newcpu, uint64_t *rip)
{
	int vector, error;
	uint16_t cs;
	uint64_t desc_base;
	uint32_t desc_limit, desc_access;

	vector = (int) (*rip >> XHYVE_PAGE_SHIFT);
	*rip = 0;

	/*
	 * Update the %cs and %rip of the guest so that it starts
	 * executing real mode code at at 'vector << 12'.
	 */
	error = xh_vm_set_register(newcpu, VM_REG_GUEST_RIP, *rip);
	assert(error == 0);

	error = xh_vm_get_desc(newcpu, VM_REG_GUEST_CS, &desc_base, &desc_limit,
		&desc_access);
	assert(error == 0);

	desc_base = (uint64_t) (vector << XHYVE_PAGE_SHIFT);
	error = xh_vm_set_desc(newcpu, VM_REG_GUEST_CS, desc_base, desc_limit,
		desc_access);
	assert(error == 0);

	cs = (uint16_t) ((vector << XHYVE_PAGE_SHIFT) >> 4);
	error = xh_vm_set_register(newcpu, VM_REG_GUEST_CS, cs);
	assert(error == 0);
}

static void *vcpu_thread(void *param);

/*
 * Creates the other processors, one after the other, before the first one runs. Created only when the guest started them,
 * macOS now and then crashed on GitHub's nested Macs right then: processor 0, which was running, had a wrong stack pointer.
 * UVM_VMM_LATE_CPUS=1 is the old way. The framework numbers processors in the order they're created, so 0 comes first.
 */
static void
create_aps(void)
{
	int cpu, error;

	for (cpu = 1; cpu < guest_ncpus; cpu++) {
		mt_vmm_info[cpu].mt_vcpu = cpu;
		error = pthread_create(&mt_vmm_info[cpu].mt_thr, NULL, vcpu_thread,
			&mt_vmm_info[cpu]);
		assert(error == 0);
		pthread_mutex_lock(&ap_lock);
		while (!mt_vmm_info[cpu].mt_created)
			pthread_cond_wait(&ap_cond, &ap_lock);
		pthread_mutex_unlock(&ap_lock);
	}
	uvm_mark("other processors");
}

static void *
vcpu_thread(void *param)
{
	struct mt_vmm_info *mtp;
	uint64_t rip_entry;
	int vcpu;
	int error;
	char ident[16];

	mtp = param;
	vcpu = mtp->mt_vcpu;
	rip_entry = 0xfff0;

	snprintf(ident, sizeof(ident), "vcpu:%d", vcpu);
	pthread_setname_np(ident);

	error = xh_vcpu_create(vcpu);
	assert(error == 0);

	vcpu_set_capabilities(vcpu);

	error = xh_vcpu_reset(vcpu);
	assert(error == 0);

	if (vcpu != BSP) {
		pthread_mutex_lock(&ap_lock);
		mtp->mt_created = true;
		pthread_cond_broadcast(&ap_cond);
		pthread_mutex_unlock(&ap_lock);
		uvm_ahead_run(vcpu);
		pthread_mutex_lock(&ap_lock);
		while (!mtp->mt_started)
			pthread_cond_wait(&ap_cond, &ap_lock);
		pthread_mutex_unlock(&ap_lock);
	}

	if (vcpu == BSP) {
		uvm_mark("first processor");
		if (getenv("UVM_VMM_LATE_CPUS") == NULL) {
			uvm_ahead_init(guest_ncpus);
			create_aps();
		}
		rip_entry = uvm_kboot_load(vcpu, fw_func());
		uvm_mark("hand-over");
	} else {
		rip_entry = vmexit[vcpu].rip;
		spinup_ap_realmode(vcpu, &rip_entry);
	}

	vmexit[vcpu].rip = rip_entry;
	vmexit[vcpu].inst_length = 0;

	vcpu_loop(vcpu, vmexit[vcpu].rip);

	/* not reached */
	exit(1);
	return (NULL);
}

void
vcpu_add(int fromcpu, int newcpu, uint64_t rip)
{
	int error;

	(void) fromcpu;  /* uvm: XNU starts CPUs from APs too */
	uvm_ahead_stop(newcpu);

	/*
	 * The 'newcpu' must be activated in the context of 'fromcpu'. If
	 * vm_activate_cpu() is delayed until newcpu's pthread starts running
	 * then vmm.ko is out-of-sync with bhyve and this can create a race
	 * with vm_suspend().
	 */
	error = xh_vm_activate_cpu(newcpu);
	assert(error == 0);

	CPU_SET_ATOMIC(((unsigned) newcpu), &cpumask);

	mt_vmm_info[newcpu].mt_vcpu = newcpu;

	vmexit[newcpu].rip = rip;

	if (mt_vmm_info[newcpu].mt_created) {
		pthread_mutex_lock(&ap_lock);
		mt_vmm_info[newcpu].mt_started = true;
		pthread_cond_broadcast(&ap_cond);
		pthread_mutex_unlock(&ap_lock);
		return;
	}
	mt_vmm_info[newcpu].mt_started = true;

	error = pthread_create(&mt_vmm_info[newcpu].mt_thr, NULL, vcpu_thread,
		&mt_vmm_info[newcpu]);

	assert(error == 0);
}

static int
vcpu_delete(int vcpu)
{
	if (!CPU_ISSET(((unsigned) vcpu), &cpumask)) {
		fprintf(stderr, "Attempting to delete unknown cpu %d\n", vcpu);
		exit(1);
	}

	CPU_CLR_ATOMIC(((unsigned) vcpu), &cpumask);
	return (CPU_EMPTY(&cpumask));
}

static int
vmexit_handle_notify(UNUSED struct vm_exit *vme, UNUSED int *pvcpu,
	UNUSED uint32_t eax)
{
	return (VMEXIT_CONTINUE);
}

static int
vmexit_inout(struct vm_exit *vme, int *pvcpu)
{
	int error;
	int bytes, port, in, out, string;
	int vcpu;

	vcpu = *pvcpu;

	port = vme->u.inout.port;
	bytes = vme->u.inout.bytes;
	string = vme->u.inout.string;
	in = vme->u.inout.in;
	out = !in;

	/* Extra-special case of host notifications */
	if (out && port == GUEST_NIO_PORT) {
		error = vmexit_handle_notify(vme, pvcpu, vme->u.inout.eax);
		return (error);
	}

	error = emulate_inout(vcpu, vme, strictio);
	if (error) {
		fprintf(stderr, "Unhandled %s%c 0x%04x at 0x%llx\n",
			in ? "in" : "out",
			bytes == 1 ? 'b' : (bytes == 2 ? 'w' : 'l'),
			port, vmexit->rip);
		return (VMEXIT_ABORT);
	} else {
		return (VMEXIT_CONTINUE);
	}
}

#ifdef __aarch64__
/* An MSR that vmm.c doesn't know, for a hypervisor that has to have the answer at once. False: the guest gets #GP. */
bool uvm_other_msr(int vcpu, uint32_t code, bool write, uint64_t *val);
bool
uvm_other_msr(int vcpu, uint32_t code, bool write, uint64_t *val)
{
	if ((write ? emulate_wrmsr(vcpu, code, *val) : emulate_rdmsr(vcpu, code, val)) == 0)
		return (true);
	fprintf(stderr, "%s to register %#x on vcpu %d\n", write ? "wrmsr" : "rdmsr", code, vcpu);
	if (!strictmsr && !write)
		*val = 0;
	return (!strictmsr);
}
#endif

static int
vmexit_rdmsr(struct vm_exit *vme, int *pvcpu)
{
	uint64_t val;
	uint32_t eax, edx;
	int error;

	val = 0;
	error = emulate_rdmsr(*pvcpu, vme->u.msr.code, &val);
	if (error != 0) {
		fprintf(stderr, "rdmsr to register %#x on vcpu %d\n",
		    vme->u.msr.code, *pvcpu);
		if (strictmsr) {
			vm_inject_gp(*pvcpu);
			return (VMEXIT_CONTINUE);
		}
	}

	eax = (uint32_t) val;
	error = xh_vm_set_register(*pvcpu, VM_REG_GUEST_RAX, eax);
	assert(error == 0);

	edx = val >> 32;
	error = xh_vm_set_register(*pvcpu, VM_REG_GUEST_RDX, edx);
	assert(error == 0);

	return (VMEXIT_CONTINUE);
}

static int
vmexit_wrmsr(struct vm_exit *vme, int *pvcpu)
{
	int error;

	error = emulate_wrmsr(*pvcpu, vme->u.msr.code, vme->u.msr.wval);
	if (error != 0) {
		fprintf(stderr, "wrmsr to register %#x(%#llx) on vcpu %d\n",
		    vme->u.msr.code, vme->u.msr.wval, *pvcpu);
		if (strictmsr) {
			vm_inject_gp(*pvcpu);
			return (VMEXIT_CONTINUE);
		}
	}
	return (VMEXIT_CONTINUE);
}

static int
vmexit_spinup_ap(struct vm_exit *vme, int *pvcpu)
{
	assert(vme->u.spinup_ap.vcpu != 0);
	if (vme->u.spinup_ap.vcpu >= guest_ncpus)
		return (VMEXIT_CONTINUE);

	vcpu_add(*pvcpu, vme->u.spinup_ap.vcpu, vme->u.spinup_ap.rip);

	return (VMEXIT_CONTINUE);
}

static int
vmexit_vmx(struct vm_exit *vme, int *pvcpu)
{
	fprintf(stderr, "vm exit[%d]\n", *pvcpu);
	fprintf(stderr, "\treason\t\tVMX\n");
	fprintf(stderr, "\trip\t\t0x%016llx\n", vme->rip);
	fprintf(stderr, "\tinst_length\t%d\n", vme->inst_length);
	fprintf(stderr, "\tstatus\t\t%d\n", vme->u.vmx.status);
	fprintf(stderr, "\texit_reason\t%u\n", vme->u.vmx.exit_reason);
	fprintf(stderr, "\tqualification\t0x%016llx\n",
	    vme->u.vmx.exit_qualification);
	fprintf(stderr, "\tinst_type\t\t%d\n", vme->u.vmx.inst_type);
	fprintf(stderr, "\tinst_error\t\t%d\n", vme->u.vmx.inst_error);
	return (VMEXIT_ABORT);
}

static int
vmexit_bogus(struct vm_exit *vme, UNUSED int *pvcpu)
{
	assert(vme->inst_length == 0);

	stats.vmexit_bogus++;

	return (VMEXIT_CONTINUE);
}

static int
vmexit_hlt(UNUSED struct vm_exit *vme, UNUSED int *pvcpu)
{
	stats.vmexit_hlt++;

	/*
	 * Just continue execution with the next instruction. We use
	 * the HLT VM exit as a way to be friendly with the host
	 * scheduler.
	 */
	return (VMEXIT_CONTINUE);
}

static int
vmexit_pause(UNUSED struct vm_exit *vme, UNUSED int *pvcpu)
{
	stats.vmexit_pause++;

	return (VMEXIT_CONTINUE);
}

static int
vmexit_mtrap(struct vm_exit *vme, UNUSED int *pvcpu)
{
	assert(vme->inst_length == 0);

	stats.vmexit_mtrap++;

	return (VMEXIT_CONTINUE);
}

static int
vmexit_inst_emul(struct vm_exit *vme, int *pvcpu)
{
	int err, i;
	struct vie *vie;

	stats.vmexit_inst_emul++;

	vie = &vme->u.inst_emul.vie;
	err = emulate_mem(*pvcpu, vme->u.inst_emul.gpa, vie,
		&vme->u.inst_emul.paging);

	if (err) {
		if (err == ESRCH) {
			fprintf(stderr, "Unhandled memory access to 0x%llx\n",
			    vme->u.inst_emul.gpa);
		}

		fprintf(stderr, "Failed to emulate instruction [");
		for (i = 0; i < vie->num_valid; i++) {
			fprintf(stderr, "0x%02x%s", vie->inst[i],
			    i != (vie->num_valid - 1) ? " " : "");
		}
		fprintf(stderr, "] at 0x%llx\n", vme->rip);
		return (VMEXIT_ABORT);
	}

	return (VMEXIT_CONTINUE);
}

static pthread_mutex_t resetcpu_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t resetcpu_cond = PTHREAD_COND_INITIALIZER;

/*
 * UVM_VMM_STACK=1: where each processor was when the VM ended, for a kernel that stops before it has a console. Follows the frame pointers of a
 * 64-bit macOS kernel without a slide; kernel/panicsym.py or llvm-symbolizer name the addresses.
 */
static void
show_stack(int vcpu)
{
	uint64_t rip = 0, frame = 0;
	const uint64_t base = 0xffffff8000000000ull;
	uint64_t *at;
	char line[512];
	int n;

	xh_vm_get_register(vcpu, VM_REG_GUEST_RIP, &rip);
	xh_vm_get_register(vcpu, VM_REG_GUEST_RBP, &frame);
	n = snprintf(line, sizeof(line), "uvm-vmm: vcpu%d ended at %#llx", vcpu, (unsigned long long)rip);
	for (int i = 0; i < 16 && frame >= base && frame - base + 16 <= xh_vm_get_lowmem_size() && (frame & 7) == 0; i++) {
		at = xh_vm_map_gpa(frame - base, 16);
		if (at == NULL || at[1] < base)
			break;
		n += snprintf(line + n, sizeof(line) - (size_t)n, " %#llx", (unsigned long long)at[1]);
		frame = at[0];
	}
	fprintf(stderr, "%s\n", line);
}

static int
vmexit_suspend(struct vm_exit *vme, int *pvcpu)
{
	enum vm_suspend_how how;

	how = vme->u.suspended.how;

	if (getenv("UVM_VMM_STACK") != NULL)
		show_stack(*pvcpu);
	vcpu_delete(*pvcpu);

	if (*pvcpu != BSP) {
		pthread_mutex_lock(&resetcpu_mtx);
		pthread_cond_signal(&resetcpu_cond);
		pthread_mutex_unlock(&resetcpu_mtx);
		pthread_exit(NULL);
	}

	pthread_mutex_lock(&resetcpu_mtx);
	while (!CPU_EMPTY(&cpumask)) {
		pthread_cond_wait(&resetcpu_cond, &resetcpu_mtx);
	}
	pthread_mutex_unlock(&resetcpu_mtx);

	if (how == VM_SUSPEND_RESET || how == VM_SUSPEND_TRIPLEFAULT)
		fprintf(stderr, "uvm-vmm: the VM ended with a %s\r\n", how == VM_SUSPEND_RESET ? "reset" : "triple fault");

	switch ((int) (how)) {
	case VM_SUSPEND_POWEROFF:
	case VM_SUSPEND_HALT:
		exit(0);
	case VM_SUSPEND_RESET:
		exit(2);
	case VM_SUSPEND_TRIPLEFAULT:
		exit(3);
	default:
		fprintf(stderr, "vmexit_suspend: invalid reason %d\n", how);
		exit(100);
	}
}

static vmexit_handler_t handler[VM_EXITCODE_MAX] = {
	[VM_EXITCODE_INOUT] = vmexit_inout,
	[VM_EXITCODE_INOUT_STR] = vmexit_inout,
	[VM_EXITCODE_VMX] = vmexit_vmx,
	[VM_EXITCODE_BOGUS] = vmexit_bogus,
	[VM_EXITCODE_RDMSR] = vmexit_rdmsr,
	[VM_EXITCODE_WRMSR] = vmexit_wrmsr,
	[VM_EXITCODE_MTRAP] = vmexit_mtrap,
	[VM_EXITCODE_INST_EMUL] = vmexit_inst_emul,
	[VM_EXITCODE_SPINUP_AP] = vmexit_spinup_ap,
	[VM_EXITCODE_SUSPENDED] = vmexit_suspend,
	[VM_EXITCODE_TASK_SWITCH] = vmexit_task_switch,
};

void
vcpu_set_capabilities(int cpu)
{
	int err, tmp;

	if (fbsdrun_vmexit_on_hlt()) {
		err = xh_vm_get_capability(cpu, VM_CAP_HALT_EXIT, &tmp);
		if (err < 0) {
			fprintf(stderr, "VM exit on HLT not supported\n");
			exit(1);
		}
		xh_vm_set_capability(cpu, VM_CAP_HALT_EXIT, 1);
		if (cpu == BSP)
			handler[VM_EXITCODE_HLT] = vmexit_hlt;
	}

        if (fbsdrun_vmexit_on_pause()) {
		/*
		 * pause exit support required for this mode
		 */
		err = xh_vm_get_capability(cpu, VM_CAP_PAUSE_EXIT, &tmp);
		if (err < 0) {
			fprintf(stderr,
			    "SMP mux requested, no pause support\n");
			exit(1);
		}
		xh_vm_set_capability(cpu, VM_CAP_PAUSE_EXIT, 1);
		if (cpu == BSP)
			handler[VM_EXITCODE_PAUSE] = vmexit_pause;
        }

	if (x2apic_mode)
		err = xh_vm_set_x2apic_state(cpu, X2APIC_ENABLED);
	else
		err = xh_vm_set_x2apic_state(cpu, X2APIC_DISABLED);

	if (err) {
		fprintf(stderr, "Unable to set x2apic state (%d)\n", err);
		exit(1);
	}
}

static void
vcpu_loop(int vcpu, uint64_t startrip)
{
	int error, rc, prevcpu;
	enum vm_exitcode exitcode;
	cpuset_t active_cpus;

	error = xh_vm_active_cpus(&active_cpus);
	assert(CPU_ISSET(((unsigned) vcpu), &active_cpus));

	error = xh_vm_set_register(vcpu, VM_REG_GUEST_RIP, startrip);
	assert(error == 0);

	while (1) {
		error = xh_vm_run(vcpu, &vmexit[vcpu]);
		if (error != 0)
			break;

		prevcpu = vcpu;

		exitcode = vmexit[vcpu].exitcode;
		if (exitcode >= VM_EXITCODE_MAX || handler[exitcode] == NULL) {
			fprintf(stderr, "vcpu_loop: unexpected exitcode 0x%x\n",
			    exitcode);
			exit(1);
		}

                rc = (*handler[exitcode])(&vmexit[vcpu], &vcpu);

		switch (rc) {
		case VMEXIT_CONTINUE:
			break;
		case VMEXIT_ABORT:
			xh_vm_vcpu_dump(vcpu);
			abort();
		default:
			exit(1);
		}
	}
	{
		uint64_t rip = 0;
		xh_vm_get_register(vcpu, VM_REG_GUEST_RIP, &rip);
		fprintf(stderr, "vm_run error %d on vcpu %d: rip 0x%llx, exitcode %d, "
		    "inst_emul gpa 0x%llx gla 0x%llx\n", error, vcpu,
		    (unsigned long long)rip, vmexit[vcpu].exitcode,
		    (unsigned long long)vmexit[vcpu].u.inst_emul.gpa,
		    (unsigned long long)vmexit[vcpu].u.inst_emul.gla);
	}
}

static int
num_vcpus_allowed(void)
{
	return (VM_MAXCPU);
}

static int
expand_number(const char *buf, uint64_t *num)
{
	char *endptr;
	uintmax_t umaxval;
	uint64_t number;
	unsigned shift;
	int serrno;

	serrno = errno;
	errno = 0;
	umaxval = strtoumax(buf, &endptr, 0);
	if (umaxval > UINT64_MAX)
		errno = ERANGE;
	if (errno != 0)
		return (-1);
	errno = serrno;
	number = umaxval;

	switch (tolower((unsigned char)*endptr)) {
	case 'e':
		shift = 60;
		break;
	case 'p':
		shift = 50;
		break;
	case 't':
		shift = 40;
		break;
	case 'g':
		shift = 30;
		break;
	case 'm':
		shift = 20;
		break;
	case 'k':
		shift = 10;
		break;
	case 'b':
	case '\0': /* No unit. */
		*num = number;
		return (0);
	default:
		/* Unrecognized unit. */
		errno = EINVAL;
		return (-1);
	}

	if ((number << shift) >> shift != number) {
		/* Overflow */
		errno = ERANGE;
		return (-1);
	}
	*num = number << shift;
	return (0);
}

static int
parse_memsize(const char *opt, size_t *ret_memsize)
{
	char *endptr;
	size_t optval;
	int error;

	optval = strtoul(opt, &endptr, 0);
	if (*opt != '\0' && *endptr == '\0') {
		/*
		 * For the sake of backward compatibility if the memory size
		 * specified on the command line is less than a megabyte then
		 * it is interpreted as being in units of MB.
		 */
		if (optval < MB)
			optval *= MB;
		*ret_memsize = optval;
		error = 0;
	} else
		error = expand_number(opt, ((uint64_t *) ret_memsize));

	return (error);
}

static int
firmware_parse(const char *opt) {
	char *fw, *opt1 = NULL, *opt2 = NULL, *opt3 = NULL, *cp;

	fw = strdup(opt);

	if (strncmp(fw, "kexec", strlen("kexec")) == 0) {
		fw_func = kexec;
	} else if (strncmp(fw, "fbsd", strlen("fbsd")) == 0) {
		fw_func = fbsd_load;
	} else if (strncmp(fw, "bootrom", strlen("bootrom")) == 0) {
		fw_func = bootrom_load;
	} else if (strncmp(fw, "multiboot", strlen("multiboot")) == 0) {
		fw_func = multiboot;
	} else if (strncmp(fw, "kcboot", strlen("kcboot")) == 0) {
		fw_func = kcboot;
	} else {
		goto fail;
	}

// Gets first comma-separated option from cur and stores it in next.
#define NEXTARG(cur, next, scratch) do {			\
	if (cur && (scratch = strchr(cur, ',')) != NULL) {	\
		*scratch = '\0';				\
		next = scratch + 1;				\
	}							\
} while(0)

	NEXTARG(fw, opt1, cp);
	NEXTARG(opt1, opt2, cp);
	NEXTARG(opt2, opt3, cp);

#undef NEXTARG

	// Replace zero length options with NULLs
	opt1 = opt1 && strlen(opt1) ? opt1 : NULL;
	opt2 = opt2 && strlen(opt2) ? opt2 : NULL;
	opt3 = opt3 && strlen(opt3) ? opt3 : NULL;

	int ret = 1;
	if (fw_func == kexec) {
		ret = kexec_init(opt1, opt2, opt3);
	} else if (fw_func == fbsd_load) {
		/* FIXME: let user set boot-loader serial device */
		ret = fbsd_init(opt1, opt2, opt3, NULL);
	} else if (fw_func == bootrom_load) {
		ret = bootrom_init(opt1);
	} else if (fw_func == multiboot) {
		ret = multiboot_init(opt1, opt2, opt3);
	} else if (fw_func == kcboot) {
		ret = kcboot_init(opt1, opt2, opt3);
	}
	if (ret)
		goto fail;

	return 0;

fail:
	fprintf(stderr, "Invalid firmware argument\n"
		"    -f kexec,'kernel'[,'initrd'][,'\"cmdline\"']\n"
		"    -f fbsd,'userboot','boot volume'[,'\"kernel env\"']\n"
		"    -f bootrom,'ROM'\n"
		"    -f multiboot,'kernel'[,module[;cmdline][:module[;cmdline]]...][,cmdline]\n"
		"    -f kcboot,'kernel collection','boot-uuid'[,'boot-args']\n");

	return -1;
}

static void
remove_pidfile()
{
	int error;

	if (pidfile == NULL)
		return;

	error = unlink(pidfile);
	if (error < 0)
		fprintf(stderr, "Failed to remove pidfile\n");
}

static int
setup_pidfile()
{
	int f, error, pid;
	char pid_str[21];

	if (pidfile == NULL)
		return 0;

	pid = getpid();

	error = sprintf(pid_str, "%d", pid);
	if (error < 0)
		goto fail;

	f = open(pidfile, O_CREAT|O_EXCL|O_WRONLY, 0644);
	if (f < 0)
		goto fail;

	error = atexit(remove_pidfile);
	if (error < 0) {
		close(f);
		remove_pidfile();
		goto fail;
	}

	if (0 > (write(f, (void*)pid_str, strlen(pid_str)))) {
		close(f);
		goto fail;
	}

	error = close(f);
	if (error < 0)
		goto fail;

	return 0;

fail:
	fprintf(stderr, "Failed to set up pidfile\n");
	return -1;
}

void uvm_dump_vcpus(void);
void uvm_ioapic_dump(void);
void uvm_ahci_dump(void);
const char *uvm_vsock_dir(uint32_t *cid);

static void
uvm_dump_all(void)
{
	uvm_dump_vcpus();
	uvm_ioapic_dump();
	uvm_ahci_dump();
}

/* uvm: suspend the VM (kicks all vCPUs); give up and _exit after 10 s. */
static void
uvm_power_off(void)
{
	uvm_dump_all();
	xh_hv_pause(0);  /* a paused vCPU would never see the suspend */
	(void) xh_vm_suspend(VM_SUSPEND_POWEROFF);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC),
		dispatch_get_global_queue(0, 0), ^{
			fprintf(stderr, "uvm-vmm: vCPUs did not stop, exiting\n");
			uvm_prof_stop();
			_exit(124);
		});
}

/*
 * On GitHub's Macs, which are VMs themselves, a vCPU's thread sometimes gets the guest's page fault just after hv_vcpu_run: a
 * SIGSEGV at one of the guest's kernel addresses, on an instruction of ours that reads memory which is there. No pointer of ours
 * can be such an address, so the instruction runs again.
 */
static void
guests_fault(int sig, siginfo_t *info, UNUSED void *context)
{
	static const char text[] = "uvm-vmm: got a page fault of the guest's, went on\n";
	static atomic_int seen;

	if ((uintptr_t)info->si_addr >= 0xffff800000000000ull && atomic_fetch_add(&seen, 1) < 1000)
		(void)!write(STDERR_FILENO, text, sizeof(text) - 1);
	else
		signal(sig, SIG_DFL);
}

int
main(int argc, char *argv[])
{
	int c, error, gdb_port, bvmcons, fw;
	int dump_guest_memory, max_vcpus, mptgen;
	int rtc_localtime;
	const char *wrong;
	uint64_t rip;
	size_t memsize;
	struct sigaction sa_ign;

	uvm_mark("main");
	/* UVM_VMM_STARTED=FILE: when this process started, for timing a start from the VMM itself. */
	if (getenv("UVM_VMM_STARTED") != NULL) {
		FILE *f = fopen(getenv("UVM_VMM_STARTED"), "w");
		struct timeval tv;

		gettimeofday(&tv, NULL);
		if (f != NULL) {
			fprintf(f, "%ld.%06d\n", (long)tv.tv_sec, (int)tv.tv_usec);
			fclose(f);
		}
	}
	uvm_mark("started");
	uvm_prof_init();

	bvmcons = 0;
	dump_guest_memory = 0;
	progname = basename(argv[0]);
	gdb_port = 0;
	guest_ncpus = 1;
	print_mac = 0;
	memsize = 256 * MB;
	mptgen = 1;
	rtc_localtime = 1;
	fw = 0;

	while ((c = getopt(argc, argv, "behvuwxMACHPWY:f:F:g:c:s:m:l:p:U:")) != -1) {
		switch (c) {
		case 'A':
			acpi = 1;
			break;
		case 'b':
			bvmcons = 1;
			break;
		case 'c':
			guest_ncpus = atoi(optarg);
			break;
		case 'C':
			dump_guest_memory = 1;
			break;
		case 'f':
			if (firmware_parse(optarg) != 0) {
				exit (1);
			} else {
				fw = 1;
				break;
			}
		case 'F':
			pidfile = optarg;
			break;
		case 'g':
			gdb_port = atoi(optarg);
			break;
		case 'l':
			if (lpc_device_parse(optarg) != 0) {
				errx(EX_USAGE, "invalid lpc device "
				    "configuration '%s'", optarg);
			}
			break;
		case 's':
			if (pci_parse_slot(optarg) != 0)
				exit(1);
			else
				break;
		case 'm':
			error = parse_memsize(optarg, &memsize);
			if (error)
				errx(EX_USAGE, "invalid memsize '%s'", optarg);
			break;
		case 'p':
			if ((wrong = publish_add(optarg)) != NULL)
				errx(EX_USAGE, "cannot publish '%s': %s", optarg, wrong);
			break;
		case 'M':
			print_mac = 1;
			break;
		case 'H':
			guest_vmexit_on_hlt = 1;
			break;
		case 'P':
			guest_vmexit_on_pause = 1;
			break;
		case 'e':
			strictio = 1;
			break;
		case 'u':
			rtc_localtime = 0;
			break;
		case 'U':
			guest_uuid_str = optarg;
			break;
		case 'w':
			strictmsr = 0;
			break;
		case 'W':
			virtio_msix = 0;
			break;
		case 'x':
			x2apic_mode = 1;
			break;
		case 'Y':
			mptgen = 0;
			break;
		case 'v':
			show_version();
		case 'h':
			usage(0);
		default:
			usage(1);
		}
	}

	if (fw != 1)
		usage(1);
	uvm_mark("arguments");

	/*
	 * We don't want SIGPIPEs ever, be sure to do this before any threads
	 * are created.
	 */
	sa_ign.sa_handler = SIG_IGN;
	sa_ign.sa_flags = 0;
	error = sigaction(SIGPIPE, &sa_ign, NULL);
	if (error) {
		perror("sigaction(SIGPIPE)");
		exit(1);
	}
	struct sigaction sa_fault = { .sa_sigaction = guests_fault, .sa_flags = SA_SIGINFO };
	(void)sigaction(SIGSEGV, &sa_fault, NULL);
	(void)sigaction(SIGBUS, &sa_fault, NULL);

#ifdef HAVE_OCAML
	caml_startup(argv) ;
	caml_release_runtime_system();
#endif
	if (publish_listen() != 0)
		exit(EX_UNAVAILABLE);
	uvm_mark("options");
	error = xh_vm_create();
	if (error) {
		fprintf(stderr, "Unable to create VM (%d)\n", error);
		exit(1);
	}

	if (guest_ncpus < 1) {
		fprintf(stderr, "Invalid guest vCPUs (%d)\n", guest_ncpus);
		exit(1);
	}

	max_vcpus = num_vcpus_allowed();
	if (guest_ncpus > max_vcpus) {
		fprintf(stderr, "%d vCPUs requested but only %d available\n",
			guest_ncpus, max_vcpus);
		exit(1);
	}

	uvm_mark("VM");
	error = xh_vm_setup_memory(memsize, VM_MMAP_ALL);
	if (error) {
		fprintf(stderr, "Unable to setup memory (%d)\n", error);
		exit(1);
	}

	uvm_mark("memory");
	error = init_msr();
	if (error) {
		fprintf(stderr, "init_msr error %d\n", error);
		exit(1);
	}

	error = setup_pidfile();
	if (error) {
		fprintf(stderr, "pidfile error %d\n", error);
		exit(1);
	}

	init_mem();
	init_inout();
	pci_irq_init();
	ioapic_init();

	rtc_init(rtc_localtime);
	sci_init();

	uvm_mark("chips");
	/*
	 * Exit if a device emulation finds an error in it's initilization
	 */
	if (init_pci() != 0)
		exit(1);
	if (publish_count() > 0) {
		uint32_t cid = 0;
		const char *dir = uvm_vsock_dir(&cid);

		if (dir == NULL)
			errx(EX_USAGE, "-p needs a virtio-sock device");
		if (publish_start(dir, cid) != 0)
			errx(EX_OSERR, "cannot serve the published ports");
	}

	if (gdb_port != 0)
		init_dbgport(gdb_port);

	if (bvmcons)
		init_bvmcons();

	/*
	 * build the guest tables, MP etc.
	 */
	if (mptgen) {
		error = mptable_build(guest_ncpus);
		if (error)
			exit(1);
	}

	error = smbios_build();
	assert(error == 0);
	uvm_mark("SMBIOS");

	if (acpi) {
		error = acpi_build(guest_ncpus);
		assert(error == 0);
		uvm_mark("ACPI");
	}

	if (bootrom()) {
		fwctl_init();
	}

	rip = 0;

	// Use GCD to register signal handlers. These are not reentrant, so can call xhyve directly
	dispatch_queue_t pause_queue = dispatch_queue_create("uvm.pause", DISPATCH_QUEUE_SERIAL);
	dispatch_source_t sigusr1_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, pause_queue);
	dispatch_source_t sigusr2_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, pause_queue);

	/* UVM_VMM_PAUSED=FILE: made once the processors stand still and the disks' requests are written, so the disk files can be copied; gone on resume. */
	dispatch_source_set_event_handler(sigusr1_source, ^{
			const char *paused = getenv("UVM_VMM_PAUSED");
			bool still, idle;

			fprintf(stderr, "received sigusr1, pausing\n");
			xh_hv_pause(1);
			still = xh_hv_pause_quiet(2000);
			idle = blockif_quiesce_all(5000) == 0;
			fprintf(stderr, "uvm-vmm: paused: processors %s, disks %s\n", still ? "stopped" : "STILL RUNNING", idle ? "written" : "STILL BUSY");
			if (paused != NULL && still && idle)
				close(open(paused, O_WRONLY | O_CREAT | O_TRUNC, 0644));
		});
	dispatch_source_set_event_handler(sigusr2_source, ^{
			fprintf(stderr, "received sigusr2, unpausing\n");
			if (getenv("UVM_VMM_PAUSED") != NULL)
				unlink(getenv("UVM_VMM_PAUSED"));
			xh_hv_pause(0);
		});

	signal(SIGUSR1, SIG_IGN);
	signal(SIGUSR2, SIG_IGN);
#ifdef SIGINFO
	/* SIGINFO: each processor's exits by reason, MMIO pages and I/O ports so far, on stderr; the VM runs on. */
	dispatch_source_t siginfo_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINFO, 0, dispatch_get_global_queue(0, 0));
	dispatch_source_set_event_handler(siginfo_source, ^{
			uvm_dump_all();
		});
	signal(SIGINFO, SIG_IGN);
	dispatch_resume(siginfo_source);
#endif

	dispatch_resume(sigusr1_source);
	dispatch_resume(sigusr2_source);

	/*
	 * uvm: hard power-off. A process whose vCPU threads sit in
	 * hv_vcpu_run() may never die from SIGKILL (seen on GitHub's Intel
	 * runners), so SIGQUIT suspends the VM, which kicks every vCPU out
	 * with hv_vcpu_interrupt() and exits through vmexit_suspend().
	 * UVM_VMM_TIMEOUT=SECONDS does the same after that many seconds.
	 */
	dispatch_source_t sigquit_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGQUIT, 0, dispatch_get_global_queue(0, 0));
	dispatch_source_set_event_handler(sigquit_source, ^{
			fprintf(stderr, "uvm-vmm: power off (SIGQUIT)\n");
			vi_report();
			uint64_t cr3 = 0;
			if (getenv("UVM_VMM_THREADS") != NULL && xh_vm_get_register(0, VM_REG_GUEST_CR3, &cr3) == 0)
				uvm_threads_say(cr3);
			uvm_power_off();
		});
	signal(SIGQUIT, SIG_IGN);
	dispatch_resume(sigquit_source);
	/* UVM_VMM_TRACE=SECONDS: print vCPU exit statistics that often. */
	if (getenv("UVM_VMM_TRACE") != NULL) {
		long every = strtol(getenv("UVM_VMM_TRACE"), NULL, 10);
		if (every > 0) {
			dispatch_source_t tr = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
				dispatch_get_global_queue(0, 0));
			dispatch_source_set_timer(tr, dispatch_time(DISPATCH_TIME_NOW, every * NSEC_PER_SEC),
				(uint64_t) every * NSEC_PER_SEC, NSEC_PER_SEC / 10);
			dispatch_source_set_event_handler(tr, ^{ uvm_dump_all(); });
			dispatch_resume(tr);
		}
	}
	/* UVM_VMM_PEEK=GPA[,GPA...]: print the 8 bytes at each guest physical
	 * address every UVM_VMM_TRACE seconds (default 30). */
	if (getenv("UVM_VMM_PEEK") != NULL) {
		long every = getenv("UVM_VMM_TRACE") ? strtol(getenv("UVM_VMM_TRACE"), NULL, 10) : 30;
		static char peek[1024];
		snprintf(peek, sizeof(peek), "%s", getenv("UVM_VMM_PEEK"));
		dispatch_source_t pk = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
			dispatch_get_global_queue(0, 0));
		dispatch_source_set_timer(pk, dispatch_time(DISPATCH_TIME_NOW, (every > 0 ? every : 30) * NSEC_PER_SEC),
			(uint64_t) (every > 0 ? every : 30) * NSEC_PER_SEC, NSEC_PER_SEC / 10);
		dispatch_source_set_event_handler(pk, ^{
			char buf[1024], *p, *save = NULL;
			snprintf(buf, sizeof(buf), "%s", peek);
			for (p = strtok_r(buf, ",", &save); p; p = strtok_r(NULL, ",", &save)) {
				uint64_t a = strtoull(p, NULL, 0);
				uint64_t *v = xh_vm_map_gpa(a, 8);
				fprintf(stderr, "uvm-vmm: peek %#llx = %#llx\n", (unsigned long long)a,
				    v ? (unsigned long long)*v : 0ull);
			}
		});
		dispatch_resume(pk);
	}
	/* UVM_VMM_MEMDUMP=SECONDS,DIR: write guest memory to DIR/mem (sparse,
	 * offset = guest physical address) that many seconds after start. */
	if (getenv("UVM_VMM_MEMDUMP") != NULL) {
		static char mdir[1024];
		char *comma;
		long secs = strtol(getenv("UVM_VMM_MEMDUMP"), &comma, 10);
		if (secs > 0 && *comma == ',') {
			snprintf(mdir, sizeof(mdir), "%s", comma + 1);
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, secs * NSEC_PER_SEC),
				dispatch_get_global_queue(0, 0), ^{ uvm_kboot_memdump(mdir); });
		}
	}
	if (getenv("UVM_VMM_TIMEOUT") != NULL) {
		long secs = strtol(getenv("UVM_VMM_TIMEOUT"), NULL, 10);
		if (secs > 0) {
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, secs * NSEC_PER_SEC),
				dispatch_get_global_queue(0, 0), ^{
					fprintf(stderr, "uvm-vmm: power off (timeout %lds)\n", secs);
					uvm_power_off();
				});
		}
	}

	uvm_mark("signals");
	vcpu_add(BSP, BSP, rip);

	/*
	 * Head off to the main event dispatch loop
	 */
	mevent_dispatch();

	exit(1);
}
