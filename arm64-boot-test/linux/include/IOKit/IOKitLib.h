#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>

typedef mach_port_t io_object_t, io_service_t, io_registry_entry_t;
FRAMEWORK CFDictionaryRef IOServiceMatching(const char *);
FRAMEWORK io_service_t IOServiceGetMatchingService(mach_port_t, CFDictionaryRef);
FRAMEWORK CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t, CFStringRef, const void *, uint32_t);
FRAMEWORK kern_return_t IOObjectRelease(io_object_t);
