#ifndef UVM_NET_IOKIT_H
#define UVM_NET_IOKIT_H

#define NET_IOKIT_NOT_FOUND ((int)0xe00002f0)
#define NET_IOKIT_NOT_PRIVILEGED ((int)0xe00002c1)
#define NET_IOKIT_NO_MEMORY ((int)0xe00002bd)

/*
 * The kernel gives a network interface its BSD name (en0) only when a program asks for it,
 * which on macOS is configd. This asks for every interface that has none yet. It needs root and
 * the entitlement com.apple.networking.ionetworkstack.user-client, so configd's (ifname.c).
 * Returns 0 or an IOReturn/kern_return_t; interfaces that got a name are usable on return.
 */
int net_name_interfaces(void);

#endif
