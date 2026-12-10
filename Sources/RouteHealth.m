#import "RouteHealth.h"

NSString * const SRRouteHealthReasonRoutingSuppressed = @"routing-suppressed";
NSString * const SRRouteHealthReasonNotRequested = @"not-requested";
NSString * const SRRouteHealthReasonDestinationUnavailable = @"destination-unavailable";
NSString * const SRRouteHealthReasonRunning = @"running";
NSString * const SRRouteHealthReasonStartFailed = @"start-failed";
NSString * const SRRouteHealthReasonRouterStopped = @"router-stopped";

SRRouteHealthPhase SRRouteHealthResolvePhase(BOOL needsRoute,
                                             BOOL running,
                                             BOOL destinationAvailable) {
    if (!needsRoute) {
        return SRRouteHealthPhaseInactive;
    }
    if (!destinationAvailable) {
        return SRRouteHealthPhaseDestinationMissing;
    }
    if (running) {
        return SRRouteHealthPhaseActive;
    }
    return SRRouteHealthPhaseRecovering;
}

BOOL SRRouteRecoveryShouldBegin(BOOL routingSuppressed,
                                BOOL needsRoute,
                                BOOL recoveryActive) {
    return !routingSuppressed && needsRoute && !recoveryActive;
}

BOOL SRBluetoothOutputShouldSuspend(BOOL bluetooth,
                                    BOOL routeRunning,
                                    BOOL outputActive,
                                    BOOL audible,
                                    NSTimeInterval quietDuration) {
    return bluetooth && routeRunning && outputActive && !audible && quietDuration >= 1.5;
}

BOOL SRBluetoothOutputShouldResume(BOOL bluetooth,
                                   BOOL routeRunning,
                                   BOOL outputActive,
                                   BOOL audible) {
    return bluetooth && routeRunning && !outputActive && audible;
}

NSString *SRRouteHealthPhaseName(SRRouteHealthPhase phase) {
    switch (phase) {
        case SRRouteHealthPhaseInactive:
            return @"inactive";
        case SRRouteHealthPhaseActive:
            return @"active";
        case SRRouteHealthPhaseRecovering:
            return @"recovering";
        case SRRouteHealthPhaseDestinationMissing:
            return @"destination-missing";
    }
    return @"inactive";
}

@implementation SRRouteHealthSnapshot

- (instancetype)initWithPhase:(SRRouteHealthPhase)phase
                        reason:(NSString *)reason
                destinationUID:(NSString *)destinationUID
                  retryAttempt:(NSUInteger)retryAttempt
                      sequence:(NSUInteger)sequence {
    self = [super init];
    if (self) {
        _phase = phase;
        _reason = [reason copy];
        _destinationUID = [destinationUID copy];
        _retryAttempt = retryAttempt;
        _sequence = sequence;
    }
    return self;
}

@end

@interface SRRouteRecoveryTracker ()
@property (nonatomic, readwrite, getter=isActive) BOOL active;
@property (nonatomic, readwrite) NSUInteger generation;
@property (nonatomic, readwrite) NSUInteger attempt;
@end

@implementation SRRouteRecoveryTracker

- (BOOL)beginIfAllowedWithRoutingSuppressed:(BOOL)routingSuppressed
                                  needsRoute:(BOOL)needsRoute {
    if (!SRRouteRecoveryShouldBegin(routingSuppressed, needsRoute, self.isActive)) {
        return NO;
    }
    self.active = YES;
    self.attempt = 0;
    self.generation += 1;
    return YES;
}

- (void)cancel {
    self.active = NO;
    self.attempt = 0;
    self.generation += 1;
}

- (NSTimeInterval)nextDelay {
    static const NSTimeInterval delays[] = {0.25, 0.5, 1.0, 2.0, 4.0, 5.0};
    const NSUInteger delayCount = sizeof(delays) / sizeof(delays[0]);
    NSUInteger index = MIN(self.attempt, delayCount - 1);
    if (self.attempt < delayCount) {
        self.attempt += 1;
    }
    return delays[index];
}

- (BOOL)isCurrentGeneration:(NSUInteger)generation {
    return self.isActive && self.generation == generation;
}

@end
