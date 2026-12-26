#pragma once
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#define ETHER_ADDR_LEN 6
struct ether_addr { uint8_t octet[ETHER_ADDR_LEN]; };
#define ETHER_IS_MULTICAST(a) ((a)[0] & 1)
static inline struct ether_addr *
ether_aton(const char *s)
{
	static struct ether_addr a;

	return (sscanf(s, "%hhx:%hhx:%hhx:%hhx:%hhx:%hhx", &a.octet[0], &a.octet[1], &a.octet[2],
	    &a.octet[3], &a.octet[4], &a.octet[5]) == 6 ? &a : NULL);
}
