/*
 * Sampling profiler of the guest, seen from the VMM; the guest is unchanged.
 *
 * UVM_VMM_PROF=FILE turns it on, UVM_VMM_PROF_US=N sets the sampling interval
 * (default 1000), UVM_VMM_PROF_SLICE_MS=N the length of a slice (default 100).
 * ../../../tools/kprof.py reads FILE and describes its format.
 *
 * A sampler thread advances a global tick and interrupts the vCPUs that are
 * inside hv_vcpu_run. Each vCPU thread compares the tick with the last one it
 * recorded, at every exit and again before every entry, and writes one sample
 * that weighs all the ticks since. A tick found at an exit hit guest code; one
 * found before an entry hit our handling of the previous exit (or the sleep
 * after HLT) and counts for the guest instruction that caused it.
 *
 * A writer thread wakes up every slice: it writes the samples, what each
 * vCPU spent on which exits since the last time, and the Mach-O headers of the
 * kernel collections it finds in guest memory below a sampled RIP.
 *
 * Guest memory is only read, through our own page table walk: vm_gla2gpa()
 * sets accessed bits and injects faults.
 */

#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <time.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/vmm/vmm_api.h>
#include <xhyve/vmm/intel/vmcs.h>
#include <xhyve/uvm_prof.h>

#define RING_SIZE (4u << 20)
#define MAX_FRAMES 24
#define MAX_STACK 16
#define NREASONS 70
#define NSLOTS 1024
#define NHASH 2048
#define MAX_IMAGES 64

static uint64_t slice_ns = 100000000;

#define PG 4096ull
#define PTE_PRESENT 0x01
#define PTE_LARGE 0x80
#define PTE_ADDR 0x000ffffffffff000ull
#define LONG_MODE_ACTIVE 0x400	/* in EFER */

/* Where XNU x86_64 has its collections: kext map, then the kernel itself. */
#define KERNEL_LO 0xffffff7f80000000ull
#define KERNEL_HI 0xffffff8080000000ull

enum { REC_SAMPLE = 1, REC_SLICE, REC_IMAGE, REC_END };
enum { KIND_GUEST, KIND_VMM, KIND_IDLE };
enum { FLAG_LONG = 1, FLAG_USER = 2 };
enum { ACCT_GUEST, ACCT_REASON, ACCT_IO, ACCT_MMIO, ACCT_RDMSR, ACCT_WRMSR,
	ACCT_CPUID, ACCT_RAM, ACCT_OTHER, ACCT_PROF, ACCT_MMIO_PAGE };
enum { ST_OFF, ST_GUEST, ST_VMM };

struct file_header {
	char magic[8];
	uint32_t size, version, interval_us, slice_ms;
	uint64_t epoch_ns;	/* wall clock at time 0 */
	uint64_t host_tsc, tsc_hz;
	uint64_t reserved[2];
};

struct rec {
	uint32_t type, len;	/* len: bytes after this header */
};

struct sample {
	uint64_t t;		/* when it was recorded */
	uint64_t tick;		/* its first tick */
	uint64_t guest_tsc, rip, cr3, rsp;
	uint32_t weight;	/* ticks */
	uint16_t reason;
	uint8_t vcpu, kind, flags, nframes, nstack, pad[5];
	uint64_t words[MAX_FRAMES + MAX_STACK];	/* frames, then stack from rsp */
};

CTASSERT(offsetof(struct sample, words) == 64);

struct slice {
	uint64_t t0, t1;
	uint32_t vcpu, n;
};

struct acct {
	uint32_t kind, write;
	uint64_t key, n, ns;
};

struct image {
	uint64_t t, addr;
	uint32_t filetype, namelen, hdrlen, pad;
};

struct end {
	uint64_t t, ticks, kicks, dropped;
};

struct counters {
	uint32_t state, reason, nslots;
	uint64_t since, guest_ns, guest_n, prof_ns, prof_n;
	uint64_t reason_n[NREASONS], reason_ns[NREASONS];
	struct acct slot[NSLOTS];	/* [0]: whatever didn't fit */
};

struct vcpu_prof {
	atomic_uint state;	/* for the sampler */
	atomic_uint seq;	/* odd while c changes */
	struct counters c;
	uint16_t hash[NHASH];
	struct acct *slot;	/* of the exit being handled */
	uint64_t done, rip, sliced;	/* sliced: end of the last slice, writer only */
	uint8_t *ring;
	atomic_ullong head, tail, dropped;
};

struct collection {
	uint64_t addr, lo, hi, hash;
	int stable, passes;
};

int uvm_prof_on;

static struct vcpu_prof *vcpus[VM_MAXCPU];
static atomic_ullong tick, kicks;
static uint64_t start_ns, interval_ns;

static pthread_mutex_t file_mtx = PTHREAD_MUTEX_INITIALIZER;
static FILE *file;
static struct counters cur, last[VM_MAXCPU];

static struct collection collections[MAX_IMAGES];
static atomic_int ncollections, want_hint, hint_state;
static uint64_t hint_rip, hint_cr3, kernel_cr3;
static int scan_wait, scan_backoff = 1;

static uint64_t
now_ns(void)
{
	return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start_ns;
}

/*
 * Guest memory. NULL when gva is not mapped to RAM or ROM; *hole is then how
 * much address space, aligned to itself, is known to be missing with it.
 */
static const uint8_t *
guest_ptr(uint64_t cr3, uint64_t gva, uint64_t *hole)
{
	uint64_t pa = cr3 & PTE_ADDR, pte, size;
	const uint64_t *table;
	const uint8_t *p;
	int level;

	*hole = PG;
	if ((uint64_t)((int64_t)(gva << 16) >> 16) != gva)
		return NULL;
	for (level = 3; level >= 0; level--) {
		size = PG << (9 * level);
		if ((table = xh_vm_map_gpa(pa, PG)) == NULL)
			break;
		pte = ((const volatile uint64_t *)table)[(gva / size) & 0x1ff];
		if (!(pte & PTE_PRESENT))
			break;
		pa = pte & PTE_ADDR;
		if (level > 0 && (pte & PTE_LARGE)) {
			if (level == 3)
				break;
			pa = (pa & ~(size - 1)) | (gva & (size - 1) & ~(PG - 1));
			level = 0;
		}
	}
	if (level >= 0) {
		*hole = size;
		return NULL;
	}
	p = xh_vm_map_gpa(pa, PG);
	return p ? p + (gva & (PG - 1)) : NULL;
}

static int
guest_read(uint64_t cr3, uint64_t gva, void *buf, size_t len)
{
	uint8_t *out = buf;
	uint64_t hole;

	while (len > 0) {
		size_t n = (size_t)(PG - (gva & (PG - 1)));
		const uint8_t *p = guest_ptr(cr3, gva, &hole);

		if (p == NULL)
			return 0;
		if (n > len)
			n = len;
		memcpy(out, p, n);
		out += n;
		gva += n;
		len -= n;
	}
	return 1;
}

/*
 * Return addresses along the frame pointers. An interrupt handler's chain
 * continues on the interrupted thread's stack, so it may turn back twice.
 */
static int
walk_frames(uint64_t cr3, uint64_t fp, uint64_t *out)
{
	uint64_t frame[2];
	int n, jumps = 0;

	for (n = 0; n < MAX_FRAMES; n++) {
		if (fp == 0 || (fp & 7) || !guest_read(cr3, fp, frame, sizeof(frame)) || frame[1] == 0)
			break;
		out[n] = frame[1];
		if (frame[0] == fp || ((frame[0] < fp || frame[0] - fp > 0x10000) && ++jumps > 2))
			return n + 1;
		fp = frame[0];
	}
	return n;
}

static void
ring_copy(struct vcpu_prof *p, uint64_t at, const void *buf, size_t len)
{
	size_t off = at % RING_SIZE, n = RING_SIZE - off;

	if (n > len)
		n = len;
	memcpy(p->ring + off, buf, n);
	memcpy(p->ring, (const uint8_t *)buf + n, len - n);
}

static void
give_hint(uint64_t rip, uint64_t cr3)
{
	int i, n = atomic_load_explicit(&ncollections, memory_order_acquire), idle = 0;

	if (rip < KERNEL_LO || rip >= KERNEL_HI)
		return;
	if (!atomic_load_explicit(&want_hint, memory_order_relaxed))
		for (i = 0; i < n; i++)
			if (rip >= collections[i].lo && rip < collections[i].hi)
				return;
	if (!atomic_compare_exchange_strong(&hint_state, &idle, 1))
		return;
	hint_rip = rip;
	hint_cr3 = cr3;
	atomic_store(&hint_state, 2);
}

static void
record(int vcpu, struct vcpu_prof *p, uint8_t kind, uint64_t upto)
{
	struct sample s;
	struct rec r = { REC_SAMPLE, 0 };
	uint64_t rbp = 0, head;

	memset(&s, 0, offsetof(struct sample, words));
	s.t = now_ns();
	s.tick = (p->done + 1) * interval_ns;
	s.weight = (uint32_t)(upto - p->done);
	p->done = upto;
	s.guest_tsc = __builtin_ia32_rdtsc() + vmcs_read(vcpu, VMCS_TSC_OFFSET);
	s.rip = p->rip;
	s.cr3 = vmcs_read(vcpu, VMCS_GUEST_CR3);
	s.rsp = vmcs_read(vcpu, VMCS_GUEST_RSP);
	s.reason = (uint16_t)p->c.reason;
	s.vcpu = (uint8_t)vcpu;
	s.kind = kind;
	if ((vmcs_read(vcpu, VMCS_GUEST_CS_SELECTOR) & 3) == 3)
		s.flags |= FLAG_USER;
	if (vmcs_read(vcpu, VMCS_GUEST_IA32_EFER) & LONG_MODE_ACTIVE) {
		s.flags |= FLAG_LONG;
		hv_vcpu_read_register((hv_vcpuid_t)vcpu, HV_X86_RBP, &rbp);
		s.nframes = (uint8_t)walk_frames(s.cr3, rbp, s.words);
		s.nstack = MAX_STACK;
		if (s.rsp > UINT64_MAX - MAX_STACK * 8 ||
		    !guest_read(s.cr3, s.rsp, s.words + s.nframes, MAX_STACK * 8))
			s.nstack = 0;
		if (!(s.flags & FLAG_USER))
			give_hint(s.rip, s.cr3);
	} else
		s.rip += vmcs_read(vcpu, VMCS_GUEST_CS_BASE);

	r.len = (uint32_t)(offsetof(struct sample, words) + 8u * (s.nframes + s.nstack));
	head = atomic_load_explicit(&p->head, memory_order_relaxed);
	if (head + sizeof(r) + r.len - atomic_load_explicit(&p->tail, memory_order_acquire) > RING_SIZE) {
		atomic_fetch_add(&p->dropped, s.weight);
		return;
	}
	ring_copy(p, head, &r, sizeof(r));
	ring_copy(p, head + sizeof(r), &s, r.len);
	atomic_store_explicit(&p->head, head + sizeof(r) + r.len, memory_order_release);
}

static void
counters_begin(struct vcpu_prof *p)
{
	atomic_fetch_add_explicit(&p->seq, 1, memory_order_relaxed);
	atomic_thread_fence(memory_order_release);
}

static void
counters_end(struct vcpu_prof *p)
{
	atomic_fetch_add_explicit(&p->seq, 1, memory_order_release);
}

static struct acct *
find_slot(struct vcpu_prof *p, uint32_t kind, uint32_t write, uint64_t key)
{
	struct counters *c = &p->c;
	struct acct *a;
	uint32_t h, i;

	if (kind == ACCT_MMIO && c->nslots > NSLOTS * 3 / 4) {
		kind = ACCT_MMIO_PAGE;
		key &= ~(PG - 1);
	}
	h = (uint32_t)(((key ^ ((uint64_t)kind << 56) ^ ((uint64_t)write << 55)) * 0x9e3779b97f4a7c15ull) >> 53);
	for (i = h; p->hash[i]; i = (i + 1) % NHASH) {
		a = &c->slot[p->hash[i]];
		if (a->key == key && a->kind == kind && a->write == write)
			return a;
	}
	if (c->nslots == NSLOTS)
		return &c->slot[0];
	p->hash[i] = (uint16_t)c->nslots;
	a = &c->slot[c->nslots++];
	a->kind = kind;
	a->write = write;
	a->key = key;
	return a;
}

static struct acct *
exit_slot(int vcpu, struct vcpu_prof *p, uint32_t reason, uint64_t qual)
{
	uint64_t v = 0;

	switch (reason) {
	case EXIT_REASON_INOUT:
		return find_slot(p, ACCT_IO, !(qual & 8), (qual >> 16) & 0xffff);
	case EXIT_REASON_EPT_FAULT:
		v = vmcs_gpa(vcpu);
		if (xh_vm_map_gpa(v & ~(PG - 1), PG) != NULL)
			return find_slot(p, ACCT_RAM, (qual >> 1) & 1, 0);
		return find_slot(p, ACCT_MMIO, (qual >> 1) & 1, v);
	case EXIT_REASON_RDMSR:
	case EXIT_REASON_WRMSR:
		hv_vcpu_read_register((hv_vcpuid_t)vcpu, HV_X86_RCX, &v);
		return find_slot(p, reason == EXIT_REASON_RDMSR ? ACCT_RDMSR : ACCT_WRMSR, 0, v & 0xffffffff);
	case EXIT_REASON_CPUID:
		hv_vcpu_read_register((hv_vcpuid_t)vcpu, HV_X86_RAX, &v);
		return find_slot(p, ACCT_CPUID, 0, v & 0xffffffff);
	default:
		return NULL;
	}
}

static struct vcpu_prof *
vcpu_start(int vcpu)
{
	struct vcpu_prof *p;

	if ((p = calloc(1, sizeof(*p))) == NULL || (p->ring = malloc(RING_SIZE)) == NULL)
		xhyve_abort("uvm-prof: out of memory\n");
	p->c.nslots = 1;
	p->c.slot[0].kind = ACCT_OTHER;
	p->c.since = p->sliced = now_ns();
	p->done = atomic_load(&tick);
	return p;
}

static void
close_handling(int vcpu, struct vcpu_prof *p)
{
	struct counters *c = &p->c;
	uint64_t t = now_ns(), upto = atomic_load(&tick);

	counters_begin(p);
	c->reason_ns[c->reason] += t - c->since;
	if (p->slot != NULL)
		p->slot->ns += t - c->since;
	c->since = t;
	counters_end(p);
	if (upto != p->done) {
		record(vcpu, p, c->reason == EXIT_REASON_HLT ? KIND_IDLE : KIND_VMM, upto);
		counters_begin(p);
		c->since = now_ns();
		c->prof_ns += c->since - t;
		c->prof_n++;
		counters_end(p);
	}
}

void
uvm_prof_vcpu_enter(int vcpu)
{
	struct vcpu_prof *p = vcpus[vcpu];
	int first = p == NULL;

	if (first)
		p = vcpu_start(vcpu);
	else
		close_handling(vcpu, p);
	counters_begin(p);
	p->c.state = ST_GUEST;
	counters_end(p);
	if (first)
		__atomic_store_n(&vcpus[vcpu], p, __ATOMIC_RELEASE);
	/*
	 * Publish the state before the last look at the tick: either this sees
	 * a new tick or the sampler sees ST_GUEST and interrupts.
	 */
	atomic_store(&p->state, ST_GUEST);
	if (!first && atomic_load(&tick) != p->done)
		record(vcpu, p, p->c.reason == EXIT_REASON_HLT ? KIND_IDLE : KIND_VMM, atomic_load(&tick));
}

void
uvm_prof_vcpu_exit(int vcpu, uint64_t rip, uint32_t reason, uint64_t qual)
{
	struct vcpu_prof *p = vcpus[vcpu];
	struct counters *c = &p->c;
	uint64_t t = now_ns(), upto;

	atomic_store_explicit(&p->state, ST_VMM, memory_order_relaxed);
	upto = atomic_load(&tick);
	if (reason >= NREASONS)
		reason = NREASONS - 1;
	p->rip = rip;
	counters_begin(p);
	c->state = ST_VMM;
	c->guest_ns += t - c->since;
	c->guest_n++;
	c->since = t;
	c->reason = reason;
	c->reason_n[reason]++;
	p->slot = exit_slot(vcpu, p, reason, qual);
	if (p->slot != NULL)
		p->slot->n++;
	counters_end(p);
	if (upto != p->done) {
		record(vcpu, p, KIND_GUEST, upto);
		counters_begin(p);
		c->since = now_ns();
		c->prof_ns += c->since - t;
		c->prof_n++;
		counters_end(p);
	}
}

void
uvm_prof_vcpu_suspend(int vcpu)
{
	if (vcpus[vcpu] != NULL && atomic_load(&vcpus[vcpu]->state) == ST_VMM)
		close_handling(vcpu, vcpus[vcpu]);
}

static void *
sampler(UNUSED void *arg)
{
	mach_timebase_info_data_t tb;
	thread_time_constraint_policy_data_t rt;
	hv_vcpuid_t ids[VM_MAXCPU];
	uint64_t n = 0, now, at;
	uint32_t rnd = 0x9e3779b9;
	unsigned k;
	int i;

	pthread_setname_np("uvm-prof:tick");
	mach_timebase_info(&tb);
#define NS_TO_MACH(ns) ((ns) * tb.denom / tb.numer)
	rt.period = (uint32_t)NS_TO_MACH(interval_ns);
	rt.computation = (uint32_t)NS_TO_MACH(50000);	/* the least xnu takes */
	rt.constraint = (uint32_t)NS_TO_MACH(interval_ns / 2 > 50000 ? interval_ns / 2 : 50000);
	rt.preemptible = 1;
	thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY,
	    (thread_policy_t)&rt, THREAD_TIME_CONSTRAINT_POLICY_COUNT);

	while (uvm_prof_on) {
		/* each tick somewhere in its interval, not in step with guest timers */
		rnd ^= rnd << 13;
		rnd ^= rnd >> 17;
		rnd ^= rnd << 5;
		at = start_ns + (n + 1) * interval_ns + rnd % interval_ns;
		mach_wait_until(NS_TO_MACH(at));
		now = now_ns();
		n = now / interval_ns > n ? now / interval_ns : n + 1;
		atomic_store(&tick, n);
		for (i = 0, k = 0; i < VM_MAXCPU; i++) {
			struct vcpu_prof *p = __atomic_load_n(&vcpus[i], __ATOMIC_ACQUIRE);
			if (p != NULL && atomic_load(&p->state) == ST_GUEST)
				ids[k++] = (hv_vcpuid_t)i;
		}
		if (k > 0) {
			hv_vcpu_interrupt(ids, k);
			atomic_fetch_add_explicit(&kicks, k, memory_order_relaxed);
		}
	}
	return NULL;
}

static void
write_rec(uint32_t type, const void *a, size_t alen, const void *b, size_t blen)
{
	struct rec r = { type, (uint32_t)(alen + blen) };

	fwrite(&r, sizeof(r), 1, file);
	fwrite(a, alen, 1, file);
	if (blen > 0)
		fwrite(b, blen, 1, file);
}

static void
write_samples(struct vcpu_prof *p)
{
	uint64_t tail = atomic_load_explicit(&p->tail, memory_order_relaxed);
	uint64_t head = atomic_load_explicit(&p->head, memory_order_acquire);

	while (tail != head) {
		size_t off = tail % RING_SIZE, n = RING_SIZE - off;
		if (n > head - tail)
			n = (size_t)(head - tail);
		fwrite(p->ring + off, n, 1, file);
		tail += n;
	}
	atomic_store_explicit(&p->tail, tail, memory_order_release);
}

static int
snapshot(struct vcpu_prof *p, struct counters *c)
{
	unsigned seq;
	int tries;

	for (tries = 0; tries < 10000; tries++) {
		seq = atomic_load_explicit(&p->seq, memory_order_acquire);
		if (seq & 1)
			continue;
		memcpy(c, &p->c, offsetof(struct counters, slot));
		if (c->nslots <= NSLOTS)
			memcpy(c->slot, p->c.slot, c->nslots * sizeof(c->slot[0]));
		atomic_thread_fence(memory_order_acquire);
		if (atomic_load_explicit(&p->seq, memory_order_relaxed) == seq)
			return 1;
	}
	return 0;
}

static uint32_t
add_acct(struct acct *out, uint32_t n, struct acct id, uint64_t cn, uint64_t cns, uint64_t *ln, uint64_t *lns)
{
	id.n = cn > *ln ? cn - *ln : 0;
	id.ns = cns > *lns ? cns - *lns : 0;
	*ln += id.n;
	*lns += id.ns;
	if (id.n == 0 && id.ns == 0)
		return n;
	out[n] = id;
	return n + 1;
}

static void
write_slice(int vcpu, struct vcpu_prof *p)
{
	static struct acct out[NSLOTS + NREASONS + 2];
	struct counters *l = &last[vcpu];
	struct slice s;
	uint64_t t;
	uint32_t i;

	if (!snapshot(p, &cur))
		return;
	t = now_ns();
	if (t > cur.since) {
		if (cur.state == ST_GUEST)
			cur.guest_ns += t - cur.since;
		else
			cur.reason_ns[cur.reason] += t - cur.since;
	}
	s.t0 = p->sliced;
	s.t1 = p->sliced = t;
	s.vcpu = (uint32_t)vcpu;
	s.n = add_acct(out, 0, (struct acct){ .kind = ACCT_GUEST }, cur.guest_n, cur.guest_ns, &l->guest_n, &l->guest_ns);
	s.n = add_acct(out, s.n, (struct acct){ .kind = ACCT_PROF }, cur.prof_n, cur.prof_ns, &l->prof_n, &l->prof_ns);
	for (i = 0; i < NREASONS; i++)
		s.n = add_acct(out, s.n, (struct acct){ .kind = ACCT_REASON, .key = i },
		    cur.reason_n[i], cur.reason_ns[i], &l->reason_n[i], &l->reason_ns[i]);
	for (i = 0; i < cur.nslots; i++)
		s.n = add_acct(out, s.n, cur.slot[i], cur.slot[i].n, cur.slot[i].ns, &l->slot[i].n, &l->slot[i].ns);
	write_rec(REC_SLICE, &s, sizeof(s), out, s.n * sizeof(out[0]));
}

/* The parts of mach-o/loader.h this needs. */
#define MACHO_MAGIC 0xfeedfacfu
#define FT_EXECUTE 2
#define FT_KEXT 11
#define FT_FILESET 12
#define CMD_SEGMENT 0x19
#define CMD_FILESET_ENTRY 0x80000035u
#define MAX_HEADER (1u << 20)

struct macho_header {
	uint32_t magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved;
};

struct macho_segment {
	uint32_t cmd, cmdsize;
	char segname[16];
	uint64_t vmaddr, vmsize, fileoff, filesize;
	uint32_t maxprot, initprot, nsects, flags;
};

struct macho_fileset_entry {
	uint32_t cmd, cmdsize;
	uint64_t vmaddr, fileoff;
	uint32_t name, reserved;
};

/* Header and load commands, malloc'd, or NULL if there are none at addr. */
static uint8_t *
read_macho(uint64_t cr3, uint64_t addr, size_t *len)
{
	struct macho_header h;
	uint8_t *buf;

	if (!guest_read(cr3, addr, &h, sizeof(h)) || h.magic != MACHO_MAGIC || h.sizeofcmds > MAX_HEADER)
		return NULL;
	*len = sizeof(h) + h.sizeofcmds;
	if ((buf = malloc(*len)) != NULL && !guest_read(cr3, addr, buf, *len)) {
		free(buf);
		return NULL;
	}
	return buf;
}

static const uint8_t *
next_cmd(const uint8_t *buf, size_t len, const uint8_t *lc)
{
	uint32_t size;

	if (lc == NULL)
		lc = buf + sizeof(struct macho_header);
	else {
		memcpy(&size, lc + 4, 4);
		lc += size;
	}
	if (lc + 8 > buf + len)
		return NULL;
	memcpy(&size, lc + 4, 4);
	return size < 8 || size > (size_t)(buf + len - lc) ? NULL : lc;
}

/*
 * What to add to the addresses in the load commands: the kernel slides them
 * in place early in its boot, until then they are the file's.
 */
static uint64_t
macho_range(const uint8_t *buf, size_t len, uint64_t addr, uint64_t *lo, uint64_t *hi)
{
	const struct macho_segment *seg;
	const uint8_t *lc;
	uint64_t text = addr;

	*lo = UINT64_MAX;
	*hi = 0;
	for (lc = next_cmd(buf, len, NULL); lc != NULL; lc = next_cmd(buf, len, lc)) {
		seg = (const void *)lc;
		if (seg->cmd != CMD_SEGMENT || seg->cmdsize < sizeof(*seg))
			continue;
		if (strncmp(seg->segname, "__TEXT", 16) == 0)
			text = seg->vmaddr;
		if (seg->vmsize == 0)
			continue;
		if (seg->vmaddr < *lo)
			*lo = seg->vmaddr;
		if (seg->vmaddr + seg->vmsize > *hi)
			*hi = seg->vmaddr + seg->vmsize;
	}
	*lo += addr - text;
	*hi += addr - text;
	return addr - text;
}

/*
 * The kernel collection's header lies below the code of everything in it.
 * Kernels from before collections have only their own header, and each kext's.
 */
static uint64_t
find_header(uint64_t cr3, uint64_t rip)
{
	uint64_t va, hole, lo, hi, nearest = 0;
	struct macho_header h;
	const uint8_t *p;
	uint8_t *buf;
	size_t len;

	for (va = rip & ~(PG - 1); va >= KERNEL_LO; va -= PG) {
		if ((p = guest_ptr(cr3, va, &hole)) == NULL) {
			va &= ~(hole - 1);
			continue;
		}
		memcpy(&h, p, sizeof(h));
		if (h.magic != MACHO_MAGIC || (h.filetype != FT_FILESET &&
		    (nearest != 0 || (h.filetype != FT_EXECUTE && h.filetype != FT_KEXT))))
			continue;
		if ((buf = read_macho(cr3, va, &len)) == NULL)
			continue;
		macho_range(buf, len, va, &lo, &hi);
		free(buf);
		if (rip < lo || rip >= hi)
			continue;
		if (h.filetype == FT_FILESET)
			return va;
		nearest = va;
	}
	return nearest;
}

static uint64_t
hash_bytes(uint64_t h, const void *buf, size_t len)
{
	const uint8_t *p = buf;

	while (len--)
		h = (h ^ *p++) * 0x100000001b3ull;
	return h;
}

static uint64_t
visit_image(uint64_t h, uint64_t addr, uint32_t type, const char *name, size_t namelen,
    const uint8_t *hdr, size_t len, int write)
{
	struct image im = { now_ns(), addr, type, (uint32_t)namelen, (uint32_t)len, 0 };
	struct rec r = { REC_IMAGE, (uint32_t)(sizeof(im) + namelen + len) };

	if (write) {
		fwrite(&r, sizeof(r), 1, file);
		fwrite(&im, sizeof(im), 1, file);
		fwrite(name, 1, namelen, file);
		if (len > 0)
			fwrite(hdr, 1, len, file);
	}
	h = hash_bytes(h, &addr, sizeof(addr));
	h = hash_bytes(h, name, namelen);
	return hash_bytes(h, hdr, len);
}

/* A hash of all headers of a collection, or 0; writes them if asked to. */
static uint64_t
visit_collection(struct collection *k, int write)
{
	const struct macho_fileset_entry *fse;
	const uint8_t *lc;
	uint8_t *buf, *sub;
	uint64_t h = 0xcbf29ce484222325ull, delta, lo, hi;
	size_t len, sublen, max;

	if ((buf = read_macho(kernel_cr3, k->addr, &len)) == NULL)
		return 0;
	delta = macho_range(buf, len, k->addr, &lo, &hi);
	k->lo = lo;
	k->hi = hi;
	h = visit_image(h, k->addr, ((struct macho_header *)(void *)buf)->filetype, "", 0, buf, len, write);
	for (lc = next_cmd(buf, len, NULL); lc != NULL; lc = next_cmd(buf, len, lc)) {
		fse = (const void *)lc;
		if (fse->cmd != CMD_FILESET_ENTRY || fse->cmdsize < sizeof(*fse) || fse->name >= fse->cmdsize)
			continue;
		max = fse->cmdsize - fse->name;
		sub = read_macho(kernel_cr3, fse->vmaddr + delta, &sublen);
		h = visit_image(h, fse->vmaddr + delta, 0, (const char *)lc + fse->name,
		    strnlen((const char *)lc + fse->name, max), sub, sub ? sublen : 0, write);
		free(sub);
	}
	free(buf);
	return h;
}

static void
write_images(int final)
{
	int i, n = atomic_load(&ncollections), pending = 0;
	uint64_t addr, rip = 0, h;

	if (atomic_load(&hint_state) == 2) {
		rip = hint_rip;
		kernel_cr3 = hint_cr3;
		atomic_store(&hint_state, 0);
	}
	for (i = 0; i < n; i++)
		if (rip >= collections[i].lo && rip < collections[i].hi)
			rip = 0;
	if (scan_wait > 0)
		scan_wait--;
	else if (rip != 0 && n < MAX_IMAGES) {
		addr = find_header(kernel_cr3, rip);
		for (i = 0; i < n; i++)
			if (collections[i].addr == addr)
				addr = 0;
		if (addr != 0) {
			collections[n] = (struct collection){ .addr = addr };
			visit_collection(&collections[n], 0);
			atomic_store_explicit(&ncollections, ++n, memory_order_release);
			scan_backoff = 1;
		} else {
			scan_wait = scan_backoff;
			if (scan_backoff < 16)
				scan_backoff *= 2;
		}
	}
	/*
	 * Write once two passes in a row agree, so not while the kernel slides
	 * them, then again when kexts of a paged collection turn up.
	 */
	for (i = 0; i < n; i++) {
		struct collection *k = &collections[i];
		if (k->stable && ++k->passes % 20 != 0)
			continue;
		if ((h = visit_collection(k, 0)) == 0) {
			pending |= !k->stable;
			continue;
		}
		if (k->stable && h == k->hash)
			continue;
		if (h == k->hash || final) {
			visit_collection(k, 1);
			k->stable = 1;
			continue;
		}
		k->hash = h;
		k->stable = 0;
		pending = 1;
	}
	atomic_store(&want_hint, pending);
}

static void
write_pass(int final)
{
	int i;

	for (i = 0; i < VM_MAXCPU; i++) {
		struct vcpu_prof *p = __atomic_load_n(&vcpus[i], __ATOMIC_ACQUIRE);
		if (p == NULL)
			continue;
		write_slice(i, p);
		write_samples(p);
	}
	write_images(final);
	fflush(file);
}

static void *
writer(UNUSED void *arg)
{
	pthread_setname_np("uvm-prof:write");
	while (uvm_prof_on) {
		struct timespec ts = { 0, (long)(slice_ns - now_ns() % slice_ns) };
		nanosleep(&ts, NULL);
		pthread_mutex_lock(&file_mtx);
		if (file != NULL)
			write_pass(0);
		pthread_mutex_unlock(&file_mtx);
	}
	return NULL;
}

void
uvm_prof_stop(void)
{
	struct end e;
	int i;

	pthread_mutex_lock(&file_mtx);
	if (file != NULL) {
		write_pass(1);
		e = (struct end){ now_ns(), atomic_load(&tick), atomic_load(&kicks), 0 };
		for (i = 0; i < VM_MAXCPU; i++)
			if (vcpus[i] != NULL)
				e.dropped += atomic_load(&vcpus[i]->dropped);
		write_rec(REC_END, &e, sizeof(e), NULL, 0);
		fclose(file);
		file = NULL;
		uvm_prof_on = 0;
	}
	pthread_mutex_unlock(&file_mtx);
}

void
uvm_prof_init(void)
{
	const char *path = getenv("UVM_VMM_PROF"), *us = getenv("UVM_VMM_PROF_US");
	const char *slice = getenv("UVM_VMM_PROF_SLICE_MS");

	if (slice != NULL && atoi(slice) > 0 && atoi(slice) < 1000)
		slice_ns = (uint64_t) atoi(slice) * 1000000;
	struct file_header h = { .magic = "UVMPROF1", .size = sizeof(h), .version = 1 };
	size_t len = sizeof(h.tsc_hz);
	struct timespec wall;
	pthread_t thr;

	if (path == NULL || *path == '\0')
		return;
	h.interval_us = us ? (uint32_t)strtoul(us, NULL, 10) : 1000;
	if (h.interval_us < 50)
		h.interval_us = h.interval_us ? 50 : 1000;
	h.slice_ms = slice_ns / 1000000;
	interval_ns = h.interval_us * 1000ull;
	if ((file = fopen(path, "wb")) == NULL) {
		fprintf(stderr, "uvm-prof: %s: %s\r\n", path, strerror(errno));
		return;
	}
	sysctlbyname("machdep.tsc.frequency", &h.tsc_hz, &len, NULL, 0);
	clock_gettime(CLOCK_REALTIME, &wall);
	start_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	h.host_tsc = __builtin_ia32_rdtsc();
	h.epoch_ns = (uint64_t)wall.tv_sec * 1000000000ull + (uint64_t)wall.tv_nsec;
	fwrite(&h, sizeof(h), 1, file);
	fflush(file);
	uvm_prof_on = 1;
	atexit(uvm_prof_stop);
	if (pthread_create(&thr, NULL, sampler, NULL) != 0 || pthread_create(&thr, NULL, writer, NULL) != 0)
		xhyve_abort("uvm-prof: can't start its threads\n");
	fprintf(stderr, "uvm-prof: sampling every %u us into %s\r\n", h.interval_us, path);
}
