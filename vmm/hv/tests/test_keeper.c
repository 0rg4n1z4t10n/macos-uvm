/* vmm/vmm_keeper.c: how long a VM waits for uvm-mem, and what it does with its answers. */
#include "check.h"
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include <mach/mach.h>
#undef __linux__
#define CLOCK_UPTIME_RAW 0
static uint64_t now;
#define clock_gettime_nsec_np(c) now
#include "../src/lib/vmm/vmm_keeper.c"

mach_port_t bootstrap_port;
static bool there = true;
static unsigned takes, blocks, asked;

int bootstrap_look_up(mach_port_t bp, const char *name, mach_port_t *service) { (void)bp; (void)name; *service = 7; return there ? 0 : 1102; }
int mach_port_allocate(int task, int right, mach_port_t *name) { (void)task; (void)right; *name = 8; return 0; }

kern_return_t
mach_msg(mach_msg_header_t *m, int option, mach_msg_size_t send, mach_msg_size_t receive, mach_port_t from, unsigned timeout, mach_port_t notify)
{
	struct keeper_answer *a = (struct keeper_answer *)m;
	unsigned n = blocks < KEEPER_MOST ? blocks : KEEPER_MOST;

	(void)option; (void)notify;
	CHECK(m->msgh_id == KEEPER_ASK && m->msgh_remote_port == 7 && send == sizeof(*m) && receive > sizeof(*a) && from == 8 && timeout > 0 && timeout <= 500);
	asked++;
	now += (takes < timeout ? takes : timeout) * 1000000ull;
	if (takes >= timeout)
		return MACH_RCV_TIMED_OUT;
	memset(a, 0, sizeof(*a));
	a->header.msgh_bits = n != 0 ? MACH_MSGH_BITS_COMPLEX : 0;
	a->header.msgh_size = n != 0 ? KEEPER_ANSWER(n) : sizeof(*m);
	a->body.msgh_descriptor_count = n;
	for (unsigned i = 0; i < n; i++)
		a->block[i].name = (int)(1000 + blocks--);
	return 0;
}

static unsigned
take_all(void)
{
	unsigned n = 0;

	while (vmm_keeper_block() != MACH_PORT_NULL)
		n++;
	CHECK(vmm_keeper_block() == MACH_PORT_NULL && !vmm_keeper_there());
	return n;
}

/* Each case in a process of its own: a VM asks one uvm-mem for all its life. */
static void
scenario(int which)
{
	switch (which) {
	case 0:	/* quick answers don't add up */
		blocks = 32 * 100 + 5, takes = 20;
		CHECK(vmm_keeper_there() && take_all() == 32 * 100 + 5 && asked == 102);
		break;
	case 1:	/* never answers */
		blocks = 100, takes = 100000;
		CHECK(!vmm_keeper_there() && take_all() == 0 && asked == 1 && now == 500 * 1000000ull);
		break;
	case 2:	/* slow each time: what came is used, and the wait ends */
		blocks = 1000, takes = 200;
		CHECK(take_all() == 64 && asked == 3 && now == 500 * 1000000ull);
		break;
	case 3:	/* stops answering while the VM runs */
		blocks = 1000;
		for (int i = 0; i < 32; i++)
			CHECK(vmm_keeper_block() != MACH_PORT_NULL);
		takes = 100000;
		CHECK(take_all() == 0 && asked == 2 && now == 500 * 1000000ull);
		break;
	case 4:	/* isn't there */
		there = false;
		CHECK(!vmm_keeper_there() && take_all() == 0 && asked == 0);
		break;
	}
}

int
main(void)
{
	for (int i = 0; i < 5; i++) {
		int status;

		if (fork() == 0) {
			scenario(i);
			exit(0);
		}
		CHECK(wait(&status) > 0 && status == 0);
	}
	return 0;
}
