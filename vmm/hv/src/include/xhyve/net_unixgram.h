#pragma once

/* A datagram socket connected to a user-space network switch such as gvproxy (-listen-vfkit unixgram://SERVER): one
 * Ethernet frame per datagram. The socket is bound at SERVER.vm; -1 and a message on failure. */
int net_unixgram_open(const char *server);
/* The same without the message, with errno set: for a switch that may not be there yet. */
int net_unixgram_try(const char *server);
