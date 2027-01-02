#pragma once

#include <stdint.h>
#include <sys/types.h>
#include <sys/uio.h>

/*
 * Ethernet frames through Apple's vmnet framework (shared mode: NAT and DHCP
 * from the host). Needs root or the com.apple.vm.networking entitlement.
 */
struct net_vmnet;

/* opts is unused for now; mac gets the address vmnet picked for the guest. */
struct net_vmnet *net_vmnet_open(const char *opts, uint8_t mac[6],
	void (*readable)(void *), void *arg);
/* Both return the frame's length, 0 when there is nothing to read, or -1; recv -2 for a buffer too small for any frame. */
ssize_t net_vmnet_recv(struct net_vmnet *n, struct iovec *iov, int iovcnt);
ssize_t net_vmnet_send(struct net_vmnet *n, struct iovec *iov, int iovcnt);
/* Drops one waiting frame; returns its length, or 0 when there is none. */
ssize_t net_vmnet_discard(struct net_vmnet *n);
