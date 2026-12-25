#pragma once
#include <stdbool.h>
#include <stdint.h>

int init_main(int argc, char **argv);
int agent_main(int argc, char **argv);
int net_main(int argc, char **argv);
void net_loopback_up(void);
int dns_main(int argc, char **argv);
int dns_listen(void);
extern int dns_listener;
int disks_main(int argc, char **argv);
int writable_main(int argc, char **argv);
/* Returns an errno. */
int writable(const char *folder);
/* Repairs the system disk if it was in use when the VM last ended. False if it can't. */
bool system_disk_check(void);
#define CHECK_LOG "/private/var/run/uvm-fsck.txt"
int share_main(int argc, char **argv);

/* layers.c */
int layer_found(const char *mounted);
void layers_wait(int count, uint64_t start);
char *layers_path(const char *rest);
void layers_load_services(void);
bool signature_wait(void);

#define FIRST_COMMAND "/private/var/run/uvm-first-command"
/* Apple's libraries, and the file that says that the kernel has the whole signature of them, where it comes in two parts (pid1.c). */
#define CACHE "/System/Library/dyld/dyld_shared_cache_x86_64"
#define SIGNED "/private/var/run/uvm-signed"
/* The process that ran a service before launchd did. */
#define RUN_PID "/private/var/run/uvm-%s.pid"

/* uvm-init, as the child of pid1.c, ends with this for process 1 to become launchd. */
#define EXIT_FOR_LAUNCHD 77
