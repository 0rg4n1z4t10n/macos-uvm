/* The Ethernet address helpers uvm-vmm uses, for the Linux compile check. */
#pragma once

#include <sys/types.h>

#define ETHER_ADDR_LEN 6
#define ETHER_CRC_LEN 4
#define ETHER_MIN_LEN 64

struct ether_addr {
	unsigned char octet[ETHER_ADDR_LEN];
};

struct ether_addr *ether_aton(const char *s);
char *ether_ntoa(const struct ether_addr *addr);
