#pragma once
#include <stdbool.h>
#include <stdint.h>

int device_disk(const char *path, bool read_only);
/* A network card and the switch behind it, gvproxy, which stands beside this program. DIR is for their sockets and log. */
int device_network(const char *dir, uint64_t machine_id);
int device_count(void);
/* What the two calls above asked for, for the bus that pci_start made. */
int devices_add(void);
