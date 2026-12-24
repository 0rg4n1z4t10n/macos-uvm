#pragma once
#include <stdint.h>

int init_main(int argc, char **argv);
int agent_main(int argc, char **argv);
int net_main(int argc, char **argv);
int dns_main(int argc, char **argv);
int disks_main(int argc, char **argv);

/* The process that ran a service before launchd did. */
#define RUN_PID "/private/var/run/uvm-%s.pid"
