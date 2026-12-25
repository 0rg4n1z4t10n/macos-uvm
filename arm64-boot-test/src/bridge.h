#pragma once
/* Carries each connection to a port of this Mac to a program of its own in the VM, over the agent's channel: its input and output are the connection.
 * REQUEST, which has to stay valid, is what the agent runs. The program must ignore SIGPIPE. */
int bridge_open(const char *request, int *port); /* the listening socket, or -1. Closing it ends the port */
void bridge_vm(const char *dir);                 /* whose VM: the folder of its vsock device */
