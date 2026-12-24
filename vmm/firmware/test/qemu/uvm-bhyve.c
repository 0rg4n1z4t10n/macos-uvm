/*
 * Make QEMU's i440fx machine look enough like uvm-vmm (hyperkit/bhyve) for
 * BHYVE*.fd: the host bridge's IDs, RAM at 0xC0000-0xFFFFF, and the firmware
 * ports of uvm-vmm: 0xB1D0 (disk requests), 0xB1D4 and 0xB1D8 (timeline).
 * bhyve's ACPI PM timer is at 0x408. A second device, uvm-fbuf, stands in for
 * bhyve's framebuffer.
 *
 * -device uvm-bhyve,disks=2=/path/oc.img;3=/path/mac.img[,magic=off][,bars=off]
 * As in uvm-vmm, BARs are assigned (from 0xC0000000 and port 0x2000) and
 * decoding is on before the firmware starts, unless bars=off.
 * Each disk is also attached as an ordinary AHCI or virtio-blk device in
 * that slot. Marks go to stderr as "uvm-time: <ms> mark <TAG> <value>".
 */
#include "qemu/osdep.h"
#include "qapi/error.h"
#include "qemu/error-report.h"
#include "qemu/timer.h"
#include "qemu/bswap.h"
#include "hw/isa/isa.h"
#include "hw/pci/pci.h"
#include "hw/pci/pci_bus.h"
#include "hw/pci/pci_device.h"
#include "hw/pci/pci_host.h"
#include "hw/qdev-properties.h"
#include "sysemu/reset.h"
#include "sysemu/runstate.h"
#include "exec/address-spaces.h"
#include "exec/cpu-common.h"
#include "qemu/host-utils.h"
#include "qom/object.h"

#define TYPE_UVM_BHYVE "uvm-bhyve"
OBJECT_DECLARE_SIMPLE_TYPE(UvmBhyveState, UVM_BHYVE)

#define UVM_MAGIC 0x424D5655
#define MAX_SLOTS 32

typedef struct QEMU_PACKED UvmBlkReq {
    uint32_t op, slot;
    uint64_t offset, gpa, length;
    uint32_t status, sector;
    uint64_t size;
    uint32_t flags, pad;
} UvmBlkReq;

struct UvmBhyveState {
    ISADevice parent_obj;
    char *disks;
    bool magic;
    bool trace;
    bool bars;
    bool started;
    int fd[MAX_SLOTS];
    uint32_t value;
    MemoryRegion io, pmtmr;
    int64_t t0;
};

static void uvm_request(UvmBhyveState *s, hwaddr gpa)
{
    UvmBlkReq r;
    struct stat st;
    PCIBus *bus = (PCIBus *)object_resolve_path_type("", TYPE_PCI_BUS, NULL);
    PCIDevice *pd;
    int fd;

    cpu_physical_memory_read(gpa, &r, sizeof(r));
    if (s->trace) {
        fprintf(stderr, "uvm-blk: op %u slot %u offset %" PRIx64 " gpa %" PRIx64
                " length %" PRIx64 "\n", r.op, r.slot, r.offset, r.gpa, r.length);
    }
    fd = r.slot < MAX_SLOTS ? s->fd[r.slot] : -1;
    if (fd < 0 || fstat(fd, &st) < 0) {
        r.status = 1;
        goto out;
    }
    r.status = 0;
    switch (r.op) {
    case 0:
        pd = bus ? pci_find_device(bus, 0, PCI_DEVFN(r.slot, 0)) : NULL;
        r.sector = 512;
        r.size = st.st_size;
        r.flags = pd && pci_get_word(pd->config + PCI_CLASS_DEVICE) == 0x0106 ? 2 : 0;
        break;
    case 1:
    case 2: {
        hwaddr done = 0;
        if (r.offset + r.length > st.st_size) {
            r.status = 2;
            break;
        }
        while (done < r.length) {
            hwaddr len = r.length - done;
            void *p = cpu_physical_memory_map(r.gpa + done, &len, r.op == 1);
            ssize_t n;
            if (!p || !len) {
                r.status = 3;
                break;
            }
            n = r.op == 1 ? pread(fd, p, len, r.offset + done)
                          : pwrite(fd, p, len, r.offset + done);
            cpu_physical_memory_unmap(p, len, r.op == 1, len);
            if (n != len) {
                r.status = 4;
                break;
            }
            done += len;
        }
        break;
    }
    case 3:
        break;
    default:
        r.status = 5;
    }
out:
    cpu_physical_memory_write(gpa, &r, sizeof(r));
}

static uint64_t uvm_io_read(void *opaque, hwaddr addr, unsigned size)
{
    UvmBhyveState *s = opaque;
    return addr == 0 && s->magic ? UVM_MAGIC : 0xFFFFFFFF;
}

static void uvm_io_write(void *opaque, hwaddr addr, uint64_t val, unsigned size)
{
    UvmBhyveState *s = opaque;

    if (!s->magic) {
        return;
    }
    switch (addr) {
    case 0:
        uvm_request(s, val);
        break;
    case 4:
        fprintf(stderr, "uvm-time: %.3f mark %c%c%c%c %x\n",
                (qemu_clock_get_ns(QEMU_CLOCK_REALTIME) - s->t0) / 1e6,
                (int)(val & 0xff), (int)(val >> 8 & 0xff),
                (int)(val >> 16 & 0xff), (int)(val >> 24 & 0xff), s->value);
        s->value = 0;
        break;
    case 8:
        s->value = val;
        break;
    }
}

static const MemoryRegionOps uvm_io_ops = {
    .read = uvm_io_read,
    .write = uvm_io_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
    .valid = { .min_access_size = 1, .max_access_size = 4 },
    .impl = { .min_access_size = 4, .max_access_size = 4 },
};

static uint64_t pmtmr_read(void *opaque, hwaddr addr, unsigned size)
{
    return (uint32_t)muldiv64(qemu_clock_get_ns(QEMU_CLOCK_VIRTUAL), 3579545, NANOSECONDS_PER_SECOND);
}

static void pmtmr_write(void *opaque, hwaddr addr, uint64_t val, unsigned size)
{
}

static const MemoryRegionOps pmtmr_ops = {
    .read = pmtmr_read,
    .write = pmtmr_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
    .impl = { .min_access_size = 4, .max_access_size = 4 },
};

static void uvm_reset(void *opaque)
{
    PCIBus *bus = (PCIBus *)object_resolve_path_type("", TYPE_PCI_BUS, NULL);
    PCIDevice *hb = bus ? pci_find_device(bus, 0, 0) : NULL;
    int i;

    if (!hb) {
        return;
    }
    pci_set_word(hb->config + PCI_VENDOR_ID, 0x1275);
    pci_set_word(hb->config + PCI_DEVICE_ID, 0x1275);
    for (i = 0x59; i <= 0x5f; i++) {
        pci_host_config_write_common(hb, i, 256, 0x33, 1);
    }
}

static void uvm_assign_bars(PCIBus *bus, PCIDevice *pd, void *opaque)
{
    uint32_t *next = opaque;
    int i;

    if (pci_get_byte(pd->config + PCI_CLASS_DEVICE + 1) == PCI_BASE_CLASS_BRIDGE) {
        return;
    }
    for (i = 0; i < 6; i++) {
        PCIIORegion *r = &pd->io_regions[i];
        bool io = r->type & PCI_BASE_ADDRESS_SPACE_IO;
        if (!r->size) {
            continue;
        }
        next[io] = ROUND_UP(next[io], r->size);
        pci_default_write_config(pd, PCI_BASE_ADDRESS_0 + i * 4, next[io], 4);
        next[io] += r->size;
    }
    pci_default_write_config(pd, PCI_COMMAND, PCI_COMMAND_IO | PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER, 2);
}

static void uvm_run_state(void *opaque, bool running, RunState state)
{
    UvmBhyveState *s = opaque;
    PCIBus *bus = (PCIBus *)object_resolve_path_type("", TYPE_PCI_BUS, NULL);
    uint32_t next[2] = { 0xC0000000, 0x2000 };

    if (running && !s->started && s->bars && bus) {
        s->started = true;
        pci_for_each_device(bus, 0, uvm_assign_bars, next);
    }
}

static void uvm_realize(DeviceState *dev, Error **errp)
{
    UvmBhyveState *s = UVM_BHYVE(dev);
    char **v, **p;
    int i;

    for (i = 0; i < MAX_SLOTS; i++) {
        s->fd[i] = -1;
    }
    v = g_strsplit(s->disks ? s->disks : "", ";", 0);
    for (p = v; *p; p++) {
        char *eq = strchr(*p, '=');
        int slot = atoi(*p);
        if (!eq || slot < 0 || slot >= MAX_SLOTS) {
            continue;
        }
        s->fd[slot] = open(eq + 1, O_RDWR);
        if (s->fd[slot] < 0) {
            s->fd[slot] = open(eq + 1, O_RDONLY);
        }
        if (s->fd[slot] < 0) {
            error_setg_errno(errp, errno, "uvm-bhyve: %s", eq + 1);
            break;
        }
    }
    g_strfreev(v);
    s->t0 = qemu_clock_get_ns(QEMU_CLOCK_REALTIME);
    memory_region_init_io(&s->io, OBJECT(s), &uvm_io_ops, s, "uvm-bhyve", 12);
    isa_register_ioport(ISA_DEVICE(dev), &s->io, 0xB1D0);
    memory_region_init_io(&s->pmtmr, OBJECT(s), &pmtmr_ops, s, "bhyve-pmtmr", 4);
    isa_register_ioport(ISA_DEVICE(dev), &s->pmtmr, 0x408);
    qemu_register_reset(uvm_reset, s);
    qemu_add_vm_change_state_handler(uvm_run_state, s);
}

static const Property uvm_properties[] = {
    DEFINE_PROP_STRING("disks", UvmBhyveState, disks),
    DEFINE_PROP_BOOL("magic", UvmBhyveState, magic, true),
    DEFINE_PROP_BOOL("bars", UvmBhyveState, bars, true),
    DEFINE_PROP_BOOL("trace", UvmBhyveState, trace, false),
    DEFINE_PROP_END_OF_LIST(),
};

static void uvm_class_init(ObjectClass *klass, void *data)
{
    DeviceClass *dc = DEVICE_CLASS(klass);
    dc->realize = uvm_realize;
    device_class_set_props(dc, (Property *)uvm_properties);
    set_bit(DEVICE_CATEGORY_MISC, dc->categories);
}

static const TypeInfo uvm_info = {
    .name = TYPE_UVM_BHYVE,
    .parent = TYPE_ISA_DEVICE,
    .instance_size = sizeof(UvmBhyveState),
    .class_init = uvm_class_init,
};

#define TYPE_UVM_FBUF "uvm-fbuf"
OBJECT_DECLARE_SIMPLE_TYPE(UvmFbufState, UVM_FBUF)

#define FB_SIZE (32 * 1024 * 1024)

struct UvmFbufState {
    PCIDevice parent_obj;
    MemoryRegion regs_mr, fb;
    uint8_t regs[128];
    uint32_t w, h;
};

static uint64_t fbuf_read(void *opaque, hwaddr addr, unsigned size)
{
    UvmFbufState *s = opaque;
    return addr + size <= sizeof(s->regs) ? ldn_le_p(s->regs + addr, size) : 0;
}

static void fbuf_write(void *opaque, hwaddr addr, uint64_t val, unsigned size)
{
    UvmFbufState *s = opaque;
    if (addr + size <= sizeof(s->regs)) {
        stn_le_p(s->regs + addr, size, val);
    }
}

static const MemoryRegionOps fbuf_ops = {
    .read = fbuf_read,
    .write = fbuf_write,
    .endianness = DEVICE_LITTLE_ENDIAN,
};

static void fbuf_realize(PCIDevice *pd, Error **errp)
{
    UvmFbufState *s = UVM_FBUF(pd);

    stl_le_p(s->regs, FB_SIZE);
    stw_le_p(s->regs + 4, s->w);
    stw_le_p(s->regs + 6, s->h);
    stw_le_p(s->regs + 8, 32);
    memory_region_init_io(&s->regs_mr, OBJECT(s), &fbuf_ops, s, "uvm-fbuf-regs", 128);
    if (!memory_region_init_ram(&s->fb, OBJECT(s), "uvm-fbuf", FB_SIZE, errp)) {
        return;
    }
    pci_register_bar(pd, 0, PCI_BASE_ADDRESS_SPACE_MEMORY, &s->regs_mr);
    pci_register_bar(pd, 1, PCI_BASE_ADDRESS_SPACE_MEMORY, &s->fb);
}

static const Property fbuf_properties[] = {
    DEFINE_PROP_UINT32("w", UvmFbufState, w, 1280),
    DEFINE_PROP_UINT32("h", UvmFbufState, h, 800),
    DEFINE_PROP_END_OF_LIST(),
};

static void fbuf_class_init(ObjectClass *klass, void *data)
{
    DeviceClass *dc = DEVICE_CLASS(klass);
    PCIDeviceClass *k = PCI_DEVICE_CLASS(klass);

    k->realize = fbuf_realize;
    k->vendor_id = 0xFB5D;
    k->device_id = 0x40FB;
    k->class_id = PCI_CLASS_DISPLAY_VGA;
    device_class_set_props(dc, (Property *)fbuf_properties);
    set_bit(DEVICE_CATEGORY_DISPLAY, dc->categories);
}

static const TypeInfo fbuf_info = {
    .name = TYPE_UVM_FBUF,
    .parent = TYPE_PCI_DEVICE,
    .instance_size = sizeof(UvmFbufState),
    .class_init = fbuf_class_init,
    .interfaces = (InterfaceInfo[]) { { INTERFACE_CONVENTIONAL_PCI_DEVICE }, { } },
};

static void uvm_register(void)
{
    type_register_static(&uvm_info);
    type_register_static(&fbuf_info);
}
type_init(uvm_register)
