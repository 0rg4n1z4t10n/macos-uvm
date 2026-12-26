/* Loaded into configd (DYLD_INSERT_LIBRARIES), which macOS trusts to name network interfaces;
 * asks the kernel to do that and ends the process before any of configd's own code runs. */
#include "net_iokit.h"

#include <stdio.h>
#include <unistd.h>

__attribute__((constructor)) static void name_interfaces(void)
{
    int r = net_name_interfaces();
    if (r)
        dprintf(1, "net: naming interfaces from configd: 0x%x\n", (unsigned)r);
    _exit(r ? 1 : 0);
}
