/* SPDX-License-Identifier: Apache-2.0
 *
 * A network card in the slot after the disks': vmm/hv/src/lib/pci_virtio_net_tap.c, as Intel's VMM has it.
 */
#include "pci.h"
#include <string.h>
#include <sys/un.h>
#include <xhyve/net_unixgram.h>
#include <xhyve/pci_emul.h>

#define TYPE_NET 1

struct options { int fd; const char *peer; const uint8_t *mac; };

static int start(struct pci_devinst *pi, char *options) {
    const struct options *o = (void *)options;
    return pci_vtnet_start(pi, o->fd, o->peer, o->mac) ? -1 : 0;
}

static int add(struct options o) {
    static const struct pci_devemu kind = {.pe_emu = "net", .pe_init = start};
    return pci_add(&kind, (char *)&o, TYPE_NET, 0x020000);
}

int pci_add_net(int fd, const uint8_t mac[6]) { return add((struct options){.fd = fd, .mac = mac}); }

int pci_add_net_at(const char *peer, const uint8_t mac[6]) {
    struct sockaddr_un a;
    if (strlen(peer) + strlen(".vm") >= sizeof a.sun_path) return -1;
    return add((struct options){.fd = -1, .peer = peer, .mac = mac});
}
