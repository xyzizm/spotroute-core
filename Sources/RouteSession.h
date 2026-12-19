#import <Foundation/Foundation.h>

#import "AudioRouter.h"
#import "CoreAudioHelpers.h"
#import "RouteHealth.h"

NS_ASSUME_NONNULL_BEGIN

@interface SRRouteSession : NSObject

@property (nonatomic, strong, nullable) SRAudioProcess *process;
@property (nonatomic, strong) SRAudioRouter *router;
@property (nonatomic, copy) NSString *desiredDeviceUID;
@property (nonatomic) float volume;
@property (nonatomic, getter=isMuted) BOOL muted;
@property (nonatomic, copy) NSArray<NSNumber *> *equalizerGains;
@property (nonatomic) BOOL equalizerBypassed;
/// Levels a nested row takes from its parent row (a tab from its browser, a process from its app):
/// parent volume multiplies, parent mute mutes, parent EQ applies while the own EQ is flat.
/// Neutral by default (1, NO, nil), so rows without a parent are unchanged.
@property (nonatomic) float inheritedVolume;
@property (nonatomic) BOOL inheritedMuted;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *inheritedEqualizerGains;
/// Feature gates (SpotRoute 0.15): a locked own volume refuses new attenuation but keeps playing the
/// level already in place (a lock must never make a source louder on its own); an override replaces
/// the own EQ curve. Saved values stay untouched, so they come back when the lock goes away.
@property (nonatomic) BOOL volumeLocked;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *equalizerOverride;
/// What the router plays with: own levels combined with the inherited ones.
@property (nonatomic, readonly) float outputVolume;
@property (nonatomic, readonly) BOOL outputMuted;
@property (nonatomic, readonly) NSArray<NSNumber *> *routerEqualizerGains;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *effectiveEqualizerGains;
@property (nonatomic) BOOL visualizerActive;
@property (nonatomic, strong, readonly) SRRouteRecoveryTracker *routeRecovery;
@property (nonatomic, strong, nullable) SRRouteHealthSnapshot *routeHealth;
@property (nonatomic, readonly) AudioDeviceID appliedDeviceID;

- (instancetype)initWithEqualizerGains:(NSArray<NSNumber *> *)equalizerGains;
- (BOOL)needsRouterWithNativeVolume:(BOOL)nativeVolume;
- (void)applyControlsWithNativeVolume:(BOOL)nativeVolume;
- (void)replaceRouter;
- (void)stopRouter;
- (void)markAppliedDeviceID:(AudioDeviceID)deviceID;
- (void)invalidateAppliedDevice;
- (void)stop;
- (void)updateHealthWithNeedsRoute:(BOOL)needsRoute
                    destinationAvailable:(BOOL)destinationAvailable
                           destinationUID:(NSString *)destinationUID
                                   reason:(NSString *)reason;

@end

NS_ASSUME_NONNULL_END
