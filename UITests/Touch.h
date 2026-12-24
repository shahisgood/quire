#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// One finger, from landing to lifting: where it is and when, in points and in seconds from the
/// start of the performance it's part of.
@interface QTFinger : NSObject
+ (instancetype)downAt:(CGPoint)point time:(double)time;
- (void)moveTo:(CGPoint)point time:(double)time;
- (void)liftAt:(double)time;
@end

/// Plays fingers on the screen with exact timing. XCUITest's own `tap()` waits for the app to come
/// to rest before every touch, so it can never land one in the middle of a move, which is just
/// where a person does. This hands the whole performance over at once instead, through the same
/// synthesizer XCUITest uses, reached at run time since it isn't in the public headers.
@interface QTPlayer : NSObject
+ (BOOL)play:(NSArray<QTFinger *> *)fingers name:(NSString *)name error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
