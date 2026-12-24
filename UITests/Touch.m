#import "Touch.h"
#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>

@protocol QTPath <NSObject>
- (id)initForTouchAtPoint:(CGPoint)point offset:(double)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(double)offset;
- (void)liftUpAtOffset:(double)offset;
@end

@protocol QTRecord <NSObject>
- (id)initWithName:(NSString *)name interfaceOrientation:(UIInterfaceOrientation)orientation;
- (void)addPointerEventPath:(id)path;
@end

@protocol QTSynthesizer <NSObject>
- (id)synthesizeEvent:(id)event completion:(void (^)(BOOL, NSError *_Nullable))completion;
@end

@protocol QTDevice <NSObject>
- (id)eventSynthesizer;
@end

@interface QTFinger ()
@property (nonatomic, strong) id<QTPath> path;
@end

@implementation QTFinger

+ (instancetype)downAt:(CGPoint)point time:(double)time {
    QTFinger *finger = [QTFinger new];
    Class path = NSClassFromString(@"XCPointerEventPath");
    finger.path = [(id<QTPath>)[path alloc] initForTouchAtPoint:point offset:time];
    return finger;
}

- (void)moveTo:(CGPoint)point time:(double)time { [self.path moveToPoint:point atOffset:time]; }
- (void)liftAt:(double)time { [self.path liftUpAtOffset:time]; }

@end

@implementation QTPlayer

+ (BOOL)play:(NSArray<QTFinger *> *)fingers name:(NSString *)name error:(NSError **)error {
    Class recordClass = NSClassFromString(@"XCSynthesizedEventRecord");
    id<QTRecord> record = [(id<QTRecord>)[recordClass alloc] initWithName:name interfaceOrientation:UIInterfaceOrientationPortrait];
    for (QTFinger *finger in fingers) { [record addPointerEventPath:finger.path]; }
    id<QTSynthesizer> synthesizer = [(id<QTDevice>)XCUIDevice.sharedDevice eventSynthesizer];
    if (!record || !synthesizer) {
        if (error) *error = [NSError errorWithDomain:@"QTPlayer" code:1 userInfo:@{NSLocalizedDescriptionKey: @"The event synthesizer isn't there"}];
        return NO;
    }
    __block BOOL done = NO;
    __block BOOL played = NO;
    __block NSError *failure = nil;
    [synthesizer synthesizeEvent:record completion:^(BOOL ok, NSError *e) {
        played = ok;
        failure = e;
        done = YES;
    }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:30];
    while (!done && limit.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    if (error) *error = failure;
    return done && played;
}

@end
