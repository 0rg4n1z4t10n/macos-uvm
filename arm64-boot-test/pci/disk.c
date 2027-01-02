/* SPDX-License-Identifier: Apache-2.0
 *
 * Disks in the slots after the socket's: vmm/hv/src/lib/pci_virtio_block.c, as Intel's VMM has it.
 */
#include "pci.h"
#include <stdio.h>
#include <string.h>
#include <xhyve/block_if.h>
#include <xhyve/pci_emul.h>

#define TYPE_BLOCK 2

static int start(struct pci_devinst *pi, char *path) {
    char *option = path + strlen(path) + 1;
    return pci_vtblk_start(pi, (char *[]){path, option}, *option ? 2 : 1) ? -1 : 0;
}

/* The path and the option stay apart, so that a path may have commas. */
static int add(const char *path, const char *option, const char *value) {
    static const struct pci_devemu kind = {.pe_emu = "disk", .pe_init = start};
    char both[2048];
    int n = snprintf(both, sizeof both, "%s%c%s%s", path, 0, option, value);
    if (n < 0 || n >= (int)sizeof both) return -1;
    return pci_add(&kind, both, TYPE_BLOCK, 0x018000);
}

int pci_add_disk(const char *path, bool read_only) { return add(path, read_only ? "ro" : "", ""); }
int pci_add_kept_disk(const char *path, const char *writes) { return add(path, "writes=", writes); }
