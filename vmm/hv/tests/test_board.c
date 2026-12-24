/*
 * I/O ports and PCI (inout.c, mem.c, pci_emul.c), with the devices that need
 * no more than that.
 */
#include "board.h"
#include "check.h"
#include <string.h>
#include <unistd.h>
#include <xhyve/fwctl.h>

#define MSIX 8		/* board.c's */
#define DUMMY 5		/* pci_emul.c's test device: BAR 0 ports, 1 and 2 memory */
#define BAR(n) (0x10 + 4 * (n))

/* Any port with any size: no real PC stops at one. */
static void
test_every_port(void)
{
	uint32_t v = 0;

	for (int port = 0; port < 0x10000; port++)
		for (int bytes = 1; bytes <= 4; bytes *= 2) {
			CHECK(board_io(true, port, bytes, &v));
			if (port != 0x64 && port != 0xcf9)	/* reset */
				CHECK(board_io(false, port, bytes, &v));
		}
}

/* BARs on top of each other and of other things, in any order. */
static void
test_bars(void)
{
	uint32_t a = cfg_get(DUMMY, BAR(1), 4) & ~15u, b = cfg_get(DUMMY + 1, BAR(1), 4) & ~15u;
	uint32_t io = cfg_get(DUMMY, BAR(0), 4) & ~3u;

	mem_put(a + 16, 4, 0xaaaa);
	mem_put(b + 16, 4, 0xbbbb);
	/* They swap places. */
	cfg_put(DUMMY, BAR(1), 4, b);
	CHECK(mem_get(b + 16, 4) == 0xbbbb);
	cfg_put(DUMMY + 1, BAR(1), 4, a);
	CHECK(mem_get(a + 16, 4) == 0xbbbb && mem_get(b + 16, 4) == 0xaaaa);
	/* Both in one place, and one of them goes. */
	cfg_put(DUMMY, BAR(1), 4, a);
	CHECK(mem_get(a + 16, 4) == 0xbbbb);
	cfg_put(DUMMY + 1, 4, 2, 0);
	CHECK(mem_get(a + 16, 4) == 0xaaaa);
	cfg_put(DUMMY + 1, 4, 2, 7);
	CHECK(mem_get(a + 16, 4) == 0xaaaa);
	cfg_put(DUMMY + 1, BAR(1), 4, b);
	CHECK(mem_get(a + 16, 4) == 0xaaaa && mem_get(b + 16, 4) == 0xbbbb);
	/* The sizing pattern, PCI's own window, and nowhere. */
	for (uint32_t at = 0; ; at = at == 0 ? 0xe0000000u : ~0u) {
		cfg_put(DUMMY, BAR(1), 4, at);
		CHECK((cfg_get(DUMMY, BAR(1), 4) & ~15u) == (at & ~0xfffu));
		CHECK(cfg_get(DUMMY, 0, 2) == 0x10dd);
		if (at == ~0u)
			break;
	}
	cfg_put(DUMMY, BAR(1), 4, a);
	CHECK(mem_get(a + 16, 4) == 0xaaaa);
	/* Ports: over the serial port, the end, and back. */
	out(io, 1, 0x5a);
	cfg_put(DUMMY, BAR(0), 4, 0x3f8);
	out(0x3f8 + 7, 1, 0x33);
	CHECK(in(0x3f8 + 7, 1) == 0x33);
	cfg_put(DUMMY, BAR(0), 4, 0xffffffff);
	CHECK(in(0xfff8, 1) == 0x5a);
	cfg_put(DUMMY, BAR(0), 4, io);
	CHECK(in(io, 1) == 0x5a);
	/* Half in a BAR, half behind it. */
	CHECK(in(io + 7, 2) == 0xffff);
	out(io + 6, 4, 0);
	CHECK(mem_get(a + 4092, 8) == ~0ull);
	mem_put(a + 4095, 2, 0);
}

/* The interrupt goes to where the capability says now, enabled or not. */
static void
test_msi(void)
{
	uint32_t io = cfg_get(DUMMY, BAR(0), 4) & ~3u;
	int cap = (int)cfg_get(DUMMY, 0x34, 1);

	CHECK(cfg_get(DUMMY, cap, 1) == 5);
	cfg_put(DUMMY, cap + 4, 4, 0xfee01000);
	cfg_put(DUMMY, cap + 12, 2, 0x51);
	board.msis = 0;
	out(io + 4, 4, 0);
	CHECK(board.msis == 0);
	cfg_put(DUMMY, cap + 2, 2, 1);
	out(io + 4, 4, 0);
	CHECK(board.msis == 1 && board.msi_addr == 0xfee01000 && board.msi_data == 0x51);
	/* The operating system moves it to another CPU. */
	cfg_put(DUMMY, cap + 4, 4, 0xfee02000);
	cfg_put(DUMMY, cap + 12, 2, 0x62);
	out(io + 4, 4, 0);
	CHECK(board.msis == 2 && board.msi_addr == 0xfee02000 && board.msi_data == 0x62);
	cfg_put(DUMMY, cap + 2, 2, 0);
	out(io + 4, 4, 0);
	CHECK(board.msis == 2);
}

/* An interrupt that comes while it is masked is sent when it no longer is. */
static void
test_msix(void)
{
	int cap = (int)cfg_get(MSIX, 0x34, 1);
	uint32_t io, table;

	while (cfg_get(MSIX, cap, 1) != 0x11)
		CHECK((cap = (int)cfg_get(MSIX, cap + 1, 1)) != 0);
	cfg_put(MSIX, 4, 2, 7);
	io = cfg_get(MSIX, BAR(0), 4) & ~3u;
	table = cfg_get(MSIX, BAR(1), 4) & ~15u;
	board.msis = 0;
	for (uint32_t i = 0; i < 3; i++) {
		mem_put(table + i * 16, 8, 0xfee00000);
		mem_put(table + i * 16 + 8, 4, 0x60 + i);
	}
	cfg_put(MSIX, cap + 2, 2, 0x8000);
	out(io, 4, 1);
	out(io, 4, 1);
	CHECK(board.msis == 0 && mem_get(table + 4096, 8) == 2);
	mem_put(table + 16 + 12, 4, 0);
	CHECK(board.msis == 1 && board.msi_data == 0x61 && mem_get(table + 4096, 4) == 0);
	out(io, 4, 1);
	CHECK(board.msis == 2);

	cfg_put(MSIX, cap + 2, 2, 0xc000);
	out(io, 4, 1);
	out(io, 4, 2);
	out(io, 4, 3);
	CHECK(board.msis == 2 && mem_get(table + 4096, 4) == 6);
	cfg_put(MSIX, cap + 2, 2, 0x8000);
	CHECK(board.msis == 3 && board.msi_data == 0x61 && mem_get(table + 4096, 4) == 4);
	mem_put(table + 32 + 12, 4, 0);
	CHECK(board.msis == 4 && board.msi_data == 0x62);
}

/* bhyve's channel for firmware: get a value by name, then ask nonsense. */
static uint32_t
fwctl_get(uint32_t size, const char *name)
{
	uint32_t w, len, v = 0;

	out(0x510, 4, size);
	out(0x510, 4, 3);
	out(0x510, 4, 1234);
	for (uint32_t i = 12; i < size; i += 4) {
		memcpy(&w, name + i - 12, 4);
		out(0x510, 4, w);
	}
	len = in(0x511, 4);
	CHECK(in(0x511, 4) == 3 && in(0x511, 4) == 1234);
	w = in(0x511, 4);
	CHECK((w == 0) == (len > 16));
	/* The value's length, in 8 bytes, and the value. */
	for (uint32_t i = 16; i < len; i += 4) {
		w = in(0x511, 4);
		if (i == 24)
			v = w;
	}
	return (v);
}

static void
test_fwctl(void)
{
	static const char name[128] = "hw.ncpu", other[128] = "nothing";

	fwctl_init();
	out(0x510, 2, 0);
	CHECK(in(0x511, 1) == 'B' && in(0x511, 1) == 'H' && in(0x511, 1) == 'Y' && in(0x511, 1) == 'V');
	CHECK(fwctl_get(12 + 8, name) == 4);
	out(0x510, 4, 3);
	for (uint32_t size = 12; size < 120; size++)
		(void)fwctl_get(size, other);
	CHECK(fwctl_get(12 + 7, name) == 4);
}

static void *
move_bars(void *arg)
{
	int slot = *(int *)arg;
	uint32_t base = 0xc8000000u;

	for (int i = 0; i < 20000; i++) {
		uint64_t cfg = 0xe0000000u + ((uint64_t)slot << 15);

		mem_put(cfg + BAR(1 + (i & 1)), 4, base + ((uint32_t)(i * 7) & 3) * 4096);
		if (i % 5 == 0)
			mem_put(cfg + 4, 2, (uint32_t)i & 7);
	}
	return (NULL);
}

static void
test_bars_from_two_cpus(void)
{
	int slots[2] = { DUMMY, DUMMY + 1 };
	pthread_t t[2];

	for (int i = 0; i < 2; i++)
		pthread_create(&t[i], NULL, move_bars, &slots[i]);
	for (int i = 0; i < 2; i++)
		pthread_join(t[i], NULL);
}

int
main(void)
{
	static const char *const slots[] = { "0:0,hostbridge", "4,fbuf", "5,dummy", "6,dummy", "7,uart", "8,msix", "31,lpc", NULL };

	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(60);
	board_init(slots);
	RUN(test_fwctl());
	RUN(test_msi());
	RUN(test_msix());
	RUN(test_bars());
	RUN(test_every_port());
	RUN(test_bars_from_two_cpus());
	return (0);
}
