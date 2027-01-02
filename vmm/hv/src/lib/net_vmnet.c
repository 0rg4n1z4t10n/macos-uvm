#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <uuid/uuid.h>
#include <vmnet/vmnet.h>
#include <xhyve/support/misc.h>
#include <xhyve/net_log.h>
#include <xhyve/net_vmnet.h>
#include <xhyve/xhyve.h>

struct net_vmnet {
	interface_ref iface;
	size_t max_frame;
	uint8_t scratch[65536];
};

#define VMNET_MAX 8
static interface_ref started[VMNET_MAX];
static int nstarted;
static pthread_mutex_t started_mtx = PTHREAD_MUTEX_INITIALIZER;

/* Hands the interfaces back to macOS before the process ends. */
static void
stop_all(void)
{
	for (int i = 0; i < nstarted; i++) {
		dispatch_semaphore_t stopped = dispatch_semaphore_create(0);

		vmnet_interface_set_event_callback(started[i], VMNET_INTERFACE_PACKETS_AVAILABLE, NULL, NULL);
		if (vmnet_stop_interface(started[i], dispatch_get_global_queue(0, 0), ^(UNUSED vmnet_return_t s) {
			dispatch_semaphore_signal(stopped);
		}) == VMNET_SUCCESS)
			dispatch_semaphore_wait(stopped, dispatch_time(DISPATCH_TIME_NOW, 2 * (int64_t) NSEC_PER_SEC));
	}
}

struct net_vmnet *
net_vmnet_open(UNUSED const char *opts, uint8_t mac[6],
	void (*readable)(void *), void *arg)
{
	__block vmnet_return_t status = VMNET_FAILURE;
	__block size_t max_frame = 0;
	struct net_vmnet *n;
	dispatch_semaphore_t done;
	dispatch_queue_t q;
	xpc_object_t desc;
	uuid_t uuid;

	n = calloc(1, sizeof(*n));
	if (n == NULL)
		return (NULL);
	if (guest_uuid_str == NULL || uuid_parse(guest_uuid_str, uuid) != 0)
		uuid_generate_random(uuid);

	desc = xpc_dictionary_create(NULL, NULL, 0);
	xpc_dictionary_set_uint64(desc, vmnet_operation_mode_key, VMNET_SHARED_MODE);
	xpc_dictionary_set_uuid(desc, vmnet_interface_id_key, uuid);
	q = dispatch_queue_create("uvm.vmnet", DISPATCH_QUEUE_SERIAL);
	done = dispatch_semaphore_create(0);
	n->iface = vmnet_start_interface(desc, q, ^(vmnet_return_t s, xpc_object_t p) {
		const char *str;

		status = s;
		if (s == VMNET_SUCCESS && p != NULL) {
			str = xpc_dictionary_get_string(p, vmnet_mac_address_key);
			if (str == NULL || sscanf(str, "%hhx:%hhx:%hhx:%hhx:%hhx:%hhx",
			    &mac[0], &mac[1], &mac[2], &mac[3], &mac[4], &mac[5]) != 6)
				status = VMNET_FAILURE;
			max_frame = (size_t) xpc_dictionary_get_uint64(p,
				vmnet_max_packet_size_key);
		}
		dispatch_semaphore_signal(done);
	});
	if (n->iface != NULL)
		dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
	xpc_release(desc);
	if (n->iface == NULL || status != VMNET_SUCCESS) {
		fprintf(stderr, "uvm-vmm: vmnet refused an interface (%d); it needs root "
			"or the com.apple.vm.networking entitlement\n", (int) status);
		free(n);
		return (NULL);
	}
	n->max_frame = max_frame;
	pthread_mutex_lock(&started_mtx);
	if (nstarted < VMNET_MAX)
		started[nstarted++] = n->iface;
	if (nstarted == 1)
		atexit(stop_all);
	pthread_mutex_unlock(&started_mtx);
	vmnet_interface_set_event_callback(n->iface, VMNET_INTERFACE_PACKETS_AVAILABLE,
		q, ^(UNUSED interface_event_t e, UNUSED xpc_object_t ev) { readable(arg); });
	return (n);
}

static ssize_t
transfer(struct net_vmnet *n, struct iovec *iov, int iovcnt, int out)
{
	struct vmpktdesc d;
	vmnet_return_t r;
	int i, count = 1;

	memset(&d, 0, sizeof(d));
	for (i = 0; i < iovcnt; i++)
		d.vm_pkt_size += iov[i].iov_len;
	if (out ? d.vm_pkt_size > n->max_frame : d.vm_pkt_size < n->max_frame)
		return (out ? -1 : -2);
	d.vm_pkt_iov = iov;
	d.vm_pkt_iovcnt = (uint32_t) iovcnt;
	if (out)
		net_log("out", iov, iovcnt, d.vm_pkt_size);
	r = out ? vmnet_write(n->iface, &d, &count) : vmnet_read(n->iface, &d, &count);
	if (r != VMNET_SUCCESS)
		return (-1);
	if (!out && count > 0)
		net_log("in", iov, iovcnt, d.vm_pkt_size);
	return (count < 1 ? 0 : (ssize_t) d.vm_pkt_size);
}

ssize_t
net_vmnet_recv(struct net_vmnet *n, struct iovec *iov, int iovcnt)
{
	return (transfer(n, iov, iovcnt, 0));
}

ssize_t
net_vmnet_send(struct net_vmnet *n, struct iovec *iov, int iovcnt)
{
	return (transfer(n, iov, iovcnt, 1));
}

ssize_t
net_vmnet_discard(struct net_vmnet *n)
{
	struct iovec v = { n->scratch, sizeof(n->scratch) };

	return (transfer(n, &v, 1, 0));
}
