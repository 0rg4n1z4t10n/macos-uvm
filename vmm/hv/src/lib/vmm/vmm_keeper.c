#ifndef __linux__
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <servers/bootstrap.h>
#include <xhyve/vmm/vmm_keeper.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static mach_port_t had[KEEPER_MOST];
static unsigned nhad;

static void
ask(void)
{
	static mach_port_t keeper, reply;
	static bool over;
	static unsigned given;
	struct {
		struct keeper_answer answer;
		mach_msg_trailer_t trailer;
	} m = { 0 };
	kern_return_t kr = KERN_SUCCESS;

	if (nhad != 0 || over)
		return;
	if (keeper == MACH_PORT_NULL) {
		kr = bootstrap_look_up(bootstrap_port, KEEPER_NAME, &keeper);
		if (kr == KERN_SUCCESS)
			kr = mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &reply);
	}
	if (kr == KERN_SUCCESS) {
		m.answer.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE);
		m.answer.header.msgh_size = sizeof(mach_msg_header_t);
		m.answer.header.msgh_remote_port = keeper;
		m.answer.header.msgh_local_port = reply;
		m.answer.header.msgh_id = KEEPER_ASK;
		kr = mach_msg(&m.answer.header, MACH_SEND_MSG | MACH_RCV_MSG | MACH_SEND_TIMEOUT | MACH_RCV_TIMEOUT, sizeof(mach_msg_header_t), sizeof(m), reply, 1000,
		    MACH_PORT_NULL);
	}
	if (kr == KERN_SUCCESS && (m.answer.header.msgh_bits & MACH_MSGH_BITS_COMPLEX) != 0 && m.answer.body.msgh_descriptor_count <= KEEPER_MOST &&
	    m.answer.header.msgh_size == KEEPER_ANSWER(m.answer.body.msgh_descriptor_count))
		for (unsigned i = m.answer.body.msgh_descriptor_count; i-- > 0;)
			if (m.answer.block[i].type == MACH_MSG_PORT_DESCRIPTOR && m.answer.block[i].name != MACH_PORT_NULL)
				had[nhad++] = m.answer.block[i].name;
	given += nhad;
	if (nhad == 0) {
		over = true;
		fprintf(stderr, "uvm-vmm: %s uvm-mem after %u MB (0x%x), plain memory from here on\n", given != 0 ? "no more memory from" : "no memory from",
		    given * (unsigned)(KEEPER_BLOCK >> 20), (unsigned)kr);
	}
}

bool
vmm_keeper_there(void)
{
	bool there;

	pthread_mutex_lock(&lock);
	ask();
	there = nhad != 0;
	pthread_mutex_unlock(&lock);
	return there;
}

mach_port_t
vmm_keeper_block(void)
{
	mach_port_t block = MACH_PORT_NULL;

	pthread_mutex_lock(&lock);
	ask();
	if (nhad != 0)
		block = had[--nhad];
	pthread_mutex_unlock(&lock);
	return block;
}
#endif
