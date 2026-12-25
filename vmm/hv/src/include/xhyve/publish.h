#pragma once

#include <stdint.h>

/* Publishes TCP ports of the guest on the host (publish.c). */

/* [IP:]HOSTPORT:GUESTPORT[/tcp]. NULL, or what is wrong with it. */
const char *publish_add(const char *spec);
/* How many ports were asked for. */
int publish_count(void);
/* Takes the ports and names each on stderr. -1, with a message there, if one can't be had. */
int publish_listen(void);
/* Starts to serve them; vsock_dir is the virtio-sock device's folder. */
int publish_start(const char *vsock_dir, uint32_t guest_cid);
