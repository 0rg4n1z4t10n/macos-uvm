/*
 * A guest that reads and writes any port and any address of the PCI hole:
 * configuration space both ways, BARs moved anywhere, the serial ports, the
 * keyboard controller, SMC, fwctl, ACPI registers and the framebuffer.
 */
#include "../board.h"
#include "../check.h"
#include "fuzz.h"
#include <xhyve/fwctl.h>

static const int slots[] = { 0, 4, 5, 6, 7, 8, 31 };

static const uint32_t bars[] = { 0xc0000000, 0xc2000000, 0xc0001000, 0xc8000000, 0xe0000000, 0xfffff000, 0, 0x3f8 };

static uint32_t
hole(struct in *in)
{
	uint32_t gpa = bars[in8(in) & 7] + in32(in) % 0x1004000;

	return (gpa | LOWMEM);
}

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	static const char *const devices[] = { "0:0,hostbridge", "4,fbuf", "5,dummy", "6,dummy", "7,uart", "8,msix", "31,lpc", NULL };

	(void)argc, (void)argv;
	fuzz_quiet();
	board_init(devices);
	fwctl_init();
	return (0);
}

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	static const uint16_t ports[] = { 0x3f8, 0x2f8, 0x60, 0x64, 0x300, 0x304, 0x31e, 0x510, 0x511, 0x400, 0x402,
	    0x404, 0xb2, 0xcf8, 0xcfc, 0xcf9, 0x80, 0x2000, 0x2008, 0x2010 };
	struct in in_ = { data, data + size }, *in = &in_;
	uint32_t v;

	for (int s = 0; s < 7; s++) {
		cfg_put(slots[s], 4, 2, 7);
		for (int b = 0; b < 3; b++)
			cfg_put(slots[s], 0x10 + 4 * b, 4, b == 0 ? 0x2000 + (uint32_t)s * 32 : 0xc4000000u + (uint32_t)(s * 4 + b) * 0x100000);
	}
	for (int steps = 0; in_left(in) && steps < 1000; steps++) {
		uint8_t op = in8(in);
		int bytes = 1 << (op >> 6) % 3, slot = slots[(op >> 3) % 7];

		switch (op & 7) {
		case 0:
			(void)board_io(true, in16(in), bytes, &v);
			break;
		case 1: {
			int port = in16(in);

			v = in32(in);
			CHECK(board_io(false, port, bytes, &v));
			break;
		}
		case 2: {
			int port = ports[in8(in) % (sizeof(ports) / 2)] + (op >> 3 & 7);

			v = in8(in);
			CHECK(board_io(false, port, bytes, &v));
			CHECK(board_io(true, port, bytes, &v));
			break;
		}
		case 3:
			cfg_put(slot, in8(in) & ~(bytes - 1), bytes, in32(in));
			break;
		case 4:
			cfg_put(slot, 0x10 + 4 * (in8(in) % 6), 4, bars[in8(in) & 7] + (uint32_t)in8(in) * 4096);
			break;
		case 5:
			mem_put(0xe0000000u + ((uint64_t)slot << 15) + (in16(in) & 0xfff), 1 << (op >> 6), in32(in));
			break;
		case 6:
			v = hole(in);
			mem_put(v, 1 << (op >> 6), in64(in));
			break;
		case 7:
			(void)mem_get(hole(in), 1 << (op >> 6));
			break;
		}
	}
	return (0);
}
