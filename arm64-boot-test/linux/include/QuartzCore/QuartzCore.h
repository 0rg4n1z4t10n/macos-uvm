#pragma once
#import <Foundation/Foundation.h>

enum { kCALayerWidthSizable = 2, kCALayerHeightSizable = 16 };
@interface CALayer : NSObject
@property unsigned autoresizingMask;
@property (strong) CALayer *mask;
@property CGRect frame;
@property (strong) id contents;
@property BOOL masksToBounds;
@property CGFloat cornerRadius;
@property CGColorRef backgroundColor;
@property CGRect bounds;
@property CGPoint position;
@property (getter=isHidden) BOOL hidden;
@property float opacity;
- (void)removeFromSuperlayer;
- (void)addAnimation:(id)a forKey:(NSString *)k;
@property (copy) NSArray<CALayer *> *sublayers;
+ (instancetype)layer;
- (void)addSublayer:(CALayer *)l;
@end

typedef struct { CGFloat m[16]; } CATransform3D;
FRAMEWORK CATransform3D CATransform3DMakeRotation(CGFloat angle, CGFloat x, CGFloat y, CGFloat z);
@interface CAReplicatorLayer : CALayer
@property NSInteger instanceCount;
@property double instanceDelay;
@property CATransform3D instanceTransform;
@end
@class CABasicAnimation;
@interface CABasicAnimation : NSObject
@property (strong) id fromValue, toValue;
@property double duration;
@property float repeatCount;
+ (instancetype)animationWithKeyPath:(NSString *)p;
@end

@interface CATransaction : NSObject
@property (class) BOOL disableActions;
+ (void)begin;
+ (void)commit;
+ (void)flush;
@end
