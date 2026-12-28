#pragma once
#include <stdbool.h>
#include <stdint.h>

int device_disk(const char *path, bool read_only);
/* A disk whose file stays as it is; what the guest writes is kept in the file WRITES. */
int device_kept_disk(const char *path, const char *writes);
/* A network card and the switch behind it, gvproxy, which stands beside this program. DIR is for their sockets and log. */
int device_network(const char *dir, uint64_t machine_id);
int device_count(void);
/* What the two calls above asked for, for the bus that pci_start made. */
int devices_add(void);
