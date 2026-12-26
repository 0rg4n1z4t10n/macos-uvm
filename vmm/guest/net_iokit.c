#ifdef __APPLE__
#include "net_iokit.h"
#include "uvm.h"

#include <mach/mach.h>
#include <mach/mig_errors.h>
#include <mach/ndr.h>
#include <dlfcn.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

/* macOS 11 and 12 have this name only, later ones both. */
kern_return_t host_get_io_master(host_t host, mach_port_t *port);
mach_port_t mig_get_reply_port(void);

/* Calls of XNU's osfmk/device/device.defs (subsystem 2800), written out so that IOKit and
   CoreFoundation needn't be loaded. */
enum { GET_PROPERTY_BYTES = 2812, SET_PROPERTIES = 2828, GET_ENTRY_ID = 2871, GET_MATCHING_SERVICE = 2873, GET_MATCHING_SERVICE_BIN = 2880 };

#define MATCH(class) "<dict><key>IOProviderClass</key><string>" class "</string></dict>"
static const char command[] =
    "<dict><key>IONetworkStackUserCommand</key><integer size=\"32\">2</integer></dict>";

#pragma pack(push, 4)
union match_msg {
    struct {
        mach_msg_header_t head;
        NDR_record_t ndr;
        mach_msg_type_number_t count;
        char data[512];
    } in;
    struct {
        mach_msg_header_t head;
        NDR_record_t ndr;
        mach_msg_type_number_t offset, count;
        char data[512];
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

union get_msg {
    struct {
        mach_msg_header_t head;
        NDR_record_t ndr;
        mach_msg_type_number_t name_offset, name_count;
        char data[128 + sizeof(mach_msg_type_number_t)];
    } in;
    struct {
        mig_reply_error_t err;
        mach_msg_type_number_t count;
        char data[4096];
        mach_msg_max_trailer_t trailer;
    } out;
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
_Static_assert(offsetof(union get_msg, in.data) == 40, "MIG layout");
_Static_assert(offsetof(union get_msg, out.data) == 40, "MIG layout");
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

#define PADDED(n) (((n) + 3) & ~(size_t)3)

static kern_return_t find_service(mach_port_t io, const char *match, size_t size, mach_port_t *service)
{
    union match_msg m = { 0 };
    m.in.ndr = NDR_record;
    m.in.count = (mach_msg_type_number_t)size;
    memcpy(m.in.data, match, size);
    kern_return_t kr = call(&m.in.head, io, GET_MATCHING_SERVICE_BIN, 0, offsetof(union match_msg, in.data) + PADDED(size), sizeof m);
    if (kr != KERN_SUCCESS)
        return kr;
#if UVM_OLD /* macOS 10.9 */
    if (!(m.out.head.msgh_bits & MACH_MSGH_BITS_COMPLEX) && m.fail.err.RetCode == MIG_BAD_ID) {
        m = (union match_msg){ .in_string = { .ndr = NDR_record, .count = (mach_msg_type_number_t)size } };
        memcpy(m.in_string.data, match, size);
        if ((kr = call(&m.in_string.head, io, GET_MATCHING_SERVICE, 0, offsetof(union match_msg, in_string.data) + PADDED(size), sizeof m)) != KERN_SUCCESS)
            return kr;
    }
#endif
    if (!(m.out.head.msgh_bits & MACH_MSGH_BITS_COMPLEX))
        return m.fail.err.RetCode ? m.fail.err.RetCode : MIG_TYPE_ERROR;
    *service = m.out.service.name;
    return *service ? KERN_SUCCESS : NET_IOKIT_NOT_FOUND;
}

static kern_return_t io_master(mach_port_t *io)
{
    static mach_port_t port;
    kern_return_t kr;

    if (!port && (kr = host_get_io_master(mach_host_self(), &port)) != KERN_SUCCESS)
        return kr;
    *io = port;
    return KERN_SUCCESS;
}

int iokit_find(const char *matching, mach_port_t *service)
{
    size_t size = strlen(matching) + 1;
    mach_port_t io;
    kern_return_t kr;

    if (size > sizeof ((union match_msg *)0)->in.data)
        return KERN_INVALID_ARGUMENT;
    if ((kr = io_master(&io)) != KERN_SUCCESS)
        return kr;
    return find_service(io, matching, size, service);
}

int iokit_string(mach_port_t service, const char *name, char *value, size_t size)
{
    union get_msg m = { 0 };
    size_t length = strlen(name) + 1, padded = PADDED(length);
    mach_msg_type_number_t room = sizeof m.out.data;
    kern_return_t kr;

    if (length > 128)
        return KERN_INVALID_ARGUMENT;
    m.in.ndr = NDR_record;
    m.in.name_count = (mach_msg_type_number_t)length;
    memcpy(m.in.data, name, length);
    memcpy(m.in.data + padded, &room, sizeof room);
    if ((kr = call(&m.in.head, service, GET_PROPERTY_BYTES, 0, offsetof(union get_msg, in.data) + padded + sizeof room,
                   sizeof m)) != KERN_SUCCESS)
        return kr;
    if (m.out.err.RetCode)
        return m.out.err.RetCode;
    if (m.out.count == 0 || m.out.count > size || m.out.data[m.out.count - 1])
        return KERN_FAILURE;
    memcpy(value, m.out.data, m.out.count);
    return KERN_SUCCESS;
}

static kern_return_t set_properties(mach_port_t entry, const char *xml, size_t size)
{
    union set_msg s = { 0 };
    s.in.body.msgh_descriptor_count = 1;
    s.in.data.address = (void *)(uintptr_t)xml;
    s.in.data.size = s.in.count = (mach_msg_type_number_t)size;
    s.in.data.copy = MACH_MSG_PHYSICAL_COPY;
    s.in.data.type = MACH_MSG_OOL_DESCRIPTOR;
    s.in.ndr = NDR_record;
    kern_return_t kr = call(&s.in.head, entry, SET_PROPERTIES, MACH_MSGH_BITS_COMPLEX, sizeof s.in, sizeof s);
    if (kr != KERN_SUCCESS)
        return kr;
    return s.out.err.RetCode ? s.out.err.RetCode : s.out.result;
}

#if UVM_OLD
#pragma pack(push, 4)
union id_msg {
    mach_msg_header_t in;
    struct {
        mig_reply_error_t err;
        uint64_t id;
        mach_msg_max_trailer_t trailer;
    } out;
};
#pragma pack(pop)
_Static_assert(offsetof(union id_msg, out.id) == 36, "MIG layout");

/* Up to macOS 10.9 the kernel's OSSet::withSet() always fails, and with it "all interfaces". This names the first one. */
static kern_return_t name_first(mach_port_t io, mach_port_t stack)
{
    mach_port_t card = MACH_PORT_NULL;
    union id_msg m = { 0 };
    char xml[320];
    kern_return_t kr = find_service(io, MATCH("IOEthernetInterface"), sizeof MATCH("IOEthernetInterface"), &card);
    if (kr != KERN_SUCCESS)
        return kr;
    kr = call(&m.in, card, GET_ENTRY_ID, 0, sizeof m.in, sizeof m);
    mach_port_deallocate(mach_task_self(), card);
    if (kr != KERN_SUCCESS || (kr = m.out.err.RetCode) != KERN_SUCCESS)
        return kr;
    int n = snprintf(xml, sizeof xml, "<dict><key>IONetworkStackUserCommand</key><integer size=\"32\">1</integer><key>IOInterfaceUnit</key>"
                     "<integer size=\"32\">0</integer><key>IORegistryEntryID</key><data format=\"hex\">%016llx</data></dict>",
                     (unsigned long long)__builtin_bswap64(m.out.id));
    return set_properties(stack, xml, (size_t)n + 1);
}
#endif

static mach_port_t io_master;

int iokit_find(const char *matching, mach_port_t *service)
{
    size_t size = strlen(matching) + 1;
    kern_return_t kr;

    if (size > sizeof ((union match_msg *)0)->in.data)
        return KERN_INVALID_ARGUMENT;
    if (!io_master && (kr = host_get_io_master(mach_host_self(), &io_master)) != KERN_SUCCESS)
        return kr;
    return find_service(io_master, matching, size, service);
}

int iokit_string(mach_port_t service, const char *name, char *value, size_t size)
{
    union get_msg m = { 0 };
    size_t length = strlen(name) + 1, padded = (length + 3) & ~3ul;
    mach_msg_type_number_t room = sizeof m.out.data;
    kern_return_t kr;

    if (length > 128)
        return KERN_INVALID_ARGUMENT;
    m.in.ndr = NDR_record;
    m.in.name_count = (mach_msg_type_number_t)length;
    memcpy(m.in.data, name, length);
    memcpy(m.in.data + padded, &room, sizeof room);
    if ((kr = call(&m.in.head, service, GET_PROPERTY_BYTES, 0, offsetof(union get_msg, in.data) + padded + sizeof room,
                   sizeof m)) != KERN_SUCCESS)
        return kr;
    if (m.out.err.RetCode)
        return m.out.err.RetCode;
    if (m.out.count == 0 || m.out.count > size || m.out.data[m.out.count - 1])
        return KERN_FAILURE;
    memcpy(value, m.out.data, m.out.count);
    return KERN_SUCCESS;
}

int net_name_interfaces(void)
{
    static mach_port_t stack;
    mach_port_t io;
    kern_return_t kr;

    if ((kr = io_master(&io)) != KERN_SUCCESS)
        return kr;
    if (!stack && (kr = find_service(io, MATCH("IONetworkStack"), sizeof MATCH("IONetworkStack"), &stack)) != KERN_SUCCESS)
        return kr;
    kr = set_properties(stack, command, sizeof command);
#if UVM_OLD
    if (kr == NET_IOKIT_NO_MEMORY)
        kr = name_first(io, stack);
#endif
    return kr;
}
#endif
