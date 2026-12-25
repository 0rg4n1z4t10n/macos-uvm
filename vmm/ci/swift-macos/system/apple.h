// What system.m uses of Foundation and Security.
#pragma once
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#define FRAMEWORK extern __attribute__((visibility("default")))
typedef double NSTimeInterval;
typedef const void *CFTypeRef;
typedef const struct __CFString *CFStringRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef const struct __CFBoolean *CFBooleanRef;
typedef int OSStatus;
typedef struct { NSUInteger location, length; } NSRange;

@protocol NSFastEnumeration
@end
@interface NSString : NSObject
+ (instancetype)stringWithUTF8String:(const char *)s;
- (const char *)UTF8String;
@end
@interface NSData : NSObject
+ (instancetype)dataWithBytes:(const void *)b length:(NSUInteger)n;
- (const void *)bytes;
- (NSUInteger)length;
- (void)enumerateByteRangesUsingBlock:(void (^)(const void *bytes, NSRange range, BOOL *stop))block;
@end
@interface NSArray<Element> : NSObject
- (NSUInteger)count;
- (Element)objectAtIndexedSubscript:(NSUInteger)i;
@end
@interface NSDictionary<Key, Value> : NSObject
+ (instancetype)dictionaryWithObjects:(const id __unsafe_unretained [])o forKeys:(const id __unsafe_unretained [])k count:(NSUInteger)n;
- (Value)objectForKeyedSubscript:(Key)k;
- (NSArray<Key> *)allKeys;
@end
@interface NSURL : NSObject
+ (instancetype)URLWithString:(NSString *)s;
- (NSString *)absoluteString;
@end
@interface NSError : NSObject
- (NSInteger)code;
- (NSString *)localizedDescription;
@end
@interface NSURLRequest : NSObject
- (id)mutableCopy;
- (NSURL *)URL;
- (NSString *)HTTPMethod;
- (NSDictionary<NSString *, NSString *> *)allHTTPHeaderFields;
@end
@interface NSMutableURLRequest : NSURLRequest
+ (instancetype)requestWithURL:(NSURL *)u;
- (void)setURL:(NSURL *)u;
- (void)setHTTPMethod:(NSString *)m;
- (void)setHTTPBody:(NSData *)b;
- (void)setTimeoutInterval:(NSTimeInterval)t;
- (void)setValue:(NSString *)v forHTTPHeaderField:(NSString *)f;
@end
@interface NSURLResponse : NSObject
- (NSURL *)URL;
@end
@interface NSHTTPURLResponse : NSURLResponse
- (NSInteger)statusCode;
- (NSDictionary<NSString *, NSString *> *)allHeaderFields;
@end
@interface NSURLSessionConfiguration : NSObject
+ (NSURLSessionConfiguration *)ephemeralSessionConfiguration;
- (void)setTimeoutIntervalForRequest:(NSTimeInterval)t;
- (void)setTimeoutIntervalForResource:(NSTimeInterval)t;
- (void)setHTTPMaximumConnectionsPerHost:(NSInteger)n;
- (void)setHTTPShouldSetCookies:(BOOL)b;
- (void)setHTTPCookieStorage:(id)s;
@end
@interface NSURLSessionTask : NSObject
- (void)resume;
- (void)cancel;
@end
@interface NSURLSession : NSObject
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c delegate:(id)d delegateQueue:(id)q;
- (NSURLSessionTask *)dataTaskWithRequest:(NSURLRequest *)r;
- (void)finishTasksAndInvalidate;
- (void)invalidateAndCancel;
@end

FRAMEWORK const CFBooleanRef kCFBooleanTrue;
FRAMEWORK const CFStringRef kSecClass, kSecClassInternetPassword, kSecAttrServer, kSecAttrLabel, kSecAttrAccount, kSecValueData, kSecReturnAttributes, kSecReturnData;
FRAMEWORK OSStatus SecItemAdd(CFDictionaryRef, CFTypeRef *);
FRAMEWORK OSStatus SecItemCopyMatching(CFDictionaryRef, CFTypeRef *);
FRAMEWORK OSStatus SecItemDelete(CFDictionaryRef);
