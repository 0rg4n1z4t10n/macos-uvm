/*
 * uvm-no-sound: stands in for Apple's sound server in a VM that has no sound. Programs that make a sound ask for that server before their first window, and wait: for
 * Apple's, which itself sleeps until a sound device comes, or, if there is none, a second each for five tries. This one gives them the port they ask for and answers all
 * that follows with an error, so they go on without sound. launchd starts it by the server's two names.
 */
#include <mach/mach.h>
#include <string.h>

kern_return_t bootstrap_check_in(mach_port_t, const char *, mach_port_t *);
extern mach_port_t bootstrap_port;

enum { FIND_SUB_SERVER = 42000 };

int
main(void)
{
	static const char *const name[] = { "com.apple.audio.coreaudiod", "com.apple.audio.audiohald" };
	static union { mach_msg_header_t header; char room[65536]; } request;
	mach_port_t all, own;

	if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_PORT_SET, &all) || mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &own))
		return (1);
	mach_port_move_member(mach_task_self(), own, all);
	for (int i = 0; i < 2; i++) {
		mach_port_t port;
		if (!bootstrap_check_in(bootstrap_port, name[i], &port))
			mach_port_move_member(mach_task_self(), port, all);
	}
	while (!mach_msg(&request.header, MACH_RCV_MSG, 0, sizeof(request), all, 0, 0)) {
		struct { mach_msg_header_t header; mach_msg_body_t body; mach_msg_port_descriptor_t port; } found = { .body = { 1 }, .port = { .name = own, .disposition = MACH_MSG_TYPE_MAKE_SEND, .type = MACH_MSG_PORT_DESCRIPTOR } };
		struct { mach_msg_header_t header; NDR_record_t ndr; kern_return_t result; } refused = { .ndr = NDR_record, .result = KERN_FAILURE };
		const mach_msg_header_t from = request.header;
		const int finds = from.msgh_id == FIND_SUB_SERVER;
		mach_msg_header_t *answer = finds ? &found.header : &refused.header;

		if (from.msgh_remote_port) {
			answer->msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(from.msgh_bits), 0) | (finds ? MACH_MSGH_BITS_COMPLEX : 0);
			answer->msgh_size = finds ? sizeof(found) : sizeof(refused);
			answer->msgh_remote_port = from.msgh_remote_port;
			answer->msgh_id = from.msgh_id + 100;
			if (mach_msg(answer, MACH_SEND_MSG | MACH_SEND_TIMEOUT, answer->msgh_size, 0, 0, 1000, 0))
				mach_msg_destroy(answer);
			request.header.msgh_remote_port = 0;
		}
		mach_msg_destroy(&request.header);
	}
	return (1);
}
