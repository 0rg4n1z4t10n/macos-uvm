#include "net_host.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#define MAX_FRAME 1518

int net_write_fails, net_read_fails, net_once;
static int arrived;
int print_mac;
char *guest_uuid_str;
const char *vmname = "test";
static int host_fd = -1, dev_fd = -1;

static void
connect_host(void)
{
	int s[2];

	CHECK(socketpair(AF_UNIX, SOCK_DGRAM, 0, s) == 0);
	fcntl(s[0], F_SETFL, O_NONBLOCK);
	fcntl(s[1], F_SETFL, O_NONBLOCK);
	host_fd = s[0];
	dev_fd = s[1];
}

void
net_send(const void *frame, size_t len)
{
	while (write(host_fd, frame, len) < 0)
		CHECK(errno == EAGAIN && usleep(50) == 0);
	__atomic_fetch_add(&arrived, 1, __ATOMIC_SEQ_CST);
}

ssize_t net_recv(void *buf, size_t len) { return (read(host_fd, buf, len)); }

bool
net_taken(void)
{
	int n = 1;

	for (int i = 0; i < 20000 && n != 0; i++) {
		CHECK(ioctl(dev_fd, FIONREAD, &n) == 0);
		usleep(50);
	}
	return (n == 0);
}

#ifdef NET_VMNET
#include <Block.h>
#include <dispatch/dispatch.h>
#include <vmnet/vmnet.h>

extern const void *test_pci_de_vnet_vmnet;
static void (^callback)(interface_event_t, xpc_object_t);

/* The device starts its interface on a thread of its own. */
struct vm_dev *
net_add_device(void)
{
	struct vm_dev *dev = vm_add_device(test_pci_de_vnet_vmnet, "x,mac=02:00:00:00:00:01");

	while (__atomic_load_n((void **)&callback, __ATOMIC_ACQUIRE) == NULL)
		usleep(50);
	return (dev);
}

const char *xpc_dictionary_get_string(xpc_object_t d, const char *key) { (void)d, (void)key; return ("02:00:00:00:00:01"); }
uint64_t xpc_dictionary_get_uint64(xpc_object_t d, const char *key) { (void)d; return (strcmp(key, "mtu") == 0 ? 1500 : MAX_FRAME); }

interface_ref
vmnet_start_interface(xpc_object_t desc, const char *q, void (^done)(vmnet_return_t, xpc_object_t))
{
	(void)q;
	connect_host();
	done(VMNET_SUCCESS, desc);
	return ((interface_ref)&host_fd);
}

static void *
events(void *arg)
{
	struct pollfd p = { .fd = dev_fd, .events = POLLIN };

	(void)arg;
	for (int told = 0;;)
		if (__atomic_load_n(&net_once, __ATOMIC_SEQ_CST) && told == __atomic_load_n(&arrived, __ATOMIC_SEQ_CST))
			usleep(20);
		else if (poll(&p, 1, 1) == 1) {
			told = __atomic_load_n(&arrived, __ATOMIC_SEQ_CST);
			callback(VMNET_INTERFACE_PACKETS_AVAILABLE, NULL);
		}
	return (NULL);
}

vmnet_return_t
vmnet_interface_set_event_callback(interface_ref i, interface_event_t e, const char *q, void (^cb)(interface_event_t, xpc_object_t))
{
	pthread_t t;

	(void)i, (void)e, (void)q;
	if (cb == NULL)
		return (VMNET_SUCCESS);
	__atomic_store_n((void **)&callback, (void *)Block_copy(cb), __ATOMIC_RELEASE);
	pthread_create(&t, NULL, events, NULL);
	return (VMNET_SUCCESS);
}

static void *
run_block(void *arg)
{
	void (^block)(void) = arg;

	block();
	Block_release(block);
	return (NULL);
}

void
dispatch_async(dispatch_queue_t q, void (^block)(void))
{
	pthread_t t;

	(void)q;
	CHECK(pthread_create(&t, NULL, run_block, (void *)Block_copy(block)) == 0);
	pthread_detach(t);
}

vmnet_return_t
vmnet_stop_interface(interface_ref i, const char *q, void (^done)(vmnet_return_t))
{
	(void)i, (void)q;
	done(VMNET_SUCCESS);
	return (VMNET_SUCCESS);
}

vmnet_return_t
vmnet_read(interface_ref i, struct vmpktdesc *p, int *count)
{
	ssize_t n;

	(void)i;
	if (__atomic_load_n(&net_read_fails, __ATOMIC_SEQ_CST))
		return (VMNET_FAILURE);
	n = readv(dev_fd, p->vm_pkt_iov, (int)p->vm_pkt_iovcnt);
	/* Nothing in vmnet's documentation promises an errno. */
	errno = 0;
	*count = n >= 0;
	if (n >= 0)
		p->vm_pkt_size = (size_t)n;
	return (VMNET_SUCCESS);
}

vmnet_return_t
vmnet_write(interface_ref i, struct vmpktdesc *p, int *count)
{
	(void)i;
	if (__atomic_load_n(&net_write_fails, __ATOMIC_SEQ_CST))
		return (VMNET_BUFFER_EXHAUSTED);
	if (p->vm_pkt_size > MAX_FRAME)
		return (VMNET_PACKET_TOO_BIG);
	*count = writev(dev_fd, p->vm_pkt_iov, (int)p->vm_pkt_iovcnt) >= 0;
	return (VMNET_SUCCESS);
}
#else
extern const void *test_pci_de_vnet_tap;
struct vm_dev *net_add_device(void) { return (vm_add_device(test_pci_de_vnet_tap, "tap0")); }

int
net_tap_open(const char *path)
{
	(void)path;
	connect_host();
	return (dev_fd);
}
#endif
