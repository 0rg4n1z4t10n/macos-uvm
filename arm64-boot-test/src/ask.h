#pragma once
/* Talks to the agent in the guest (vmm/guest/agent.c) through the vsock device's folder. */
/* Waits up to WAIT_MS for the guest to say that it is ready. 0 on success. */
int ask_listen(const char *dir, unsigned port);
int ask_ready(int listener, int wait_ms);
/* Runs a command in the guest: its exit status, or -1. Up to SIZE - 1 bytes of its output go to OUT. */
int ask_run(const char *dir, unsigned cid, unsigned port, const char *json, char *out, unsigned size, int wait_ms);
