#pragma once

struct blockif_ctxt;
struct pci_devinst;

void uvm_fastblk_register(struct pci_devinst *pi, struct blockif_ctxt *bc, int ahci);
void uvm_fastblk_ports(void);
