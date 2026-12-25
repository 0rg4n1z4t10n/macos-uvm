#pragma once
#import <Foundation/Foundation.h>

@interface VZMacOSRestoreImage : NSObject
@property (readonly, copy) NSURL *URL;
@property (readonly, copy) NSString *buildVersion;
@property (readonly) NSOperatingSystemVersion operatingSystemVersion;
+ (void)fetchLatestSupportedWithCompletionHandler:(void (^)(VZMacOSRestoreImage *, NSError *))h;
@end
