#import <Foundation/Foundation.h>

#import "AudioRouter.h"
#import "CoreAudioHelpers.h"
#import "RouteSession.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SRRouteApplyOutcome) {
    /// The running router already matches source, destination and device ID.
    SRRouteApplyOutcomeAlreadyCorrect = 0,
    /// A new router started and replaced the previous one (make-before-break).
    SRRouteApplyOutcomeStarted,
    /// The new router failed; the previous one is kept, silenced if its device is gone.
    SRRouteApplyOutcomeStartFailed,
    /// Destination is missing; the source is held in silence on a holding device.
    SRRouteApplyOutcomeHolding,
    /// Destination is missing and no holding router could be started.
    SRRouteApplyOutcomeHoldingFailed,
};

typedef SRAudioRouter * _Nonnull (^SRAudioRouterFactory)(void);

/// Control-plane owner of one route transition. No UI, no timers: it swaps the
/// session's router following the make-before-break and hold-in-silence rules, and
/// reports what happened so the caller can update health, recovery and wording.
@interface SRRouteCoordinator : NSObject

- (instancetype)initWithRouterFactory:(SRAudioRouterFactory)routerFactory NS_DESIGNATED_INITIALIZER;
- (instancetype)init;

- (SRRouteApplyOutcome)applySession:(SRRouteSession *)session
                        destination:(nullable SRDevice *)destination
                      holdingDevice:(nullable SRDevice *)holdingDevice
                       nativeVolume:(BOOL)nativeVolume
               destinationAvailable:(BOOL (^)(NSString *uid))destinationAvailable
                              error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
