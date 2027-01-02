#pragma once
#include <stdbool.h>
#include <stdint.h>

/* The A12Z's PCI host as its driver in macOS 11.0 to 11.2 sees it: one port, behind it one device whose functions are the devices of vmm/hv/src/modern. Addresses are counted from CHIP_BASE. */
#define PORT_REGS 0x80000000u /* nine blocks of PORT_BLOCK: configuration space is block 0 but lies at PORT_SPACE */
#define PORT_BLOCK 0x10000u
#define PORT_SPACE 0x90000000u
#define PORT_SPACE_SIZE 0x01000000u
#define PORT_MEMORY 0xa0000000u /* the same number is the address on the bus */
#define PORT_MEMORY_SIZE 0x10000000u
#define PORT_LINE 440u
#define PORT_MESSAGES 32u
#define PORT_FIRST_MESSAGE 448u /* the interrupt line of message 0 */
#define PORT_FRAME 0xbfff0000u
#define PORT_MESSAGE_ADDRESS (PORT_FRAME + 0x40)

typedef struct {
    uint32_t regs[9][0x1000 / 4];
    uint8_t space[4096];
    /* DEVICE's function in slot SLOT, at OFFSET of its configuration space; as pci_access otherwise. */
    bool (*behind)(uint64_t pa, unsigned size, bool write, uint64_t *value);
    void (*note)(const char *what, uint32_t block, uint32_t at, uint32_t value);
} port;

void port_start(port *p);
/* False when AT is none of the port's addresses. */
bool port_access(port *p, uint64_t at, unsigned size, bool write, uint64_t *value);
/* Whether the interrupt line PORT_LINE is up: the driver asks for word when the link comes up, else it looks again only after 100 ms. */
bool port_line(const port *p);
/* Where the configuration space of the devices in vmm/hv/src/modern is, for its pci_start. */
#define PORT_INNER_SPACE 0x40000000u
