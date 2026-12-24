/*
 * I/O ports and PCI (inout.c, mem.c, pci_emul.c), with the devices that need
 * no more than that.
 */
#include "board.h"
#include "check.h"
#include <unistd.h>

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

int
main(void)
{
	static const char *const slots[] = { "0:0,hostbridge", "4,fbuf", "5,dummy", "6,dummy", "7,uart", "31,lpc", NULL };

	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(60);
	board_init(slots);
	RUN(test_every_port());
	return (0);
}
