#include "tk.h"

#define VEC_WAKE (VEC_IPI + 1)

static uint8_t stacks[MAX_CPUS][16384] __attribute__((aligned(16)));
static volatile unsigned starting;
static struct work {
	void (*volatile fn)(void *);
	void *arg;
	volatile uint32_t done;
} __attribute__((aligned(64))) work[MAX_CPUS];
volatile uint32_t cpus_online = 1;
static bool cpu_up[MAX_CPUS] = { true };

void ap_main(void)
{
	unsigned cpu = starting;
	load_cpu_tables(cpu);
	if (option("look", NULL, 0))
		look_cpu(cpu);
	lapic_enable();
	lapic_write(0x350, 0x10700);
	__atomic_add_fetch(&cpus_online, 1, __ATOMIC_SEQ_CST);
	for (;;) {
		cli();
		void (*fn)(void *) = work[cpu].fn;
		if (!fn) {
			asm volatile("sti; hlt");
			continue;
		}
		sti();
		fn(work[cpu].arg);
		work[cpu].fn = NULL;
		__atomic_add_fetch(&work[cpu].done, 1, __ATOMIC_SEQ_CST);
	}
}

static bool cpu_start(unsigned cpu, unsigned sipis)
{
	uint32_t online = cpus_online, id = platform.cpu_apic_id[cpu];
	starting = cpu;
	ap_stack = (uintptr_t)stacks[cpu] + sizeof(stacks[cpu]);
	memcpy((void *)0x8000, trampoline, (size_t)(trampoline_end - trampoline));
	lapic_ipi(id, 0xc500);
	delay_us(200);
	lapic_ipi(id, 0x8500);
	delay_us(10000);
	for (unsigned i = 0; i < sipis && cpus_online == online; i++) {
		lapic_ipi(id, 0x608);
		if (i + 1 < sipis)
			delay_us(200);
	}
	return cpu_up[cpu] = WAIT_FOR(cpus_online == online + 1, 2000);
}

void cpu_run(unsigned cpu, void (*fn)(void *), void *arg)
{
	work[cpu].arg = arg;
	work[cpu].fn = fn;
	lapic_ipi(platform.cpu_apic_id[cpu], VEC_WAKE);
}

bool cpu_wait(unsigned cpu, unsigned ms) { return WAIT_FOR(!work[cpu].fn, ms); }

#define NEED_CPUS							\
	SKIP_IF(platform.cpus < 2, "one CPU");				\
	for (unsigned c_ = 1; c_ < platform.cpus; c_++)			\
		REQUIRE(cpu_up[c_] && cpu_wait(c_, 100), "cpu %u is not available", c_)

CHECK(500, smp_start, "smp-start")
{
	SKIP_IF(platform.cpus < 2, "one CPU");
	for (unsigned cpu = 1; cpu < platform.cpus; cpu++) {
		uint64_t t0 = now_ns();
		REQUIRE(cpu_start(cpu, 2), "cpu %u (apic %u) did not start", cpu, platform.cpu_apic_id[cpu]);
		note("last one took %lu us", (now_ns() - t0) / 1000);
	}
	return cpus_online == platform.cpus;
}

struct identity { uint32_t lapic, cpuid; uint64_t base, efer, cr0; };
static void identify(void *arg)
{
	struct identity *i = arg;
	uint32_t r[4];
	cpuid(1, 0, r);
	i->lapic = lapic_read(0x20) >> 24;
	i->cpuid = r[1] >> 24;
	i->base = rdmsr(0x1b);
	i->efer = rdmsr(0xc0000080);
	i->cr0 = read_cr0();
}

CHECK(501, smp_identity, "smp-identity")
{
	NEED_CPUS;
	static struct identity seen[MAX_CPUS];
	for (unsigned c = 1; c < platform.cpus; c++)
		cpu_run(c, identify, &seen[c]);
	for (unsigned c = 1; c < platform.cpus; c++) {
		REQUIRE(cpu_wait(c, 1000), "cpu %u does not answer", c);
		struct identity *i = &seen[c];
		REQUIRE(i->lapic == platform.cpu_apic_id[c] && i->cpuid == i->lapic && !(i->base & 0x100),
		    "cpu %u: lapic %u cpuid %u base %lx", c, i->lapic, i->cpuid, i->base);
	}
	return OK;
}

CHECK(502, smp_restart, "smp-init-again")
{
	NEED_CPUS;
	for (int i = 0; i < 10; i++) {
		uint32_t online = cpus_online;
		cpus_online = online - 1;
		cpu_up[1] = false;
		REQUIRE(cpu_start(1, 1 + i % 2), "restart %d of cpu 1 with %d SIPI", i, 1 + i % 2);
		REQUIRE(cpus_online == online, "online %u", cpus_online);
	}
	return OK;
}

CHECK(503, smp_tsc, "smp-tsc-sync")
{
	NEED_CPUS;
	extern void tsc_exchange(void *);
	static volatile uint64_t box;
	box = 0;
	uint64_t trip = 0, behind = 0, ahead = 0;
	unsigned answers = 0;
	cpu_run(1, tsc_exchange, (void *)&box);
	for (; answers < 500; answers++) {
		uint64_t mine = rdtsc() | 1, got;
		box = mine;
		if (!WAIT_FOR(!((got = box) & 1), 2000))
			break;
		uint64_t back = rdtsc();
		if (got < mine && mine - got > behind)
			behind = mine - got;
		if (got > back && got - back > ahead)
			ahead = got - back;
		if (back - mine > trip)
			trip = back - mine;
	}
	box = 1ull << 63 | 1;
	REQUIRE(cpu_wait(1, 1000) && answers == 500, "answer %u is missing", answers);
	note("cpu 1 up to %lu cycles behind, %lu ahead; slowest round trip %lu", behind, ahead, trip);
	return behind < tsc_khz / 1000 && ahead < tsc_khz / 1000;
}

void tsc_exchange(void *arg)
{
	volatile uint64_t *box = arg;
	uint64_t end = now_ns() + 20000 * NS_PER_MS;
	while (now_ns() < end) {
		uint64_t v = *box;
		if (v == (1ull << 63 | 1))
			return;
		if (v & 1)
			*box = (rdtsc() + 1) & ~1ull;
		asm volatile("pause");
	}
}

static uint32_t total(unsigned vector)
{
	uint32_t n = 0;
	for (unsigned c = 0; c < MAX_CPUS; c++)
		n += irqs[c][vector];
	return n;
}

CHECK(504, smp_ipi, "smp-ipi-to-each")
{
	NEED_CPUS;
	uint64_t t0 = now_ns();
	for (uint32_t i = 0; i < 1000; i++) {
		unsigned c = 1 + i % (platform.cpus - 1);
		uint32_t before = irqs[c][VEC_IPI];
		lapic_ipi(platform.cpu_apic_id[c], VEC_IPI);
		REQUIRE(WAIT_FOR(irqs[c][VEC_IPI] == before + 1, 1000), "number %u to cpu %u lost", i, c);
	}
	note("1000 to halted CPUs, %lu ns each", (now_ns() - t0) / 1000);
	return OK;
}

CHECK(505, smp_broadcast, "smp-ipi-broadcast")
{
	NEED_CPUS;
	uint32_t before = total(VEC_IPI), self = irqs[0][VEC_IPI];
	for (uint32_t i = 1; i <= 100; i++) {
		lapic_ipi(0, 0xc0000 | VEC_IPI);
		REQUIRE(WAIT_FOR(total(VEC_IPI) - before == i * (platform.cpus - 1), 1000),
		    "all but self: %u of %u", total(VEC_IPI) - before, i * (platform.cpus - 1));
	}
	REQUIRE(irqs[0][VEC_IPI] == self, "sender got its own");
	before = total(VEC_IPI);
	for (uint32_t i = 1; i <= 100; i++) {
		lapic_ipi(0, 0x80000 | VEC_IPI);
		REQUIRE(WAIT_FOR(total(VEC_IPI) - before == i * platform.cpus, 1000),
		    "all: %u of %u", total(VEC_IPI) - before, i * platform.cpus);
	}
	return irqs[0][VEC_IPI] == self + 100;
}

CHECK(506, smp_logical, "smp-ipi-logical")
{
	NEED_CPUS;
	SKIP_IF(platform.cpus > 8, "flat mode reaches 8 CPUs");
	uint32_t before[MAX_CPUS];
	uint32_t mask = (1u << platform.cpus) - 2;
	for (unsigned c = 0; c < platform.cpus; c++)
		before[c] = irqs[c][VEC_IPI];
	lapic_ipi(mask, 0x800 | VEC_IPI);
	for (unsigned c = 1; c < platform.cpus; c++)
		REQUIRE(WAIT_FOR(irqs[c][VEC_IPI] == before[c] + 1, 1000), "cpu %u missed it", c);
	uint32_t all = total(VEC_IPI);
	lapic_ipi(mask, 0x900 | VEC_IPI);
	bool one = WAIT_FOR(total(VEC_IPI) == all + 1, 1000);
	delay_us(1000);
	note("mask %x, lowest priority reached %u", mask, total(VEC_IPI) - all);
	return one && total(VEC_IPI) == all + 1 && irqs[0][VEC_IPI] == before[0];
}

static struct { volatile uint32_t lock, ready; uint64_t count; } spin;

static void contend(void *arg)
{
	uint32_t rounds = (uint32_t)(uintptr_t)arg;
	__atomic_add_fetch(&spin.ready, 1, __ATOMIC_SEQ_CST);
	while (spin.ready < platform.cpus)
		asm volatile("pause");
	for (uint32_t i = 0; i < rounds; i++) {
		while (__atomic_exchange_n(&spin.lock, 1, __ATOMIC_ACQUIRE))
			while (spin.lock)
				asm volatile("pause");
		spin.count++;
		__atomic_store_n(&spin.lock, 0, __ATOMIC_RELEASE);
	}
}

CHECK(507, smp_lock, "smp-spinlock")
{
	NEED_CPUS;
	const uint32_t rounds = 20000;
	spin.lock = spin.ready = 0;
	spin.count = 0;
	uint64_t t0 = now_ns();
	for (unsigned c = 1; c < platform.cpus; c++)
		cpu_run(c, contend, (void *)(uintptr_t)rounds);
	contend((void *)(uintptr_t)rounds);
	for (unsigned c = 1; c < platform.cpus; c++)
		REQUIRE(cpu_wait(c, 20000), "cpu %u never finished", c);
	note("%lu of %u additions, %lu us", spin.count, rounds * platform.cpus, (now_ns() - t0) / 1000);
	return spin.count == (uint64_t)rounds * platform.cpus;
}

static volatile uint32_t ball;
static void return_ball(void *arg)
{
	uint32_t rounds = (uint32_t)(uintptr_t)arg;
	uint64_t end = now_ns() + 20000 * NS_PER_MS;
	for (uint32_t i = 0; i < rounds && now_ns() < end; i++) {
		while (ball != 2 * i + 1 && now_ns() < end)
			asm volatile("pause");
		ball = 2 * i + 2;
	}
}

CHECK(508, smp_pingpong, "smp-ping-pong")
{
	NEED_CPUS;
	const uint32_t rounds = 1000;
	ball = 0;
	uint64_t t0 = now_ns();
	cpu_run(1, return_ball, (void *)(uintptr_t)rounds);
	for (uint32_t i = 0; i < rounds; i++) {
		ball = 2 * i + 1;
		REQUIRE(WAIT_FOR(ball == 2 * i + 2, 5000), "round %u: %u", i, ball);
	}
	note("%lu ns a round", (now_ns() - t0) / rounds);
	return cpu_wait(1, 5000);
}

static volatile uint32_t nmis[MAX_CPUS];
static void on_nmi(struct frame *f) { (void)f; nmis[this_cpu()]++; }
static volatile bool deaf_ready, deaf_stop;
static void deaf(void *arg)
{
	(void)arg;
	uint64_t end = now_ns() + 3000 * NS_PER_MS;
	cli();
	deaf_ready = true;
	while (!deaf_stop && now_ns() < end)
		asm volatile("pause");
	sti();
}

CHECK(509, smp_nmi, "smp-nmi-ipi")
{
	NEED_CPUS;
	irq_hook[2] = on_nmi;
	for (unsigned c = 1; c < platform.cpus; c++) {
		nmis[c] = 0;
		lapic_ipi(platform.cpu_apic_id[c], 0x400);
		REQUIRE(WAIT_FOR(nmis[c] == 1, 1000), "cpu %u, halted: %u", c, nmis[c]);
		deaf_ready = deaf_stop = false;
		cpu_run(c, deaf, NULL);
		REQUIRE(WAIT_FOR(deaf_ready, 1000), "cpu %u not running", c);
		uint32_t irq = irqs[c][VEC_IPI];
		lapic_ipi(platform.cpu_apic_id[c], VEC_IPI);
		lapic_ipi(platform.cpu_apic_id[c], 0x400);
		bool got = WAIT_FOR(nmis[c] == 2, 1000);
		bool held = irqs[c][VEC_IPI] == irq;
		deaf_stop = true;
		REQUIRE(got && held, "cpu %u, interrupts off: nmis %u, interrupt %s", c, nmis[c], held ? "held" : "came");
		REQUIRE(cpu_wait(c, 1000) && WAIT_FOR(irqs[c][VEC_IPI] == irq + 1, 1000), "cpu %u lost the interrupt", c);
	}
	irq_hook[2] = NULL;
	return OK;
}

static void ap_timer(void *arg)
{
	uint32_t *got = arg;
	unsigned cpu = this_cpu();
	uint32_t before = irqs[cpu][VEC_TIMER];
	timer_start(VEC_TIMER, true, 200000);
	uint64_t end = now_ns() + 2000 * NS_PER_MS;
	while (irqs[cpu][VEC_TIMER] - before < 50 && now_ns() < end)
		asm volatile("sti; hlt");
	timer_stop();
	*got = irqs[cpu][VEC_TIMER] - before;
}

CHECK(510, smp_timers, "smp-timers")
{
	NEED_CPUS;
	static uint32_t got[MAX_CPUS];
	for (unsigned c = 1; c < platform.cpus; c++)
		cpu_run(c, ap_timer, &got[c]);
	guard_start();
	ap_timer(&got[0]);
	guard_stop();
	for (unsigned c = 0; c < platform.cpus; c++) {
		REQUIRE(!c || cpu_wait(c, 3000), "cpu %u never finished", c);
		REQUIRE(got[c] >= 50, "cpu %u: %u ticks", c, got[c]);
	}
	return OK;
}

CHECK(511, smp_ioapic, "smp-ioapic-target")
{
	NEED_CPUS;
	unsigned vector = VEC_IOAPIC + 3, pin = platform.irq_gsi[0];
	pit_set(2, 2386);
	for (unsigned c = 1; c < platform.cpus; c++) {
		uint32_t before = irqs[c][vector], mine = irqs[0][vector];
		ioapic_route(pin, vector, platform.cpu_apic_id[c], false, false);
		bool ok = WAIT_FOR(irqs[c][vector] - before >= 10, 1000);
		ioapic_mask(pin);
		REQUIRE(ok && irqs[0][vector] == mine, "cpu %u: %u ticks, cpu 0: %u", c,
		    irqs[c][vector] - before, irqs[0][vector] - mine);
	}
	pit_stop();
	return OK;
}

static uint64_t shoot_table[512] __attribute__((aligned(4096)));
static uint64_t shoot_dir[512] __attribute__((aligned(4096)));
static uint64_t page_a[512] __attribute__((aligned(4096))), page_b[512] __attribute__((aligned(4096)));
#define SHOOT_VA (6ull << 30)
static volatile uint32_t flushed;
static void on_shoot(struct frame *f)
{
	(void)f;
	invlpg(SHOOT_VA);
	__atomic_add_fetch(&flushed, 1, __ATOMIC_SEQ_CST);
}
static volatile uint64_t shoot_expect, shoot_wrong;
static volatile bool shoot_stop;
static void shoot_reader(void *arg)
{
	(void)arg;
	uint64_t end = now_ns() + 20000 * NS_PER_MS;
	while (!shoot_stop && now_ns() < end) {
		uint64_t e = shoot_expect, v = read64(SHOOT_VA);
		if (e && e == shoot_expect && v != e)
			shoot_wrong++;
	}
}

CHECK(512, smp_shootdown, "smp-tlb-shootdown")
{
	NEED_CPUS;
	page_a[0] = 0xa;
	page_b[0] = 0xb;
	shoot_table[0] = (uintptr_t)page_a | 3;
	shoot_dir[0] = (uintptr_t)shoot_table | 3;
	uint64_t saved = pdpt[6];
	pdpt[6] = (uintptr_t)shoot_dir | 3;
	irq_hook[VEC_IPI + 2] = on_shoot;
	shoot_expect = 0;
	shoot_wrong = 0;
	shoot_stop = false;
	for (unsigned c = 1; c < platform.cpus; c++)
		cpu_run(c, shoot_reader, NULL);
	bool all = true;
	for (int i = 0; i < 500 && all; i++) {
		shoot_expect = 0;
		shoot_table[0] = (uintptr_t)(i & 1 ? page_a : page_b) | 3;
		flushed = 0;
		lapic_ipi(0, 0xc0000 | (VEC_IPI + 2));
		all = WAIT_FOR(flushed == platform.cpus - 1, 1000);
		shoot_expect = i & 1 ? 0xa : 0xb;
	}
	shoot_stop = true;
	for (unsigned c = 1; c < platform.cpus; c++)
		REQUIRE(cpu_wait(c, 2000), "cpu %u never finished", c);
	irq_hook[VEC_IPI + 2] = NULL;
	pdpt[6] = saved;
	write_cr3(read_cr3());
	note("%lu stale reads", shoot_wrong);
	return all && !shoot_wrong;
}
