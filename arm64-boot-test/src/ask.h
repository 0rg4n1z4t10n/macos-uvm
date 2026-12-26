#pragma once
/* Talks to the agent in the guest (vmm/guest/agent.c) through the vsock device's folder. */
/* Waits up to WAIT_MS for the guest to say that it is ready. 0 on success. */
int ask_listen(const char *dir, unsigned port);
int ask_ready(int listener, int wait_ms);
/* Runs a command in the guest: its exit status, or -1. Up to SIZE - 1 bytes of its output go to OUT. */
int ask_run(const char *dir, unsigned cid, unsigned port, const char *json, char *out, unsigned size, int wait_ms);
/* One command with its input and output as they come. ask_next gives the kind of the next piece and its length, -1 when
 * the connection is lost. ASK_EXIT is the last piece: the connection may stay open after it. */
enum { ASK_STDOUT = 4, ASK_STDERR = 5, ASK_EXIT = 6 };
int ask_open(const char *dir, unsigned cid, unsigned port, const char *json);
int ask_next(int fd, char *kind, char *data, unsigned size);
int ask_send(int fd, const char *data, unsigned len);
