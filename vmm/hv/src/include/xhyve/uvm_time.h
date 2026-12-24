#pragma once

#include <stdint.h>

/*
 * Boot timeline on stderr, "uvm-time: <ms> <event>" lines, with
 * UVM_VMM_TIMELINE=1. The clock starts with the process, or at UVM_T0 (epoch
 * seconds) when that is set. The other functions may only be called when
 * uvm_timeline is not 0, except uvm_time_init() and uvm_time_ports().
 */
extern int uvm_timeline;

enum uvm_segment { UVM_SEG_HOST, UVM_SEG_GUEST, UVM_SEG_IDLE, UVM_NSEGMENTS };

void uvm_time_init(void);
void uvm_time_ports(void);
void uvm_time_event(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void uvm_time_first_run(void);

/* For vCPU 0, on its own thread. */
void uvm_time_segment(enum uvm_segment seg);
void uvm_time_exit(uint32_t reason);
void uvm_time_io(uint16_t port);
void uvm_time_mem(uint64_t gpa, int ram);
void uvm_time_disk(uint64_t bytes, uint64_t ticks);
