#import "RouteSession.h"
#import <math.h>

@interface SRRouteSession ()
@property (nonatomic, strong, readwrite) SRRouteRecoveryTracker *routeRecovery;
@property (nonatomic) NSUInteger routeHealthSequence;
@property (nonatomic, readwrite) AudioDeviceID appliedDeviceID;
@end

@implementation SRRouteSession

- (instancetype)initWithEqualizerGains:(NSArray<NSNumber *> *)equalizerGains {
    self = [super init];
    if (self) {
        _router = [[SRAudioRouter alloc] init];
        _routeRecovery = [[SRRouteRecoveryTracker alloc] init];
        _desiredDeviceUID = @"";
        _volume = 1.0f;
        _inheritedVolume = 1.0f;
        _equalizerGains = [equalizerGains copy];
        _appliedDeviceID = kAudioObjectUnknown;
    }
    return self;
}

- (BOOL)needsRouterWithNativeVolume:(BOOL)nativeVolume {
    BOOL equalizerActive = NO;
    for (NSNumber *gain in self.effectiveEqualizerGains) {
        if (fabsf(gain.floatValue) >= 0.01f) {
            equalizerActive = YES;
            break;
        }
    }
    return self.desiredDeviceUID.length > 0
        || (!nativeVolume && self.volume < 0.999f)
        || self.isMuted
        || equalizerActive;
}

- (NSArray<NSNumber *> *)effectiveEqualizerGains {
    if (self.equalizerBypassed) return @[@0, @0, @0, @0, @0, @0, @0, @0, @0, @0];
    return self.equalizerOverride ?: self.equalizerGains;
}

- (float)outputVolume {
    // A lock never lifts an attenuation already in place (that would be a sudden jump in loudness):
    // it only refuses new attenuation (see SREngine setVolume:forSource:).
    return self.volume * fmaxf(0.0f, fminf(1.0f, self.inheritedVolume));
}

- (BOOL)outputMuted {
    return self.isMuted || self.inheritedMuted;
}

- (NSArray<NSNumber *> *)routerEqualizerGains {
    NSArray<NSNumber *> *own = self.effectiveEqualizerGains;
    BOOL ownActive = NO;
    for (NSNumber *gain in own) ownActive = ownActive || fabsf(gain.floatValue) > 0.01f;
    return (ownActive || self.inheritedEqualizerGains.count != own.count) ? own : self.inheritedEqualizerGains;
}

- (void)applyControlsWithNativeVolume:(BOOL)nativeVolume {
    // The source applies its own volume; only what it inherits (a tab under its browser row) stays here.
    self.router.volume = nativeVolume ? fmaxf(0.0f, fminf(1.0f, self.inheritedVolume)) : self.outputVolume;
    self.router.muted = self.outputMuted;
    self.router.equalizerGains = self.routerEqualizerGains;
    self.router.spectrumEnabled = self.visualizerActive;
}

- (void)replaceRouter {
    [self stopRouter];
    self.router = [[SRAudioRouter alloc] init];
    [self applyControlsWithNativeVolume:NO];
}

- (void)stopRouter {
    [self.router stop];
    self.appliedDeviceID = kAudioObjectUnknown;
}

- (void)markAppliedDeviceID:(AudioDeviceID)deviceID {
    self.appliedDeviceID = deviceID;
}

- (void)invalidateAppliedDevice {
    self.appliedDeviceID = kAudioObjectUnknown;
}

- (void)stop {
    [self.routeRecovery cancel];
    [self stopRouter];
}

- (void)updateHealthWithNeedsRoute:(BOOL)needsRoute
                    destinationAvailable:(BOOL)destinationAvailable
                           destinationUID:(NSString *)destinationUID
                                   reason:(NSString *)reason {
    SRRouteHealthPhase phase = SRRouteHealthResolvePhase(needsRoute,
                                                         self.router.isRunning
                                                             && self.appliedDeviceID != kAudioObjectUnknown,
                                                         destinationAvailable);
    self.routeHealthSequence += 1;
    self.routeHealth = [[SRRouteHealthSnapshot alloc]
                        initWithPhase:phase
                        reason:reason
                        destinationUID:destinationUID
                        retryAttempt:self.routeRecovery.attempt
                        sequence:self.routeHealthSequence];
}

@end
