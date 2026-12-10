#import "RouteCoordinator.h"

@interface SRRouteCoordinator ()
@property (nonatomic, copy) SRAudioRouterFactory routerFactory;
@end

/// Starts a router for a process tap or, for a stream source, a stream route whose feed the
/// source writes into from then on.
static BOOL SRStartRouter(SRAudioRouter *router, SRAudioProcess *process, SRDevice *device, NSError **error) {
    if (process.stream != nil) {
        SRStreamFeed *feed = [router startStreamWithSourceName:process.name
                                                    sampleRate:process.stream.streamSampleRate
                                                        device:device
                                                         error:error];
        if (feed == nil) return NO;
        [process.stream attachFeed:feed];
        return YES;
    }
    return [router startWithProcessObjectIDs:process.objectIDs sourceName:process.name device:device error:error];
}

@implementation SRRouteCoordinator

- (instancetype)initWithRouterFactory:(SRAudioRouterFactory)routerFactory {
    self = [super init];
    if (self) {
        _routerFactory = [routerFactory copy];
    }
    return self;
}

- (instancetype)init {
    return [self initWithRouterFactory:^SRAudioRouter *{
        return [[SRAudioRouter alloc] init];
    }];
}

- (SRRouteApplyOutcome)applySession:(SRRouteSession *)session
                        destination:(SRDevice *)destination
                      holdingDevice:(SRDevice *)holdingDevice
                       nativeVolume:(BOOL)nativeVolume
               destinationAvailable:(BOOL (^)(NSString *uid))destinationAvailable
                              error:(NSError **)error {
    SRAudioProcess *process = session.process;
    if (destination == nil) {
        // Never fall back to Mac speakers: keep the source captured but silent.
        session.router.outputSuppressed = YES;
        if (session.router.isRunning) {
            return SRRouteApplyOutcomeHolding;
        }
        if (holdingDevice == nil || process == nil) {
            return SRRouteApplyOutcomeHoldingFailed;
        }
        SRAudioRouter *holding = self.routerFactory();
        holding.outputSuppressed = YES;
        if (!SRStartRouter(holding, process, holdingDevice, error)) {
            return SRRouteApplyOutcomeHoldingFailed;
        }
        SRAudioRouter *previous = session.router;
        session.router = holding;
        [previous stop];
        return SRRouteApplyOutcomeHolding;
    }

    SRAudioRouter *current = session.router;
    BOOL alreadyCorrect = current.isRunning
        && [current.destinationUID isEqualToString:destination.uid]
        && session.appliedDeviceID == destination.deviceID
        && [current.processObjectIDs isEqualToArray:process.objectIDs ?: @[]];
    if (alreadyCorrect) {
        current.outputSuppressed = NO;
        [session applyControlsWithNativeVolume:nativeVolume];
        return SRRouteApplyOutcomeAlreadyCorrect;
    }

    [session invalidateAppliedDevice];
    SRAudioRouter *candidate = self.routerFactory();
    candidate.volume = nativeVolume ? 1.0f : session.outputVolume;
    candidate.muted = session.outputMuted;
    candidate.equalizerGains = session.routerEqualizerGains;
    candidate.spectrumEnabled = session.visualizerActive;
    candidate.outputSuppressed = YES;
    BOOL started = process != nil && SRStartRouter(candidate, process, destination, error);
    if (!started) {
        BOOL previousDestinationAvailable = current.destinationUID.length > 0
            && destinationAvailable(current.destinationUID);
        current.outputSuppressed = !previousDestinationAvailable;
        return SRRouteApplyOutcomeStartFailed;
    }
    // New tap is up before the old one goes: no gap, no double playback.
    current.outputSuppressed = YES;
    session.router = candidate;
    candidate.outputSuppressed = NO;
    [session markAppliedDeviceID:destination.deviceID];
    [current stop];
    return SRRouteApplyOutcomeStarted;
}

@end
