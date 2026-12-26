#pragma once
/* The host's end of the network card, whichever file emulates it. */
#include <stddef.h>
#include <sys/types.h>
#include "testvm.h"

extern int net_write_fails, net_read_fails;
/* vmnet reports a frame when it comes, and not again if it is left. */
extern int net_once;

struct vm_dev *net_add_device(void);
void net_send(const void *frame, size_t len);
/* A frame the guest sent, or -1. */
ssize_t net_recv(void *buf, size_t len);
/* Waits until the device has taken all frames. */
bool net_taken(void);
