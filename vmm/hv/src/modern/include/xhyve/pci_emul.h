#pragma once
#include <xhyve/xhyve.h>

#define PCIR_VENDOR 0x00
#define PCIR_DEVICE 0x02
#define PCIR_REVID 0x08
#define PCIR_CLASS 0x0b
#define PCIR_SUBVEND_0 0x2c
#define PCIR_SUBDEV_0 0x2e
#define PCIC_STORAGE 0x01
#define PCIC_NETWORK 0x02

static inline int fbsdrun_virtio_msix(void) { return 1; }

struct pci_devinst {
    uint8_t pi_slot, pi_func;
    void *pi_arg;
    uint8_t cfg[256];
    uint8_t writable[256];
};

struct pci_devemu {
    const char *pe_emu;
    int (*pe_init)(struct pci_devinst *, char *opts);
    void (*pe_barwrite)(int vcpu, struct pci_devinst *pi, int baridx, uint64_t offset, int size, uint64_t value);
    uint64_t (*pe_barread)(int vcpu, struct pci_devinst *pi, int baridx, uint64_t offset, int size);
};

#define PCI_EMUL_SET(x) const struct pci_devemu *const x##_set = &x

static inline void pci_set_cfgdata8(struct pci_devinst *pi, int at, uint8_t v) { pi->cfg[at] = v; }
static inline void pci_set_cfgdata16(struct pci_devinst *pi, int at, uint16_t v) { memcpy(pi->cfg + at, &v, 2); }
static inline void pci_set_cfgdata32(struct pci_devinst *pi, int at, uint32_t v) { memcpy(pi->cfg + at, &v, 4); }
static inline uint16_t pci_get_cfgdata16(struct pci_devinst *pi, int at) { uint16_t v; memcpy(&v, pi->cfg + at, 2); return v; }
static inline uint32_t pci_get_cfgdata32(struct pci_devinst *pi, int at) { uint32_t v; memcpy(&v, pi->cfg + at, 4); return v; }

/* Puts one more device into the next slot, before the guest starts; 0 or -1. */
int pci_add(const struct pci_devemu *kind, char *options, uint16_t virtio_type, uint32_t class_code);

struct vqueue_info;
/* For a device that is called with its lock held: vq_interrupt() as soon as the lock is free. */
void pci_interrupt_after(struct vqueue_info *vq);

/* False when one message stands for all queues. */
int pci_intr_per_queue(struct pci_devinst *pi);
static inline int pci_msix_enabled(struct pci_devinst *pi) { return pci_intr_per_queue(pi); }
/* How many vectors the driver may choose from. */
unsigned pci_intr_vectors(struct pci_devinst *pi);

extern int pci_log_level;
void pci_note(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#define NOTE(...) do { if (pci_log_level) pci_note(__VA_ARGS__); } while (0)
