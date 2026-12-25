// What tools/apfs-volumes.c and vmm/hv use of CoreFoundation, written from its public documentation.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef const void *CFTypeRef;
typedef CFTypeRef CFPropertyListRef;
typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __CFString *CFStringRef;
typedef const struct __CFData *CFDataRef;
typedef struct __CFData *CFMutableDataRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef const struct __CFArray *CFArrayRef;
typedef struct __CFError *CFErrorRef;
typedef long CFIndex;
typedef unsigned long CFOptionFlags, CFTypeID;
typedef uint32_t CFStringEncoding;
typedef unsigned char Boolean;
typedef uint8_t UInt8;
typedef double CFTimeInterval;
typedef struct { CFIndex version; const void *(*retain)(CFAllocatorRef, const void *); } CFArrayCallBacks;

enum { kCFStringEncodingUTF8 = 0x08000100, kCFPropertyListImmutable = 0 };
#define CFSTR(text) ((CFStringRef)__builtin___CFStringMakeConstantString("" text ""))

CFTypeID CFGetTypeID(CFTypeRef);
CFTypeID CFStringGetTypeID(void);
CFTypeID CFDictionaryGetTypeID(void);
Boolean CFStringGetCString(CFStringRef, char *, CFIndex, CFStringEncoding);
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef, CFIndex);
void CFDataAppendBytes(CFMutableDataRef, const UInt8 *, CFIndex);
CFPropertyListRef CFPropertyListCreateWithData(CFAllocatorRef, CFDataRef, CFOptionFlags, CFIndex *, CFErrorRef *);
const void *CFDictionaryGetValue(CFDictionaryRef, const void *);
CFIndex CFArrayGetCount(CFArrayRef);
const void *CFArrayGetValueAtIndex(CFArrayRef, CFIndex);
extern const CFArrayCallBacks kCFTypeArrayCallBacks;
CFStringRef CFStringCreateWithFileSystemRepresentation(CFAllocatorRef, const char *);
CFArrayRef CFArrayCreate(CFAllocatorRef, const void **, CFIndex, const CFArrayCallBacks *);
void CFRelease(CFTypeRef);
