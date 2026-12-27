#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef struct __attribute__((objc_bridge(id))) __IOSurface *IOSurfaceRef;
enum { kIOSurfaceLockReadOnly = 1 };
#pragma clang arc_cf_code_audited begin
FRAMEWORK const CFStringRef kIOSurfaceBytesPerElement, kIOSurfaceBytesPerRow, kIOSurfaceHeight, kIOSurfacePixelFormat, kIOSurfaceWidth;
FRAMEWORK IOSurfaceRef IOSurfaceCreate(CFDictionaryRef);
FRAMEWORK size_t IOSurfaceAlignProperty(CFStringRef, size_t);
FRAMEWORK unsigned char IOSurfaceIsInUse(IOSurfaceRef);
FRAMEWORK int IOSurfaceLock(IOSurfaceRef, uint32_t options, uint32_t *seed);
FRAMEWORK int IOSurfaceUnlock(IOSurfaceRef, uint32_t options, uint32_t *seed);
FRAMEWORK void *IOSurfaceGetBaseAddress(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetBytesPerRow(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetWidth(IOSurfaceRef);
FRAMEWORK size_t IOSurfaceGetHeight(IOSurfaceRef);
#pragma clang arc_cf_code_audited end
