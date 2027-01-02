#pragma once
/* vmnet.framework, with tests/net_host.c on the other side. */
#include <stdint.h>
#include <sys/types.h>
#include <sys/uio.h>
typedef void *xpc_object_t;
typedef struct vmnet_interface *interface_ref;
typedef enum { VMNET_SUCCESS = 1000, VMNET_FAILURE = 1001, VMNET_PACKET_TOO_BIG = 1007, VMNET_BUFFER_EXHAUSTED = 1008 } vmnet_return_t;
typedef enum { VMNET_INTERFACE_PACKETS_AVAILABLE = 1 } interface_event_t;
struct vmpktdesc {
	size_t vm_pkt_size;
	struct iovec *vm_pkt_iov;
	uint32_t vm_pkt_iovcnt;
	uint32_t vm_flags;
};
#define VMNET_SHARED_MODE 1001
#define vmnet_operation_mode_key "mode"
#define vmnet_interface_id_key "id"
#define vmnet_mac_address_key "mac"
#define vmnet_mtu_key "mtu"
#define vmnet_max_packet_size_key "max"
#define xpc_dictionary_create(k, v, n) ((void *)1)
#define xpc_dictionary_set_uint64(d, k, v) ((void)(d))
#define xpc_dictionary_set_uuid(d, k, v) ((void)(d))
#define xpc_dictionary_set_string(d, k, v) ((void)(d))
#define xpc_release(o) ((void)(o))
const char *xpc_dictionary_get_string(xpc_object_t d, const char *key);
uint64_t xpc_dictionary_get_uint64(xpc_object_t d, const char *key);
interface_ref vmnet_start_interface(xpc_object_t desc, const char *q, void (^done)(vmnet_return_t, xpc_object_t));
vmnet_return_t vmnet_interface_set_event_callback(interface_ref i, interface_event_t e, const char *q, void (^cb)(interface_event_t, xpc_object_t));
vmnet_return_t vmnet_read(interface_ref i, struct vmpktdesc *p, int *count);
vmnet_return_t vmnet_write(interface_ref i, struct vmpktdesc *p, int *count);
vmnet_return_t vmnet_stop_interface(interface_ref i, const char *q, void (^done)(vmnet_return_t));
