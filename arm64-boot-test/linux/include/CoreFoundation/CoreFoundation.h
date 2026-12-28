/* Our own declarations of what these programs call in Apple's frameworks, so that they compile without Apple's SDK: only names, types and values. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#define FRAMEWORK extern "C"
#else
#define FRAMEWORK extern
#endif

typedef const void *CFTypeRef;
typedef const struct __attribute__((objc_bridge(NSDictionary))) __CFDictionary *CFDictionaryRef;
typedef const struct __attribute__((objc_bridge(NSArray))) __CFArray *CFArrayRef;
typedef const struct __attribute__((objc_bridge(NSString))) __CFString *CFStringRef;
typedef const struct __attribute__((objc_bridge(NSNumber))) __CFBoolean *CFBooleanRef;
typedef double CFAbsoluteTime;
typedef unsigned long CFTypeID;

FRAMEWORK CFTypeRef CFRetain(CFTypeRef);
FRAMEWORK void CFRelease(CFTypeRef);
FRAMEWORK CFArrayRef CFArrayCreate(const void *allocator, const void **values, long count, const void *callbacks);
FRAMEWORK CFTypeID CFGetTypeID(CFTypeRef);
FRAMEWORK unsigned char CFEqual(CFTypeRef, CFTypeRef);
FRAMEWORK const CFBooleanRef kCFBooleanTrue, kCFBooleanFalse;
FRAMEWORK CFAbsoluteTime CFAbsoluteTimeGetCurrent(void);
enum { kCFRunLoopRunFinished = 1 };
FRAMEWORK const CFStringRef kCFRunLoopDefaultMode;
FRAMEWORK int32_t CFRunLoopRunInMode(CFStringRef mode, double seconds, unsigned char once);
