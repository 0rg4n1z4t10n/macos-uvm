#pragma once
/* What our files use of Apple's header, for compiling them on Linux. */
#include <CoreFoundation/CoreFoundation.h>
#include <stddef.h>

typedef struct dispatch_queue_s *dispatch_queue_t;
typedef struct dispatch_queue_attr_s *dispatch_queue_attr_t;
#define DISPATCH_QUEUE_SERIAL NULL
dispatch_queue_t dispatch_queue_create(const char *, dispatch_queue_attr_t);

typedef uint32_t FSEventStreamCreateFlags, FSEventStreamEventFlags;
typedef uint64_t FSEventStreamEventId;
typedef struct __FSEventStream *FSEventStreamRef;
typedef const struct __FSEventStream *ConstFSEventStreamRef;
typedef struct { CFIndex version; void *info; const void *(*retain)(const void *); } FSEventStreamContext;
typedef void (*FSEventStreamCallback)(ConstFSEventStreamRef, void *, size_t, void *, const FSEventStreamEventFlags *,
	const FSEventStreamEventId *);
enum {
	kFSEventStreamCreateFlagNoDefer = 2, kFSEventStreamCreateFlagWatchRoot = 4, kFSEventStreamCreateFlagIgnoreSelf = 8,
	kFSEventStreamCreateFlagFileEvents = 16,
	kFSEventStreamEventFlagMustScanSubDirs = 1, kFSEventStreamEventFlagRootChanged = 32,
};
#define kFSEventStreamEventIdSinceNow 0xffffffffffffffffull
FSEventStreamRef FSEventStreamCreate(CFAllocatorRef, FSEventStreamCallback, FSEventStreamContext *, CFArrayRef,
	FSEventStreamEventId, CFTimeInterval, FSEventStreamCreateFlags);
void FSEventStreamSetDispatchQueue(FSEventStreamRef, dispatch_queue_t);
bool FSEventStreamStart(FSEventStreamRef);
void FSEventStreamFlushSync(FSEventStreamRef);
