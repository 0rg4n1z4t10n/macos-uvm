#pragma once
/* What our files use of Apple's header, for compiling them on Linux. */
#include <stdbool.h>
#include <stdint.h>

typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __CFString *CFStringRef;
typedef const struct __CFArray *CFArrayRef;
typedef long CFIndex;
typedef double CFTimeInterval;
typedef struct { CFIndex version; const void *(*retain)(CFAllocatorRef, const void *); } CFArrayCallBacks;
extern const CFArrayCallBacks kCFTypeArrayCallBacks;
CFStringRef CFStringCreateWithFileSystemRepresentation(CFAllocatorRef, const char *);
CFArrayRef CFArrayCreate(CFAllocatorRef, const void **, CFIndex, const CFArrayCallBacks *);
void CFRelease(const void *);
