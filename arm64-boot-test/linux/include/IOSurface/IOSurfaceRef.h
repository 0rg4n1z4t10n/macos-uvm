#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <mach/port.h>

typedef struct __attribute__((objc_bridge(id))) __IOSurface *IOSurfaceRef;
enum { kIOSurfaceLockReadOnly = 1 };
#pragma clang arc_cf_code_audited begin
FRAMEWORK const CFStringRef kIOSurfaceBytesPerElement, kIOSurfaceBytesPerRow, kIOSurfaceHeight, kIOSurfacePixelFormat, kIOSurfaceWidth;
FRAMEWORK IOSurfaceRef IOSurfaceCreate(CFDictionaryRef);
FRAMEWORK size_t IOSurfaceAlignProperty(CFStringRef, size_t);
FRAMEWORK unsigned char IOSurfaceIsInUse(IOSurfaceRef);
FRAMEWORK mach_port_t IOSurfaceCreateMachPort(IOSurfaceRef);
FRAMEWORK __attribute__((cf_returns_retained)) IOSurfaceRef IOSurfaceLookupFromMachPort(mach_port_t);
FRAMEWORK int IOSurfaceLock(IOSurfaceRef, uint32_t options, uint32_t *seed);
FRAMEWORK int IOSurfaceUnlock(IOSurfaceRef, uint32_t options, uint32_t *seed);
FRAMEWORK void *IOSurfaceGetBaseAddress(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetBytesPerRow(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetWidth(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetHeight(IOSurfaceRef);
#pragma clang arc_cf_code_audited end
