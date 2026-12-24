#include <libproc.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/time.h>
#include <unistd.h>
#include <mach/mach_time.h>
#include <xhyve/support/misc.h>
#include <xhyve/inout.h>
#include <xhyve/uvm_time.h>

#define MARK_PORT	0xB1D4
#define VALUE_PORT	0xB1D8
#define NREASONS	70
#define NPORTS		65536
#define NMEM		1024
#define NTOP		6
#define RAM_SHIFT	24
#define RAM_KEY		(1ULL << 63)
#define PERIOD_US	250000

int uvm_timeline;

static mach_timebase_info_data_t timebase;
static uint64_t base_ticks;
static double base_ms;
static pthread_mutex_t print_mtx = PTHREAD_MUTEX_INITIALIZER;

/* Written by vCPU 0's thread only, read by whoever prints. */
static volatile uint64_t seg_ticks[UVM_NSEGMENTS], seg_since;
static volatile int seg_now = UVM_SEG_HOST;
static volatile uint32_t reasons[NREASONS], ports[NPORTS];
static volatile struct { uint64_t key; uint32_t count; } mem[NMEM];
static volatile uint32_t ram_faults, disk_reqs;
static volatile uint64_t disk_bytes, disk_ticks;

static uint64_t seg_prev[UVM_NSEGMENTS], disk_bytes_prev, disk_ticks_prev;
static uint32_t reasons_prev[NREASONS], ports_prev[NPORTS], mem_prev[NMEM];
static uint32_t ram_faults_prev, disk_reqs_prev;

static uint32_t mark_value;

static const char *const reason_names[NREASONS] = {
	[0] = "exc", [1] = "irq", [7] = "irqwin", [10] = "cpuid", [12] = "hlt",
	[18] = "vmcall", [28] = "cr", [30] = "io", [31] = "rdmsr", [32] = "wrmsr",
	[40] = "pause", [48] = "ept", [54] = "wbinvd", [55] = "xsetbv",
};

static double
ticks_to_ms(uint64_t ticks)
{
	return ((double) ticks * timebase.numer / timebase.denom / 1e6);
}

static double
now_ms(void)
{
	return (base_ms + ticks_to_ms(mach_absolute_time() - base_ticks));
}

void
uvm_time_init(void)
{
	const char *on = getenv("UVM_VMM_TIMELINE"), *t0 = getenv("UVM_T0");
	struct proc_bsdinfo info;
	struct timeval tv;
	double start = 0, now;

	if (on == NULL || *on == '\0' || strcmp(on, "0") == 0)
		return;
	mach_timebase_info(&timebase);
	gettimeofday(&tv, NULL);
	base_ticks = mach_absolute_time();
	now = (double) tv.tv_sec + tv.tv_usec / 1e6;
	if (t0 != NULL)
		start = strtod(t0, NULL);
	if (start <= 0 && proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info,
	    (int) sizeof(info)) == (int) sizeof(info))
		start = (double) info.pbi_start_tvsec + (double) info.pbi_start_tvusec / 1e6;
	if (start > 0 && start <= now)
		base_ms = (now - start) * 1e3;
	uvm_timeline = 1;
}

void
uvm_time_segment(enum uvm_segment seg)
{
	uint64_t now = mach_absolute_time();

	if (seg_since != 0)
		seg_ticks[seg_now] += now - seg_since;
	seg_since = now;
	seg_now = (int) seg;
}

void
uvm_time_exit(uint32_t reason)
{
	reasons[reason < NREASONS ? reason : NREASONS - 1]++;
}

void
uvm_time_io(uint16_t port)
{
	ports[port]++;
}

void
uvm_time_mem(uint64_t gpa, int ram)
{
	uint64_t key;
	uint32_t i, n;

	if (ram) {
		ram_faults++;
		key = (gpa >> RAM_SHIFT << RAM_SHIFT) | RAM_KEY;
	} else
		key = gpa & ~0xfffULL;
	i = (uint32_t) ((key * 0x9E3779B97F4A7C15ULL) >> 32) % NMEM;
	for (n = 0; n < NMEM; n++, i = (i + 1) % NMEM) {
		if (mem[i].count == 0)
			mem[i].key = key;
		if (mem[i].key == key) {
			mem[i].count++;
			return;
		}
	}
}

void
uvm_time_disk(uint64_t bytes, uint64_t ticks)
{
	disk_reqs++;
	disk_bytes += bytes;
	disk_ticks += ticks;
}

struct top { char kind; uint64_t key; uint32_t count; };

static void
top_add(struct top *top, char kind, uint64_t key, uint32_t count)
{
	int i;

	if (count <= top[NTOP - 1].count)
		return;
	for (i = NTOP - 1; i > 0 && top[i - 1].count < count; i--)
		top[i] = top[i - 1];
	top[i].kind = kind;
	top[i].key = key;
	top[i].count = count;
}

#define APPEND(...) do { \
	if (n < sizeof(line)) \
		n += (size_t) snprintf(line + n, sizeof(line) - n, __VA_ARGS__); \
} while (0)

/* Caller holds print_mtx. */
static void
print_stats(void)
{
	struct top top[NTOP];
	char line[1024];
	uint64_t seg[UVM_NSEGMENTS], since, now, v, key;
	uint32_t c, total = 0;
	size_t n = 0;
	int i, cur;

	for (i = 0; i < NREASONS; i++)
		total += reasons[i] - reasons_prev[i];
	if (total == 0)
		return;

	for (i = 0; i < UVM_NSEGMENTS; i++)
		seg[i] = seg_ticks[i];
	cur = seg_now;
	since = seg_since;
	now = mach_absolute_time();
	if (since != 0 && now > since)
		seg[cur] += now - since;

	APPEND("uvm-time: %.3f vcpu0", now_ms());
	for (i = 0; i < UVM_NSEGMENTS; i++) {
		static const char *const names[] = {"host", "guest", "idle"};
		v = seg[i] > seg_prev[i] ? seg[i] - seg_prev[i] : 0;
		seg_prev[i] += v;
		APPEND(" %s %.1f", names[i], ticks_to_ms(v));
	}
	APPEND(" ms; %u exits", total);
	for (i = 0; i < NREASONS; i++) {
		c = reasons[i];
		if (c == reasons_prev[i])
			continue;
		if (reason_names[i] != NULL)
			APPEND(" %s=%u", reason_names[i], c - reasons_prev[i]);
		else
			APPEND(" r%d=%u", i, c - reasons_prev[i]);
		reasons_prev[i] = c;
	}
	c = ram_faults;
	if (c != ram_faults_prev)
		APPEND(" (ept in ram=%u)", c - ram_faults_prev);
	ram_faults_prev = c;

	memset(top, 0, sizeof(top));
	for (i = 0; i < NPORTS; i++) {
		c = ports[i];
		if (c != ports_prev[i]) {
			top_add(top, 'i', (uint64_t) i, c - ports_prev[i]);
			ports_prev[i] = c;
		}
	}
	for (i = 0; i < NMEM; i++) {
		c = mem[i].count;
		if (c != mem_prev[i]) {
			key = mem[i].key;
			top_add(top, key & RAM_KEY ? 'r' : 'm', key & ~RAM_KEY, c - mem_prev[i]);
			mem_prev[i] = c;
		}
	}
	if (top[0].count != 0)
		APPEND("; top");
	for (i = 0; i < NTOP && top[i].count != 0; i++)
		APPEND(" %s %#llx=%u", top[i].kind == 'i' ? "io" : top[i].kind == 'r' ? "ram16M" : "mmio",
		    (unsigned long long) top[i].key, top[i].count);

	c = disk_reqs;
	if (c != disk_reqs_prev) {
		APPEND("; fast disk %u reqs %llu KB %.1f ms", c - disk_reqs_prev,
		    (unsigned long long) ((disk_bytes - disk_bytes_prev) >> 10),
		    ticks_to_ms(disk_ticks - disk_ticks_prev));
		disk_reqs_prev = c;
		disk_bytes_prev = disk_bytes;
		disk_ticks_prev = disk_ticks;
	}
	fprintf(stderr, "%s\n", line);
}

void
uvm_time_event(const char *fmt, ...)
{
	char text[256];
	double at = now_ms();
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(text, sizeof(text), fmt, ap);
	va_end(ap);
	pthread_mutex_lock(&print_mtx);
	fprintf(stderr, "uvm-time: %.3f %s\n", at, text);
	print_stats();
	pthread_mutex_unlock(&print_mtx);
}

static void *
stats_thread(UNUSED void *arg)
{
	pthread_setname_np("uvm-time");
	for (;;) {
		usleep(PERIOD_US);
		pthread_mutex_lock(&print_mtx);
		print_stats();
		pthread_mutex_unlock(&print_mtx);
	}
	return (NULL);
}

void
uvm_time_first_run(void)
{
	pthread_t t;

	uvm_time_event("first vCPU run");
	uvm_time_segment(UVM_SEG_HOST);
	if (pthread_create(&t, NULL, stats_thread, NULL) == 0)
		pthread_detach(t);
}

static int
mark_handler(UNUSED int vcpu, int in, int port, UNUSED int bytes, uint32_t *eax,
	UNUSED void *arg)
{
	char tag[5];
	int i;

	if (in) {
		*eax = 0xffffffff;
		return (0);
	}
	if (port >= VALUE_PORT) {
		mark_value = *eax;
		return (0);
	}
	if (!uvm_timeline)
		return (0);
	for (i = 0; i < 4; i++) {
		tag[i] = (char) (*eax >> (8 * i));
		if (tag[i] <= ' ' || tag[i] > '~')
			tag[i] = '.';
	}
	tag[4] = '\0';
	uvm_time_event("mark %s %#x", tag, mark_value);
	return (0);
}

void
uvm_time_ports(void)
{
	struct inout_port iop;

	memset(&iop, 0, sizeof(iop));
	iop.name = "uvm-time";
	iop.port = MARK_PORT;
	iop.size = VALUE_PORT + 4 - MARK_PORT;
	iop.flags = IOPORT_F_INOUT;
	iop.handler = mark_handler;
	if (register_inout(&iop) != 0)
		fprintf(stderr, "uvm-vmm: ports %#x to %#x are taken, no boot marks\n",
		    MARK_PORT, VALUE_PORT + 3);
}
