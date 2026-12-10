#import <Foundation/Foundation.h>
#import "RouteHealth.h"

NS_ASSUME_NONNULL_BEGIN

/// `followsSystem`: no route is needed, so the app sounds exactly as macOS plays it.
/// Pure, user-facing wording for one application row. No UI, no Core Audio.
/// The row always reads as "what happens with this app's sound", never as an
/// engineering state such as "inactive".
FOUNDATION_EXPORT NSString *SRRouteStatusTitle(SRRouteHealthPhase phase,
                                               BOOL permissionPending,
                                               BOOL followsSystem,
                                               NSString * _Nullable destinationName,
                                               NSString * _Nullable flowTitle);

/// Footer line summarising all rows.
FOUNDATION_EXPORT NSString *SRRouteStatusSummary(NSUInteger active,
                                                 NSUInteger recovering,
                                                 NSUInteger missing,
                                                 BOOL permissionPending);

NS_ASSUME_NONNULL_END
