#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, SRRouteOutputAction) {
    SRRouteOutputActionNone = 0,
    SRRouteOutputActionSuspend,
    SRRouteOutputActionResume,
};

@interface SRRouteActivitySnapshot : NSObject
@property (nonatomic, readonly) uint64_t capturedFrames;
@property (nonatomic, readonly) uint64_t renderedFrames;
@property (nonatomic, readonly) NSTimeInterval quietSince;
@property (nonatomic, readonly, getter=isSourceAudible) BOOL sourceAudible;
@property (nonatomic, readonly) SRRouteOutputAction outputAction;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *detail;
@end

FOUNDATION_EXPORT SRRouteActivitySnapshot *SRRouteActivityEvaluate(
    BOOL bluetooth, BOOL routeRunning, BOOL outputActive, BOOL muted,
    BOOL outputSuppressed, float volume,
    NSDictionary<NSString *, NSNumber *> *flowStatistics,
    uint64_t previousCapturedFrames, uint64_t previousRenderedFrames,
    NSTimeInterval previousQuietSince, NSTimeInterval now);

NS_ASSUME_NONNULL_END
