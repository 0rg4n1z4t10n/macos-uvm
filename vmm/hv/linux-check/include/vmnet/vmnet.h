/* The vmnet.framework declarations uvm-vmm uses, for the Linux compile check. */
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <sys/uio.h>
#include <dispatch/dispatch.h>
#include <xpc/xpc.h>

typedef struct vmnet_interface *interface_ref;

typedef enum {
	VMNET_SUCCESS = 1000,
	VMNET_FAILURE = 1001,
	VMNET_MEM_FAILURE = 1002,
	VMNET_INVALID_ARGUMENT = 1003,
	VMNET_SETUP_INCOMPLETE = 1004,
	VMNET_INVALID_ACCESS = 1005,
	VMNET_PACKET_TOO_BIG = 1006,
	VMNET_BUFFER_EXHAUSTED = 1007,
	VMNET_TOO_MANY_PACKETS = 1008,
	VMNET_SHARING_SERVICE_BUSY = 1009,
} vmnet_return_t;

typedef enum {
	VMNET_HOST_MODE = 1000,
	VMNET_SHARED_MODE = 1001,
	VMNET_BRIDGED_MODE = 1002,
} operating_modes_t;

typedef enum {
	VMNET_INTERFACE_PACKETS_AVAILABLE = 1 << 0,
} interface_event_t;

struct vmpktdesc {
	size_t vm_pkt_size;
	struct iovec *vm_pkt_iov;
	uint32_t vm_pkt_iovcnt;
	uint32_t vm_flags;
};

extern const char *const vmnet_operation_mode_key;
extern const char *const vmnet_interface_id_key;
extern const char *const vmnet_mac_address_key;
extern const char *const vmnet_mtu_key;
extern const char *const vmnet_max_packet_size_key;
extern const char *const vmnet_shared_interface_name_key;
extern const char *const vmnet_start_address_key;
extern const char *const vmnet_end_address_key;
extern const char *const vmnet_subnet_mask_key;
extern const char *const vmnet_allocate_mac_address_key;
extern const char *const vmnet_enable_isolation_key;

interface_ref vmnet_start_interface(xpc_object_t desc, dispatch_queue_t queue,
    void (^handler)(vmnet_return_t status, xpc_object_t param));
vmnet_return_t vmnet_interface_set_event_callback(interface_ref interface,
    interface_event_t mask, dispatch_queue_t queue,
    void (^callback)(interface_event_t mask, xpc_object_t event));
vmnet_return_t vmnet_read(interface_ref interface, struct vmpktdesc *packets, int *count);
vmnet_return_t vmnet_write(interface_ref interface, struct vmpktdesc *packets, int *count);
vmnet_return_t vmnet_stop_interface(interface_ref interface, dispatch_queue_t queue,
    void (^handler)(vmnet_return_t status));
