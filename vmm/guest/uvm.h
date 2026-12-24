#pragma once
#include <stdint.h>

int init_main(int argc, char **argv);
int agent_main(int argc, char **argv);
int net_main(int argc, char **argv);
int dns_main(int argc, char **argv);
int dns_listen(void);
extern int dns_listener;
int disks_main(int argc, char **argv);

/* The process that ran a service before launchd did. */
#define FIRST_COMMAND "/private/var/run/uvm-first-command"
#define RUN_PID "/private/var/run/uvm-%s.pid"

/* uvm-init, as the child of pid1.c, ends with this for process 1 to become launchd. */
#define EXIT_FOR_LAUNCHD 77
