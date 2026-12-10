#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, SRRouteHealthPhase) {
    SRRouteHealthPhaseInactive = 0,
    SRRouteHealthPhaseActive,
    SRRouteHealthPhaseRecovering,
    SRRouteHealthPhaseDestinationMissing,
};

FOUNDATION_EXPORT NSString * const SRRouteHealthReasonRoutingSuppressed;
FOUNDATION_EXPORT NSString * const SRRouteHealthReasonNotRequested;
FOUNDATION_EXPORT NSString * const SRRouteHealthReasonDestinationUnavailable;
FOUNDATION_EXPORT NSString * const SRRouteHealthReasonRunning;
FOUNDATION_EXPORT NSString * const SRRouteHealthReasonStartFailed;
FOUNDATION_EXPORT NSString * const SRRouteHealthReasonRouterStopped;

FOUNDATION_EXPORT SRRouteHealthPhase SRRouteHealthResolvePhase(BOOL needsRoute,
                                                               BOOL running,
                                                               BOOL destinationAvailable);
FOUNDATION_EXPORT BOOL SRRouteRecoveryShouldBegin(BOOL routingSuppressed,
                                                   BOOL needsRoute,
                                                   BOOL recoveryActive);
FOUNDATION_EXPORT BOOL SRBluetoothOutputShouldSuspend(BOOL bluetooth,
                                                      BOOL routeRunning,
                                                      BOOL outputActive,
                                                      BOOL audible,
                                                      NSTimeInterval quietDuration);
FOUNDATION_EXPORT BOOL SRBluetoothOutputShouldResume(BOOL bluetooth,
                                                     BOOL routeRunning,
                                                     BOOL outputActive,
                                                     BOOL audible);
FOUNDATION_EXPORT NSString *SRRouteHealthPhaseName(SRRouteHealthPhase phase);

@interface SRRouteHealthSnapshot : NSObject

@property (nonatomic, readonly) SRRouteHealthPhase phase;
@property (nonatomic, copy, readonly) NSString *reason;
@property (nonatomic, copy, readonly) NSString *destinationUID;
@property (nonatomic, readonly) NSUInteger retryAttempt;
@property (nonatomic, readonly) NSUInteger sequence;

- (instancetype)initWithPhase:(SRRouteHealthPhase)phase
                        reason:(NSString *)reason
                destinationUID:(NSString *)destinationUID
                  retryAttempt:(NSUInteger)retryAttempt
                      sequence:(NSUInteger)sequence;

@end

@interface SRRouteRecoveryTracker : NSObject

@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly) NSUInteger generation;
@property (nonatomic, readonly) NSUInteger attempt;

- (BOOL)beginIfAllowedWithRoutingSuppressed:(BOOL)routingSuppressed
                                  needsRoute:(BOOL)needsRoute;
- (void)cancel;
- (NSTimeInterval)nextDelay;
- (BOOL)isCurrentGeneration:(NSUInteger)generation;

@end

NS_ASSUME_NONNULL_END
