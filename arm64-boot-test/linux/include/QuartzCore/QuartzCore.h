#pragma once
#import <Foundation/Foundation.h>

@interface CALayer : NSObject
@property CGRect frame;
@property (strong) id contents;
@property BOOL masksToBounds;
@property CGFloat cornerRadius;
@property CGColorRef backgroundColor;
@property (copy) NSArray<CALayer *> *sublayers;
+ (instancetype)layer;
- (void)addSublayer:(CALayer *)l;
@end

@interface CATransaction : NSObject
@property (class) BOOL disableActions;
+ (void)begin;
+ (void)commit;
+ (void)flush;
@end
