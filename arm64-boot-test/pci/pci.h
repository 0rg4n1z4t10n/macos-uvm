#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint64_t ecam, ecam_size, mem, mem_size, msi_frame;   /* guest-physical addresses; mem lies below 4 GB */
    uint32_t msi_base_spi, msi_spis;
    void *(*ram)(void *ctx, uint64_t pa, uint64_t len);   /* guest memory as a host pointer, NULL if outside */
    void (*interrupt)(void *ctx, uint32_t intid);         /* raise one edge interrupt (INTID, that is SPI + 32) */
    void *ctx;
    /* For a guest without message interrupts, macOS 13 and older: each device gets an interrupt line of its own, line_base and the number of its slot, that stays up until the
     * driver has read the device's interrupt register. Called with the device's lock held. No lines when line is NULL. */
    void (*line)(void *ctx, uint32_t intid, bool up);
    uint32_t line_base; /* an INTID */
} pci_config;

/*
 * Once per process; 0 or -1. Both callbacks can come from any thread; no lock is held around interrupt().
 * SIGPIPE is ignored from here on unless the program handles it.
 *
 * Environment, numbers as in C:
 *   UVM_PCI_MSI=N        MSI messages: 0 (no capability), 1 (default), 2 or 4
 *   UVM_PCI_MSIX=0       no MSI-X capability
 *   UVM_PCI_VENDOR, UVM_PCI_DEVICE, UVM_PCI_SUBVENDOR, UVM_PCI_SUBDEVICE, UVM_PCI_REVISION, UVM_PCI_CLASS
 *   UVM_PCI_BRIDGE=1     a host bridge as device 0
 *   UVM_PCI_INDIRECT=1   offer indirect descriptors
 *   UVM_PCI_LOG=1        first access to each register and each step of the driver, on stderr; 2: every access
 *   UVM_VMM_VSOCK_DEBUG  each vsock message, on stderr
 */
int pci_start(const pci_config *c, uint32_t guest_cid, const char *vsock_dir);

/* More devices, in the slots after the socket's, before the guest starts; 0 or -1. UVM_VMM_READ_NOW=KB: larger reads go to threads (64). */
int pci_add_disk(const char *path, bool read_only);
/* A disk whose file is never written to: what the guest writes is kept in the file WRITES (vmm/hv/src/lib/block_cow.c), which is made anew when it belongs to another disk. */
int pci_add_kept_disk(const char *path, const char *writes);
/* fd carries one Ethernet frame per datagram. */
int pci_add_net(int fd, const uint8_t mac[6]);
/* The same through net_connect, which is repeated until the switch is there. */
int pci_add_net_at(const char *peer, const char *own, const uint8_t mac[6]);
/* A socket at `own`, connected to a switch at `peer` that speaks vfkit's protocol, such as gvproxy's; -1 on failure. */
int net_connect(const char *peer, const char *own);

/* Handles an access inside ECAM, the memory window or the MSI frame. Returns false when the address is none of these. */
bool pci_access(uint64_t pa, unsigned size, bool write, uint64_t *value);
