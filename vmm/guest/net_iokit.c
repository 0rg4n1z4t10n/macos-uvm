#ifdef __APPLE__
#include "net_iokit.h"
#include "uvm.h"

#include <mach/mach.h>
#include <mach/mig_errors.h>
#include <mach/ndr.h>
#include <dlfcn.h>
#include <stddef.h>
#include <string.h>

/* macOS 11 and 12 have this name only, later ones both. */
kern_return_t host_get_io_master(host_t host, mach_port_t *port);
mach_port_t mig_get_reply_port(void);

/* Two calls of XNU's osfmk/device/device.defs (subsystem 2800), written out so that IOKit and
   CoreFoundation needn't be loaded. */
enum { SET_PROPERTIES = 2828, GET_MATCHING_SERVICE = 2873, GET_MATCHING_SERVICE_BIN = 2880 };

static const char match[] = "<dict><key>IOProviderClass</key><string>IONetworkStack</string></dict>";
static const char command[] =
    "<dict><key>IONetworkStackUserCommand</key><integer size=\"32\">2</integer></dict>";

#pragma pack(push, 4)
union match_msg {
    struct {
        mach_msg_header_t head;
        NDR_record_t ndr;
        mach_msg_type_number_t count;
        char data[(sizeof match + 3) & ~3u];
    } in;
    struct {
        mach_msg_header_t head;
        NDR_record_t ndr;
        mach_msg_type_number_t offset, count;
        char data[(sizeof match + 3) & ~3u];
    } in_string;
    struct {
        mach_msg_header_t head;
        mach_msg_body_t body;
        mach_msg_port_descriptor_t service;
        mach_msg_max_trailer_t trailer;
    } out;
    struct {
        mig_reply_error_t err;
        mach_msg_max_trailer_t trailer;
    } fail;
};

union set_msg {
    struct {
        mach_msg_header_t head;
        mach_msg_body_t body;
        mach_msg_ool_descriptor_t data;
        NDR_record_t ndr;
        mach_msg_type_number_t count;
    } in;
    struct {
        mig_reply_error_t err;
        kern_return_t result;
        mach_msg_max_trailer_t trailer;
    } out;
};
#pragma pack(pop)

_Static_assert(offsetof(union match_msg, in.data) == 36, "MIG layout");
_Static_assert(offsetof(union match_msg, in_string.data) == 40, "MIG layout");
_Static_assert(offsetof(union match_msg, out.trailer) == 40, "MIG layout");
_Static_assert(offsetof(union set_msg, in.count) == 52, "MIG layout");
_Static_assert(offsetof(union set_msg, out.result) == 36, "MIG layout");

/* macOS 13 and later kill a process that has entitlements for sending to a kernel object
   with plain mach_msg(); generated MIG code uses this libsystem call instead. */
typedef mach_msg_return_t msg2_fn(void *data, uint64_t options, uint64_t bits_size, uint64_t remote_local,
                                  uint64_t voucher_id, uint64_t descriptors_rcvname,
                                  uint64_t rcvsize_priority, uint64_t timeout);
#define SEND_KOBJECT_CALL 0x0000000200000000ull
#define PAIR(lo, hi) ((uint64_t)(hi) << 32 | (uint32_t)(lo))

static kern_return_t call(mach_msg_header_t *h, mach_port_t to, int id, mach_msg_bits_t complex,
                          size_t send, size_t cap)
{
    h->msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, MACH_MSG_TYPE_MAKE_SEND_ONCE) | complex;
    h->msgh_remote_port = to;
    h->msgh_local_port = mig_get_reply_port();
    h->msgh_voucher_port = MACH_PORT_NULL;
    h->msgh_id = id;
    msg2_fn *msg2 = (msg2_fn *)dlsym(RTLD_DEFAULT, "mach_msg2_internal");
    kern_return_t kr;
    if (msg2) {
        uint32_t descriptors = complex ? ((mach_msg_base_t *)h)->body.msgh_descriptor_count : 0;
        kr = msg2(h, SEND_KOBJECT_CALL | MACH_SEND_MSG | MACH_RCV_MSG, PAIR(h->msgh_bits, send),
                  PAIR(to, h->msgh_local_port), PAIR(MACH_PORT_NULL, id),
                  PAIR(descriptors, h->msgh_local_port), PAIR(cap, 0), 0);
    } else {
        kr = mach_msg(h, MACH_SEND_MSG | MACH_RCV_MSG, (mach_msg_size_t)send, (mach_msg_size_t)cap,
                      h->msgh_local_port, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    }
    if (kr == KERN_SUCCESS && h->msgh_id != id + 100)
        kr = MIG_REPLY_MISMATCH;
    return kr;
}

int net_name_interfaces(void)
{
    static mach_port_t io, stack;
    kern_return_t kr;

    if (!io && (kr = host_get_io_master(mach_host_self(), &io)) != KERN_SUCCESS)
        return kr;
    if (!stack) {
        union match_msg m = { 0 };
        m.in.ndr = NDR_record;
        m.in.count = sizeof match;
        memcpy(m.in.data, match, sizeof match);
        if ((kr = call(&m.in.head, io, GET_MATCHING_SERVICE_BIN, 0, sizeof m.in, sizeof m)) != KERN_SUCCESS)
            return kr;
#if UVM_OLD /* macOS 10.9 */
        if (!(m.out.head.msgh_bits & MACH_MSGH_BITS_COMPLEX) && m.fail.err.RetCode == MIG_BAD_ID) {
            m = (union match_msg){ .in_string = { .ndr = NDR_record, .count = sizeof match } };
            memcpy(m.in_string.data, match, sizeof match);
            if ((kr = call(&m.in_string.head, io, GET_MATCHING_SERVICE, 0, sizeof m.in_string, sizeof m)) != KERN_SUCCESS)
                return kr;
        }
#endif
        if (!(m.out.head.msgh_bits & MACH_MSGH_BITS_COMPLEX))
            return m.fail.err.RetCode ? m.fail.err.RetCode : MIG_TYPE_ERROR;
        stack = m.out.service.name;
        if (!stack)
            return NET_IOKIT_NOT_FOUND;
    }

    union set_msg s = { 0 };
    s.in.body.msgh_descriptor_count = 1;
    s.in.data.address = (void *)(uintptr_t)command;
    s.in.data.size = s.in.count = sizeof command;
    s.in.data.copy = MACH_MSG_PHYSICAL_COPY;
    s.in.data.type = MACH_MSG_OOL_DESCRIPTOR;
    s.in.ndr = NDR_record;
    if ((kr = call(&s.in.head, stack, SET_PROPERTIES, MACH_MSGH_BITS_COMPLEX, sizeof s.in, sizeof s)) != KERN_SUCCESS)
        return kr;
    return s.out.err.RetCode ? s.out.err.RetCode : s.out.result;
}
#endif
