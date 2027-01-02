/*
 * What the devices that both VMMs build do differently, for Intel's VMM (this file) and Apple silicon's (arm64-boot-test/pci/xhyve/uvm_target.h),
 * which comes first on that build's include path.
 */
#pragma once

#include <xhyve/support/misc.h> /* uvm_guest_written() */
#include <xhyve/firmware/kcboot.h>

/* A device's own thread starts. */
static inline void uvm_device_thread(void) { }

/* The guest opened a connection to the host. */
static inline void uvm_guest_called(void) { kcboot_guest_called(); }
