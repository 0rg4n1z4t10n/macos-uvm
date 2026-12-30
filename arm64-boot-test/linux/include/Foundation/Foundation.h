#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#ifndef NSIntegerMax
#define NSIntegerMax LONG_MAX
#endif
typedef double NSTimeInterval;
typedef unsigned short unichar;
typedef CGPoint NSPoint;
typedef CGSize NSSize;
typedef CGRect NSRect;
typedef struct { NSUInteger location, length; } NSRange;
typedef struct { NSInteger majorVersion, minorVersion, patchVersion; } NSOperatingSystemVersion;
typedef struct { unsigned long state; id __unsafe_unretained *itemsPtr; unsigned long *mutationsPtr; unsigned long extra[5]; } NSFastEnumerationState;
enum { NSCaseInsensitiveSearch = 1 };
static const NSInteger NSNotFound = 0x7fffffffffffffff;
static inline NSRange NSMakeRange(NSUInteger at, NSUInteger length) { return (NSRange){at, length}; }
static inline NSUInteger NSMaxRange(NSRange r) { return r.location + r.length; }
static inline NSPoint NSMakePoint(CGFloat x, CGFloat y) { return CGPointMake(x, y); }
static inline NSSize NSMakeSize(CGFloat w, CGFloat h) { return CGSizeMake(w, h); }
static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return CGRectMake(x, y, w, h); }
#undef MIN
#define MIN(a, b) ({ __typeof__(a) min_a = (a); __typeof__(b) min_b = (b); min_a < min_b ? min_a : min_b; })
#undef MAX
#define MAX(a, b) ({ __typeof__(a) max_a = (a); __typeof__(b) max_b = (b); max_a < max_b ? max_b : max_a; })
static inline CGFloat NSMidX(NSRect r) { return r.origin.x + r.size.width * 0.5; }
static inline CGFloat NSMidY(NSRect r) { return r.origin.y + r.size.height * 0.5; }
static inline CGFloat NSMinX(NSRect r) { return r.origin.x; }
static inline CGFloat NSMinY(NSRect r) { return r.origin.y; }
static inline CGFloat NSMaxX(NSRect r) { return r.origin.x + r.size.width; }
static inline CGFloat NSMaxY(NSRect r) { return r.origin.y + r.size.height; }

@class NSArray<Element>, NSCharacterSet, NSData, NSDate, NSDictionary<Key, Value>, NSError, NSFileHandle, NSMutableArray<Element>, NSMutableDictionary<Key, Value>, NSNumber, NSString, NSURL, NSURLResponse;

static inline id CFBridgingRelease(CFTypeRef __attribute__((cf_consumed)) o) { return (__bridge_transfer id)o; }
FRAMEWORK bool NSEqualRects(NSRect, NSRect);
FRAMEWORK NSString *NSStringFromRect(NSRect);
FRAMEWORK NSString *NSTemporaryDirectory(void);
FRAMEWORK NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSUInteger, NSUInteger, BOOL);
FRAMEWORK Class NSClassFromString(NSString *);
FRAMEWORK NSString *NSStringFromClass(Class);
@interface NSObject (KeyValues)
- (id)valueForKey:(NSString *)k;
- (id)valueForKeyPath:(NSString *)k;
@end
FRAMEWORK SEL NSSelectorFromString(NSString *);
enum { NSCachesDirectory = 13, NSApplicationSupportDirectory = 14, NSUserDomainMask = 1 };
enum { NSUTF8StringEncoding = 4, NSISOLatin1StringEncoding = 5, NSUTF16LittleEndianStringEncoding = 0x94000100 };
enum { NSRegularExpressionSearch = 1024, NSDataReadingMappedIfSafe = 1, NSDataBase64DecodingIgnoreUnknownCharacters = 1 };
enum { NSPropertyListMutableContainers = 1, NSPropertyListXMLFormat_v1_0 = 100, NSPropertyListBinaryFormat_v1_0 = 200 };
enum { NSURLRequestReloadIgnoringLocalCacheData = 1 };

@protocol NSCopying
@end
@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained [])o count:(NSUInteger)n;
@end

@interface NSObject (Foundation)
- (id)mutableCopy;
- (void)setValue:(id)v forKey:(NSString *)k;
@end

@interface NSString : NSObject <NSCopying>
@property (readonly) NSUInteger length;
@property (readonly) const char *UTF8String __attribute__((objc_returns_inner_pointer));
@property (readonly) const char *fileSystemRepresentation __attribute__((objc_returns_inner_pointer));
@property (readonly) long long longLongValue;
@property (readonly) double doubleValue;
@property (readonly) BOOL isAbsolutePath;
@property (readonly, copy) NSString *stringByDeletingLastPathComponent, *stringByDeletingPathExtension, *lastPathComponent, *pathExtension, *stringByRemovingPercentEncoding, *lowercaseString;
@property (readonly) int intValue;
@property (readonly) NSInteger integerValue;
+ (instancetype)stringWithString:(NSString *)s;
+ (instancetype)stringWithCharacters:(const unichar *)c length:(NSUInteger)n;
+ (instancetype)stringWithFormat:(NSString *)f, ... __attribute__((format(__NSString__, 1, 2)));
+ (instancetype)stringWithUTF8String:(const char *)s;
+ (instancetype)stringWithContentsOfFile:(NSString *)f encoding:(NSUInteger)c error:(NSError **)e;
- (instancetype)initWithData:(NSData *)d encoding:(NSUInteger)c;
- (instancetype)initWithBytes:(const void *)b length:(NSUInteger)n encoding:(NSUInteger)c;
- (unsigned short)characterAtIndex:(NSUInteger)i;
- (NSInteger)compare:(NSString *)s;
- (NSString *)stringByAppendingString:(NSString *)s;
- (NSString *)stringByAppendingFormat:(NSString *)f, ... __attribute__((format(__NSString__, 1, 2)));
- (NSString *)stringByAppendingPathComponent:(NSString *)s;
- (NSString *)stringByAppendingPathExtension:(NSString *)s;
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)c;
- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)c;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)a withString:(NSString *)b;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)a withString:(NSString *)b options:(NSUInteger)o range:(NSRange)r;
- (NSString *)substringFromIndex:(NSUInteger)i;
- (NSString *)substringToIndex:(NSUInteger)i;
- (NSArray<NSString *> *)componentsSeparatedByString:(NSString *)s;
- (NSRange)rangeOfString:(NSString *)s options:(NSUInteger)o;
- (NSRange)rangeOfString:(NSString *)s;
- (BOOL)hasPrefix:(NSString *)s;
- (BOOL)hasSuffix:(NSString *)s;
- (BOOL)containsString:(NSString *)s;
- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)c;
- (NSData *)dataUsingEncoding:(NSUInteger)c;
- (BOOL)writeToFile:(NSString *)f atomically:(BOOL)a encoding:(NSUInteger)c error:(NSError **)e;
@end

@interface NSMutableString : NSString
- (void)deleteCharactersInRange:(NSRange)r;
+ (instancetype)string;
- (void)appendString:(NSString *)s;
- (void)appendFormat:(NSString *)f, ... __attribute__((format(__NSString__, 1, 2)));
- (void)setString:(NSString *)s;
@end

@interface NSConstantString : NSString
@end

@interface NSNumber : NSObject <NSCopying>
@property (readonly) BOOL boolValue;
@property (readonly) int intValue;
@property (readonly) NSInteger integerValue;
@property (readonly) NSUInteger unsignedIntegerValue;
@property (readonly) double doubleValue;
@property (readonly) long long longLongValue;
@property (readonly) unsigned long long unsignedLongLongValue;
@property (readonly, copy) NSString *stringValue;
+ (NSNumber *)numberWithBool:(BOOL)v;
+ (NSNumber *)numberWithInteger:(NSInteger)v;
+ (NSNumber *)numberWithChar:(char)v;
+ (NSNumber *)numberWithUnsignedChar:(unsigned char)v;
+ (NSNumber *)numberWithShort:(short)v;
+ (NSNumber *)numberWithUnsignedShort:(unsigned short)v;
+ (NSNumber *)numberWithInt:(int)v;
+ (NSNumber *)numberWithUnsignedInt:(unsigned int)v;
+ (NSNumber *)numberWithLong:(long)v;
+ (NSNumber *)numberWithUnsignedLong:(unsigned long)v;
+ (NSNumber *)numberWithLongLong:(long long)v;
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)v;
+ (NSNumber *)numberWithUnsignedLongLong:(unsigned long long)v;
+ (NSNumber *)numberWithFloat:(float)v;
+ (NSNumber *)numberWithDouble:(double)v;
@end

@interface NSEnumerator<__covariant T> : NSObject <NSFastEnumeration>
@end

@interface NSArray<__covariant T> : NSObject <NSCopying, NSFastEnumeration>
- (NSUInteger)indexOfObject:(id)o;
@property (readonly) NSUInteger count;
@property (readonly) T firstObject, lastObject;
@property (readonly) NSEnumerator<T> *reverseObjectEnumerator;
+ (instancetype)array;
+ (instancetype)arrayWithObjects:(const T __unsafe_unretained [])o count:(NSUInteger)n;
- (T)objectAtIndexedSubscript:(NSUInteger)i;
- (BOOL)containsObject:(id)o;
- (NSArray<T> *)arrayByAddingObject:(T)o;
- (NSArray<T> *)subarrayWithRange:(NSRange)r;
- (NSArray<T> *)arrayByAddingObjectsFromArray:(NSArray<T> *)a;
- (NSArray<T> *)sortedArrayUsingSelector:(SEL)s;
- (NSString *)componentsJoinedByString:(NSString *)s;
@end

@interface NSMutableArray<T> : NSArray<T>
- (void)addObject:(T)o;
- (void)addObjectsFromArray:(NSArray<T> *)a;
- (void)removeLastObject;
- (void)insertObject:(T)o atIndex:(NSUInteger)i;
- (void)removeObjectAtIndex:(NSUInteger)i;
- (void)removeObjectsInRange:(NSRange)r;
@end

@interface NSDictionary<__covariant K, __covariant V> : NSObject <NSCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
@property (readonly, copy) NSArray<K> *allKeys;
- (NSArray<K> *)allKeysForObject:(V)o;
@property (readonly, copy) NSArray<V> *allValues;
+ (instancetype)dictionary;
+ (instancetype)dictionaryWithContentsOfFile:(NSString *)f;
+ (instancetype)dictionaryWithObjects:(const V __unsafe_unretained [])o forKeys:(const id<NSCopying> __unsafe_unretained [])k count:(NSUInteger)n;
- (V)objectForKeyedSubscript:(K)k;
@end
@interface NSDictionary (File)
@property (readonly) NSString *fileType;
@end

@interface NSMutableDictionary<K, V> : NSDictionary<K, V>
+ (instancetype)dictionaryWithDictionary:(NSDictionary<K, V> *)d;
- (void)setObject:(V)o forKeyedSubscript:(K<NSCopying>)k;
- (void)removeObjectForKey:(K)k;
- (void)addEntriesFromDictionary:(NSDictionary<K, V> *)d;
@end

@interface NSMutableSet<T> : NSObject <NSFastEnumeration>
@property (readonly, copy) NSArray<T> *allObjects;
- (void)removeAllObjects;
+ (instancetype)set;
- (void)addObject:(id)o;
- (BOOL)containsObject:(id)o;
+ (instancetype)setWithArray:(NSArray<T> *)a;
- (void)removeObject:(T)o;
@end
@interface NSHashTable<T> : NSObject <NSFastEnumeration>
+ (NSHashTable<T> *)weakObjectsHashTable;
- (void)addObject:(T)o;
@property (readonly) NSArray<T> *allObjects;
@end
@interface NSCountedSet<T> : NSMutableSet<T>
+ (instancetype)set;
- (void)addObject:(T)o;
- (NSUInteger)countForObject:(T)o;
@end

@interface NSIndexSet : NSObject
+ (instancetype)indexSetWithIndex:(NSUInteger)i;
@end
@interface NSData : NSObject
@property (readonly) NSUInteger length;
@property (readonly) const void *bytes __attribute__((objc_returns_inner_pointer));
+ (instancetype)data;
+ (instancetype)dataWithBytes:(const void *)b length:(NSUInteger)n;
+ (instancetype)dataWithBytesNoCopy:(void *)b length:(NSUInteger)n;
+ (instancetype)dataWithBytesNoCopy:(void *)b length:(NSUInteger)n freeWhenDone:(BOOL)f;
+ (instancetype)dataWithContentsOfFile:(NSString *)f;
+ (instancetype)dataWithContentsOfFile:(NSString *)f options:(NSUInteger)o error:(NSError **)e;
- (instancetype)initWithBase64EncodedString:(NSString *)s options:(NSUInteger)o;
- (NSString *)base64EncodedStringWithOptions:(NSUInteger)o;
- (NSData *)subdataWithRange:(NSRange)r;
- (BOOL)writeToFile:(NSString *)f atomically:(BOOL)a;
@end
@interface NSMutableData : NSData
@property (readonly) void *mutableBytes __attribute__((objc_returns_inner_pointer));
+ (instancetype)dataWithCapacity:(NSUInteger)n;
+ (instancetype)dataWithLength:(NSUInteger)n;
- (void)appendData:(NSData *)d;
- (void)appendBytes:(const void *)b length:(NSUInteger)n;
- (void)replaceBytesInRange:(NSRange)r withBytes:(const void *)b length:(NSUInteger)n;
- (void)increaseLengthBy:(NSUInteger)n;
@end

@interface NSCharacterSet : NSObject
@property (class, readonly, copy) NSCharacterSet *whitespaceCharacterSet, *whitespaceAndNewlineCharacterSet, *newlineCharacterSet, *URLPathAllowedCharacterSet;
@property (readonly, copy) NSCharacterSet *invertedSet;
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)s;
@end
@interface NSError : NSObject
@property (readonly) NSInteger code;
@property (readonly, copy) NSString *domain, *localizedDescription;
@end
@interface NSException : NSObject
@property (readonly, copy) NSString *reason;
@end
@interface NSDate : NSObject
@property (class, readonly, copy) NSDate *date;
@property (readonly) NSTimeInterval timeIntervalSince1970;
+ (instancetype)dateWithTimeIntervalSinceNow:(NSTimeInterval)t;
@end
@interface NSBundle : NSObject
+ (instancetype)bundleWithPath:(NSString *)path;
@property (readonly) NSString *executablePath;
@property (class, readonly, strong) NSBundle *mainBundle;
@property (readonly, copy) NSString *bundlePath;
@property (readonly, copy) NSDictionary *infoDictionary;
@end
@class NSTimer;
@interface NSRunLoop : NSObject
@property (class, readonly, strong) NSRunLoop *currentRunLoop;
- (void)runUntilDate:(NSDate *)d;
- (void)addTimer:(NSTimer *)t forMode:(NSString *)m;
@end
@interface NSURL : NSObject
@property (readonly, strong) NSNumber *port;
@property (readonly, copy) NSString *scheme, *host, *path, *absoluteString;
+ (NSURL *)URLWithString:(NSString *)s;
+ (NSURL *)fileURLWithPath:(NSString *)p;
@end

FRAMEWORK NSString *const NSFileTypeDirectory;
@interface NSDirectoryEnumerator<T> : NSEnumerator<T>
@property (readonly) NSArray *allObjects;
@property (readonly, copy) NSDictionary<NSString *, id> *fileAttributes;
@end
@interface NSFileManager : NSObject
- (BOOL)removeItemAtURL:(NSURL *)u error:(NSError **)e;
- (BOOL)copyItemAtURL:(NSURL *)a toURL:(NSURL *)b error:(NSError **)e;
@property (readonly, copy) NSString *currentDirectoryPath;
@property (class, readonly, strong) NSFileManager *defaultManager;
- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)p error:(NSError **)e;
- (NSDirectoryEnumerator<NSString *> *)enumeratorAtPath:(NSString *)p;
- (NSArray<NSString *> *)subpathsAtPath:(NSString *)p;
- (BOOL)fileExistsAtPath:(NSString *)p;
- (BOOL)fileExistsAtPath:(NSString *)p isDirectory:(BOOL *)d;
- (BOOL)isReadableFileAtPath:(NSString *)p;
- (BOOL)createDirectoryAtPath:(NSString *)p withIntermediateDirectories:(BOOL)i attributes:(NSDictionary *)a error:(NSError **)e;
- (BOOL)createFileAtPath:(NSString *)p contents:(NSData *)d attributes:(NSDictionary *)a;
- (BOOL)copyItemAtPath:(NSString *)a toPath:(NSString *)b error:(NSError **)e;
- (BOOL)removeItemAtPath:(NSString *)p error:(NSError **)e;
@end
@interface NSFileHandle : NSObject
@property (copy) void (^readabilityHandler)(NSFileHandle *);
@property (readonly, copy) NSData *availableData;
+ (instancetype)fileHandleForWritingAtPath:(NSString *)p;
- (NSData *)readDataToEndOfFile;
- (void)writeData:(NSData *)d;
- (void)closeFile;
@property (readonly) int fileDescriptor;
@end
@interface NSPipe : NSObject
@property (readonly, strong) NSFileHandle *fileHandleForReading, *fileHandleForWriting;
+ (NSPipe *)pipe;
@end
@interface NSTask : NSObject
@property (copy) NSURL *executableURL;
@property (copy) NSArray<NSString *> *arguments;
@property (copy) NSDictionary<NSString *, NSString *> *environment;
@property (strong) id standardInput, standardOutput, standardError;
@property (readonly) int processIdentifier, terminationStatus;
@property (readonly, getter=isRunning) BOOL running;
@property (copy) void (^terminationHandler)(NSTask *);
- (BOOL)launchAndReturnError:(out NSError **)e;
- (void)waitUntilExit;
- (void)terminate;
@end
enum { NSDateFormatterNoStyle = 0, NSDateFormatterShortStyle = 1 };
@interface NSDateFormatter : NSObject
+ (NSString *)localizedStringFromDate:(NSDate *)d dateStyle:(NSUInteger)a timeStyle:(NSUInteger)b;
@end
enum { NSActivityUserInitiatedAllowingIdleSystemSleep = 0x00EFFFFF };
@interface NSProcessInfo : NSObject
@property (class, readonly, strong) NSProcessInfo *processInfo;
@property (readonly, copy) NSDictionary<NSString *, NSString *> *environment;
@property (readonly, copy) NSArray<NSString *> *arguments;
@property (readonly) unsigned long long physicalMemory;
@property (readonly) NSOperatingSystemVersion operatingSystemVersion;
@property (readonly, copy) NSString *operatingSystemVersionString;
- (id)beginActivityWithOptions:(uint64_t)o reason:(NSString *)why;
@end
@interface NSRegularExpression : NSObject
+ (NSRegularExpression *)regularExpressionWithPattern:(NSString *)p options:(NSUInteger)o error:(NSError **)e;
- (id)firstMatchInString:(NSString *)s options:(NSUInteger)o range:(NSRange)r;
- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range withTemplate:(NSString *)with;
@end
@interface NSPropertyListSerialization : NSObject
+ (id)propertyListWithData:(NSData *)d options:(NSUInteger)o format:(NSUInteger *)f error:(NSError **)e;
+ (NSData *)dataWithPropertyList:(id)p format:(NSUInteger)f options:(NSUInteger)o error:(NSError **)e;
@end
@interface NSJSONSerialization : NSObject
+ (NSData *)dataWithJSONObject:(id)o options:(NSUInteger)w error:(NSError **)e;
+ (id)JSONObjectWithData:(NSData *)d options:(NSUInteger)o error:(NSError **)e;
@end

@interface NSURLResponse : NSObject
@property (readonly) long long expectedContentLength;
@end
@interface NSHTTPURLResponse : NSURLResponse
@property (readonly) NSInteger statusCode;
@end
@interface NSMutableURLRequest : NSObject
@property (copy) NSString *HTTPMethod;
@property NSUInteger cachePolicy;
+ (instancetype)requestWithURL:(NSURL *)u;
- (void)setValue:(NSString *)v forHTTPHeaderField:(NSString *)f;
@end
@interface NSURLSessionDataTask : NSObject
- (void)resume;
@end
@interface NSURLSessionConfiguration : NSObject
@property (class, readonly, strong) NSURLSessionConfiguration *ephemeralSessionConfiguration;
@property (copy) NSDictionary *connectionProxyDictionary;
@end
@interface NSURLSession : NSObject
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c;
@property (class, readonly, strong) NSURLSession *sharedSession;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSMutableURLRequest *)r completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))h;
@end
typedef uint32_t AEEventID;
enum { kCoreEventClass = 'aevt', kAEReopenApplication = 'rapp', kAEQuitApplication = 'quit', kAEOpenDocuments = 'odoc', keyDirectObject = '----', kAutoGenerateReturnID = -1, kAnyTransactionID = 0, errAETimeout = -1712, userCanceledErr = -128 };
enum { NSAppleEventSendWaitForReply = 3 };
@interface NSAppleEventDescriptor : NSObject
+ (instancetype)descriptorWithProcessIdentifier:(pid_t)p;
+ (instancetype)descriptorWithFileURL:(NSURL *)u;
- (void)setParamDescriptor:(NSAppleEventDescriptor *)d forKeyword:(uint32_t)k;
+ (instancetype)appleEventWithEventClass:(uint32_t)c eventID:(uint32_t)e targetDescriptor:(NSAppleEventDescriptor *)t returnID:(int16_t)r transactionID:(int32_t)n;
- (NSAppleEventDescriptor *)sendEventWithOptions:(unsigned long)o timeout:(double)t error:(NSError **)e;
@end

@interface NSNotification : NSObject
@property (readonly, strong) id object;
@end
@interface NSNotificationCenter : NSObject
- (void)postNotificationName:(NSString *)n object:(id)o;
@property (class, readonly, strong) NSNotificationCenter *defaultCenter;
- (id)addObserverForName:(NSString *)n object:(id)o queue:(id)q usingBlock:(void (^)(NSNotification *n))b;
@end
FRAMEWORK NSString *NSHomeDirectory(void);
@interface NSUserDefaults : NSObject
@property (class, readonly, strong) NSUserDefaults *standardUserDefaults;
- (instancetype)initWithSuiteName:(NSString *)n;
- (BOOL)boolForKey:(NSString *)k;
- (void)setBool:(BOOL)b forKey:(NSString *)k;
- (NSString *)stringForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)k;
- (void)setInteger:(NSInteger)v forKey:(NSString *)k;
- (void)setObject:(id)v forKey:(NSString *)k;
- (NSArray<NSString *> *)stringArrayForKey:(NSString *)k;
@end
typedef NSString *NSNotificationName;
@interface NSTimer : NSObject
+ (NSTimer *)scheduledTimerWithTimeInterval:(double)s repeats:(BOOL)r block:(void (^)(NSTimer *))b;
+ (NSTimer *)timerWithTimeInterval:(double)s repeats:(BOOL)r block:(void (^)(NSTimer *))b;
- (void)invalidate;
@end
