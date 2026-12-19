#import "SREngine.h"
#import "SRFeatures.h"
#import "SRPlugins.h"

#import <AppKit/AppKit.h>
#import <math.h>

#import "AudioRouter.h"
#import "DestinationEQStore.h"
#import "DeviceRegistry.h"
#import "EventLog.h"
#import "RecoveryLearning.h"
#import "RouteActivity.h"
#import "RouteCoordinator.h"
#import "RouteSession.h"
#import "SRStrings.h"
#import "SRMediaKeys.h"
#import "SRScriptableApp.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreAudio/CoreAudio.h>
#import <libproc.h>

static BOOL SRTabPlaying(id<SRTabStream> tab) {
    if ([tab.playbackState isEqualToString:@"paused"]) return NO;
    return [tab.playbackState isEqualToString:@"playing"] || (tab.isCaptured && tab.secondsSinceSound < 2);
}

NSNotificationName const SREngineDidChangeNotification = @"SREngineDidChangeNotification";
NSNotificationName const SREngineMessageNotification = @"SREngineMessageNotification";
NSString * const SREngineMessageKey = @"message";
NSNotificationName const SREngineNoticeNotification = @"SREngineNoticeNotification";


NSArray<NSNumber *> *SRFlatEqualizerGains(void) {
    return @[@0.0f, @0.0f, @0.0f, @0.0f, @0.0f, @0.0f, @0.0f, @0.0f, @0.0f, @0.0f];
}

NSArray<NSArray *> *SREqualizerPresetTable(void) {
    return @[
        @[@"preset.flat", SRFlatEqualizerGains()],
        @[@"preset.bass", @[@5, @4, @3, @1, @0, @-1, @-1, @0, @1, @1]],
        @[@"preset.vocal", @[@-2, @-1, @0, @1, @3, @4, @3, @1, @0, @-1]],
        @[@"preset.treble", @[@-2, @-2, @-1, @0, @0, @1, @2, @3, @4, @5]],
        @[@"preset.podcast", @[@-4, @-3, @-2, @0, @2, @4, @3, @1, @-1, @-3]],
    ];
}

BOOL SREqualizerGainsEqual(NSArray<NSNumber *> *left, NSArray<NSNumber *> *right) {
    if (left.count != right.count) return NO;
    for (NSUInteger index = 0; index < left.count; index++) {
        if (fabsf(left[index].floatValue - right[index].floatValue) > 0.01f) return NO;
    }
    return YES;
}

BOOL SREqualizerGainsArePreset(NSArray<NSNumber *> *gains) {
    for (NSArray *entry in SREqualizerPresetTable()) {
        if (SREqualizerGainsEqual(entry[1], gains)) return YES;
    }
    return NO;
}

static BOOL SRGainsActive(NSArray<NSNumber *> *gains) {
    for (NSNumber *gain in gains) {
        if (fabsf(gain.floatValue) >= 0.01f) return YES;
    }
    return NO;
}

#pragma mark - Snapshot

@interface SRAppRoute ()
@property (nonatomic, copy, readwrite) NSString *sourceID;
@property (nonatomic, copy, readwrite, nullable) NSString *parentID;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *bundleIdentifier;
@property (nonatomic, strong, readwrite, nullable) id icon;
@property (nonatomic, copy, readwrite) NSString *deviceUID;
@property (nonatomic, readwrite) float volume;
@property (nonatomic, readwrite, getter=isMuted) BOOL muted;
@property (nonatomic, copy, readwrite) NSArray<NSNumber *> *equalizerGains;
@property (nonatomic, readwrite, getter=isEqualizerEnabled) BOOL equalizerEnabled;
@property (nonatomic, readwrite, getter=isEqualizerActive) BOOL equalizerActive;
@property (nonatomic, readwrite, getter=isRouted) BOOL routed;
@property (nonatomic, readwrite) SRRouteHealthPhase phase;
@property (nonatomic, readwrite) NSUInteger retryAttempt;
@property (nonatomic, readwrite) SRRouteFlow flow;
@property (nonatomic, readwrite) SRSelfCheckIssue checkIssue;
@property (nonatomic, copy, readwrite) NSString *checkDetail;
@property (nonatomic, readwrite, getter=isDestinationAvailable) BOOL destinationAvailable;
@property (nonatomic, readwrite) SRPlaybackControl playbackControl;
@property (nonatomic, readwrite, getter=isPlaying) BOOL playing;
@property (nonatomic, readwrite) BOOL canSkip;
@property (nonatomic, readwrite, getter=isTab) BOOL tab;
@property (nonatomic, readwrite, getter=isCaptured) BOOL captured;
@property (nonatomic, readwrite, getter=isPending) BOOL pending;
@property (nonatomic, copy, readwrite) NSString *site;
@property (nonatomic, readwrite, getter=isMutedInBrowser) BOOL mutedInBrowser;
@property (nonatomic, readwrite, getter=isBrowser) BOOL browser;
@property (nonatomic, readwrite) BOOL extensionConnected;
@property (nonatomic, readwrite, getter=isVolumeLocked) BOOL volumeLocked;
@property (nonatomic, readwrite, getter=isEqualizerLocked) BOOL equalizerLocked;
@property (nonatomic, readwrite, getter=isParked) BOOL parked;
@end

@implementation SRAppRoute
@end

#pragma mark - Live state of one source

@interface SREngineSource : NSObject
@property (nonatomic, strong) SRRouteSession *session;
@property (nonatomic, copy) NSString *learningKey;
@property (nonatomic) NSUInteger learningGeneration;
@property (nonatomic) uint64_t lastCapturedFrames;
@property (nonatomic) uint64_t lastRenderedFrames;
@property (nonatomic) NSTimeInterval quietSince;
@property (nonatomic) SRRouteFlow flow;
@property (nonatomic, copy) NSString *lastLoggedHealth;
/// The output went away and this source was already paused or released for it; cleared when
/// the route runs again, so one disconnect pauses once and never fights a manual Play.
@property (nonatomic) BOOL handledOutputLoss;
/// Last moment the app's own audio carried sound (seen through its tap). Drives every
/// play/pause decision, so they work for any app without knowing its name.
@property (nonatomic) NSTimeInterval lastAudibleAt;
/// SpotRoute paused this app's playback when its output went away.
@property (nonatomic) BOOL pausedByOutputLoss;
/// The 3 s check after the pause key runs; the source stays held silent until it ends.
@property (nonatomic) BOOL pauseCheckPending;
/// The app was playing when the Mac went to sleep.
@property (nonatomic) BOOL playingAtSleep;
/// The tier dropped (trial over, key expired) while this source played: it keeps its output, curve
/// and tab hand-over until it falls quiet or quits, so the thank-you ending never changes sound
/// that is playing. The Free rules apply then.
@property (nonatomic) BOOL gateGrace;
/// Resume playback once the route runs again and the app is still silent, until this time.
@property (nonatomic) NSTimeInterval resumeUntil;
@property (nonatomic) NSTimeInterval resumeNotBefore;
/// The app publishes its own volume; the row slider then is that volume (one control).
@property (nonatomic, strong) SRScriptableApp *appScript;
@property (nonatomic) BOOL appScriptChecked;
/// Last answer of the app's own player state (apps with player commands).
@property (nonatomic) BOOL appPlaying;
@property (nonatomic) NSTimeInterval appStateReadAt;
@property (nonatomic) BOOL appVolumeWritePending, volumeReading, stateReading, askingAutomation;
@property (nonatomic) NSUInteger volumeRevision, playerRevision;
@property (nonatomic, copy) void (^pendingPlayer)(void);
@property (nonatomic) NSTimeInterval playerDeadline;
@property (nonatomic) NSInteger appVolumeRequested;
/// The app's own volume has taken over from SpotRoute's attenuation. Until then SpotRoute keeps
/// attenuating, so handing the level to the app never makes the source louder (audit P0-1).
@property (nonatomic) BOOL nativeAligned;
/// SpotRoute's level was sent to the app (or the page) and waits for its confirmation.
@property (nonatomic) BOOL nativeAlignPending;
@property (nonatomic) NSTimeInterval appVolumeConfirmUntil;
/// Route self-check state.
@property (nonatomic, strong) SRSelfCheckTracker *selfCheck;
@property (nonatomic) BOOL bypassSeen;
@property (nonatomic) uint64_t lastUnderruns;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *underrunTimes;
@property (nonatomic) SRSelfCheckIssue previewCheckRaw;
@end

@implementation SREngineSource
- (instancetype)init {
    self = [super init];
    if (self) {
        _session = [[SRRouteSession alloc] initWithEqualizerGains:SRFlatEqualizerGains()];
        _selfCheck = [[SRSelfCheckTracker alloc] init];
        _underrunTimes = [NSMutableArray array];
        _learningKey = @"";
    }
    return self;
}
@end

#pragma mark - Engine

@interface SREngine ()
@property (nonatomic, readwrite, getter=isPreview) BOOL preview;
/// The tier the gates were last applied for; a lower one starts the grace of playing sources.
@property (nonatomic) SRTier appliedTier;
@property (nonatomic) BOOL gatesApplied;
@property (nonatomic, strong) NSUserDefaults *defaults;
@property (nonatomic, copy, readwrite) NSArray<SRDevice *> *devices;
@property (nonatomic, copy) NSArray<SRAudioProcess *> *processes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SREngineSource *> *sources;
@property (nonatomic, copy, readwrite) NSArray<SRAppRoute *> *routes;
@property (nonatomic, readwrite, getter=isAccessGranted) BOOL accessGranted;
@property (nonatomic, strong) SRDeviceRegistry *registry;
@property (nonatomic, strong) SRRouteCoordinator *coordinator;
@property (nonatomic, strong) SRRecoveryLearning *learning;
@property (nonatomic, strong) SRSystemSpectrumMonitor *systemSpectrum;
@property (nonatomic) NSTimeInterval systemSpectrumLastFailure;
@property (nonatomic) NSTimeInterval systemSpectrumOffSince;
@property (nonatomic, strong) NSMutableArray<NSTimer *> *timers;
@property (nonatomic, copy) NSString *inventorySignature;
@property (nonatomic) BOOL changePending;
@property (nonatomic, readwrite) BOOL outputFollowsPlayback;
@property (nonatomic, readwrite) BOOL appVolumeSyncEnabled;
@property (nonatomic, copy) NSString *previewSuite;
@property (nonatomic, copy) NSString *followCandidateUID;
@property (nonatomic) NSTimeInterval followCandidateSince;
@property (nonatomic, copy) NSString *lastSeenDefaultUID;
@property (nonatomic, copy) NSString *lastFollowedUID;
@property (nonatomic) NSTimeInterval manualOutputChangeAt;
@property (nonatomic, copy) AudioObjectPropertyListenerBlock volumeListener;
@property (nonatomic, copy) NSArray<NSDictionary *> *volumeRegistrations;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *routedDeviceVolumes;
@property (nonatomic, copy) NSSet<NSNumber *> *volumeDeviceIDs;
@property (nonatomic) BOOL started;
@property (nonatomic, strong, nullable) id<SRTabsService> tabsBridge;
@property (nonatomic, copy) NSArray<SRAudioProcess *> *streamProcesses;
@property (nonatomic, copy) NSDictionary<NSString *, id<SRTabStream>> *tabsBySource;
@property (nonatomic, copy) NSSet<NSString *> *capturedTabs;
// Preview-only state
@property (nonatomic, copy) NSString *previewOutputUID;
@property (nonatomic, copy) NSString *previewAlertUID;
@property (nonatomic) float previewOutputVolume;
@property (nonatomic) BOOL previewOutputMuted;
@property (nonatomic, strong) NSMutableSet<NSString *> *previewPaused;
@property (nonatomic, copy) NSArray<SRDevice *> *previewAllDevices;
@property (nonatomic, strong) NSMutableSet<NSString *> *previewAbsentDevices;
@property (nonatomic, strong) NSMutableArray<SRAudioProcess *> *previewProcesses;
@property (nonatomic) NSUInteger previewTick;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *previewTabList;
/// Last time each nested process (`proc:<bundle>:<pid>`) sent sound; keeps its row steady for a while.
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *processLastRunning;
@property (nonatomic, copy) NSString *effectiveProcessSignature;
/// Nested process rows already shown: they stay until their process ends, so the list never jumps.
@property (nonatomic, strong) NSMutableSet<NSString *> *shownProcessRows;
/// Free limit: apps whose own output is saved but parked on the macOS output (persisted).
@property (nonatomic, strong) NSMutableSet<NSString *> *parkedApps;
@end

/// Name for the event journal and reports: a browser tab is written as "tab", never its page title.
static NSString *SRJournalName(SREngineSource *source) {
    if (source.session.process.stream != nil) return @"tab";
    return source.session.process.name ?: @"?";
}

@implementation SREngine

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    self = [super init];
    if (self) {
        _defaults = defaults;
        _devices = @[];
        _processes = @[];
        _streamProcesses = @[];
        _tabsBySource = @{};
        _routes = @[];
        _sources = [NSMutableDictionary dictionary];
        _timers = [NSMutableArray array];
        _inventorySignature = @"";
        _coordinator = [[SRRouteCoordinator alloc] init];
        _systemSpectrum = [[SRSystemSpectrumMonitor alloc] init];
        _accessGranted = [defaults integerForKey:@"SpotRoute.accessVersion"] >= 1;
        if (!_accessGranted) {
            // 0.11/0.12 never stored the key; their saved routes mean the person already went
            // through audio access, so an upgrade does not stop working routes behind a banner.
            for (NSString *key in defaults.dictionaryRepresentation) {
                if ([key hasPrefix:@"SpotRoute.device."] || [key hasPrefix:@"SpotRoute.destinationEQ."]) {
                    _accessGranted = YES;
                    [defaults setInteger:1 forKey:@"SpotRoute.accessVersion"];
                    break;
                }
            }
        }
        // On by default.
        _appVolumeSyncEnabled = [defaults objectForKey:@"SpotRoute.appVolumeSync"] == nil || [defaults boolForKey:@"SpotRoute.appVolumeSync"];
        // Off by default: the Mac's volume keys are for the Mac's sound (the owner's choice).
        _outputFollowsPlayback = [defaults boolForKey:@"SpotRoute.outputFollowsPlayback"];
        _playOnMacWhenOutputLost = [[defaults stringForKey:@"SpotRoute.outputLostAction"] isEqualToString:@"mac"];
        _parkedApps = [NSMutableSet setWithArray:[defaults arrayForKey:@"SpotRoute.parkedRoutes"] ?: @[]];
        _previewOutputUID = @"preview:mbp";
        _previewAlertUID = @"preview:mbp";
        _previewOutputVolume = 0.48f;
    }
    return self;
}

+ (instancetype)previewEngine {
    // Concurrent UI and scenario tests must not reset each other's routes.
    NSString *suite = [@"ru.spotroute.preview." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    SREngine *engine = [[SREngine alloc] initWithDefaults:defaults];
    engine.previewSuite = suite;
    engine.preview = YES;
    engine.accessGranted = YES;
    engine.outputFollowsPlayback = YES;
    return engine;
}

#pragma mark Lifecycle

- (void)start {
    if (self.started) return;
    self.started = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(featureGateChanged:)
                                               name:SRFeatureGateDidChangeNotification object:nil];
    if (self.preview) {
        [self loadPreviewInventory];
        [self addTimer:0.12 selector:@selector(previewTimerFired:)];
        [self applyFeatureGates:NO];
        return;
    }
    if (self.accessGranted) {
        self.learning = [[SRRecoveryLearning alloc] initWithDefaults:self.defaults];
    }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(routerDidStop:)
                                               name:SRAudioRouterDidStopNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(willSleep:)
                                                           name:NSWorkspaceWillSleepNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(didWake:)
                                                           name:NSWorkspaceDidWakeNotification object:nil];
    __weak SREngine *weakSelf = self;
    self.registry = [[SRDeviceRegistry alloc] initWithChangeHandler:^(NSArray<SRDevice *> *devices,
                                                                     NSArray<SRAudioProcess *> *processes,
                                                                     SRInventoryChangeKind changes) {
        [weakSelf applyDevices:devices processes:processes changes:changes];
    }];
    [self.registry start];
    [self startTabsBridge];
    if (!self.outputFollowsPlayback && [self.defaults stringForKey:@"SpotRoute.outputBeforeFollow"] != nil) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf restoreOutputBeforeFollow];
        });
    }
    // Browser and media helper processes can join an app without a dependable notification;
    // a source-only heartbeat keeps taps bound to the whole process set.
    [self addTimer:2.0 selector:@selector(processHeartbeat:)];
    // Device volume arrives through Core Audio listeners; this is the fallback for firmware
    // that misses a notification.
    [self addTimer:1.0 selector:@selector(deviceVolumeHeartbeat:)];
    [self addTimer:0.25 selector:@selector(activityTimerFired:)];
    [self addTimer:0.3 selector:@selector(appVolumeTimerFired:)];
    [self addTimer:30.0 selector:@selector(proUsageTick:)];
    [self addTimer:60.0 selector:@selector(gateTick:)];
    [self applyFeatureGates:YES];
    if (!self.registry.isFullyEventDriven) {
        [self addTimer:30.0 selector:@selector(inventoryWatchdog:)];
    }
}

- (void)addTimer:(NSTimeInterval)interval selector:(SEL)selector {
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval target:self selector:selector
                                           userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    [self.timers addObject:timer];
}

- (void)stop {
    if (!self.started) return;
    self.started = NO;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    for (NSTimer *timer in self.timers) [timer invalidate];
    [self.timers removeAllObjects];
    [self.registry stop];
    [self.tabsBridge stop];
    [self removeVolumeListeners];
    [self.systemSpectrum stop];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    for (SREngineSource *source in self.sources.allValues) [source.session stop];
    if (self.previewSuite) [self.defaults removePersistentDomainForName:self.previewSuite];
}

- (void)grantAccess {
    if (self.accessGranted) return;
    self.accessGranted = YES;
    [self.defaults setInteger:1 forKey:@"SpotRoute.accessVersion"];
    if (!self.preview && self.learning == nil) {
        self.learning = [[SRRecoveryLearning alloc] initWithDefaults:self.defaults];
    }
    SRLogEvent(@"access", @"audio access confirmed by the user");
    for (SREngineSource *source in self.sources.allValues) [self reconcile:source showErrors:NO];
    [self postMessage:[self readyMessage]];
    [self publishChange];
}

- (void)refresh {
    if (self.preview) {
        [self postMessage:SRText(@"msg.refreshed")];
        return;
    }
    if (self.registry.isRunning) {
        [self.registry refreshNow];
    } else {
        [self applyDevices:SROutputDevices() processes:[self.registry discoverSources]
                   changes:SRInventoryChangeAll];
    }
    [self postMessage:SRText(@"msg.refreshed")];
}

#pragma mark Lookup

/// Names of outputs seen before, so a switched-off speaker shows by its name, not its UID.
- (void)rememberDeviceNames:(NSArray<SRDevice *> *)devices {
    if (self.preview || devices.count == 0) return;
    NSMutableDictionary *names = [[self.defaults dictionaryForKey:@"SpotRoute.deviceNames"] mutableCopy] ?: [NSMutableDictionary dictionary];
    BOOL changed = NO;
    for (SRDevice *device in devices) {
        if (device.uid.length == 0 || device.name.length == 0 || [names[device.uid] isEqualToString:device.name]) continue;
        names[device.uid] = device.name;
        changed = YES;
    }
    if (changed) [self.defaults setObject:names forKey:@"SpotRoute.deviceNames"];
}

- (NSString *)nameForDeviceUID:(NSString *)uid {
    SRDevice *device = [self deviceWithUID:uid];
    if (device.name.length > 0) return device.name;
    NSString *remembered = [self.defaults dictionaryForKey:@"SpotRoute.deviceNames"][uid];
    return remembered.length > 0 ? remembered : SRText(@"msg.theOutput");
}

- (SRDevice *)deviceWithUID:(NSString *)uid {
    if (uid.length == 0) return nil;
    for (SRDevice *device in self.devices) {
        if ([device.uid isEqualToString:uid]) return device;
    }
    return nil;
}

- (SRDevice *)defaultOutputDevice {
    if (self.preview) return [self deviceWithUID:self.previewOutputUID];
    AudioDeviceID defaultID = SRDefaultOutputDevice();
    for (SRDevice *device in self.devices) {
        if (device.deviceID == defaultID) return device;
    }
    return nil;
}

- (SRAppRoute *)routeWithSourceID:(NSString *)sourceID {
    for (SRAppRoute *route in self.routes) {
        if ([route.sourceID isEqualToString:sourceID]) return route;
    }
    return nil;
}

- (NSUInteger)routedCount {
    NSUInteger count = 0;
    for (SRAppRoute *route in self.routes) {
        if (route.isRouted && route.phase != SRRouteHealthPhaseInactive) count += 1;
    }
    return count;
}

- (NSString *)defaultsKey:(NSString *)kind source:(NSString *)sourceID {
    return [NSString stringWithFormat:@"SpotRoute.%@.%@", kind, [self storageID:sourceID]];
}

/// Where a source's settings live: apps by source id; a tab by its site ("site:<host>"), so the
/// site's last route comes back on the next hand-over; a private or unknown tab under a
/// "private:" id that is wiped at launch.
- (NSString *)storageID:(NSString *)sourceID {
    id<SRTabStream> tab = self.tabsBySource[sourceID];
    if (tab == nil) return sourceID;
    if (tab.isPrivate || tab.site.length == 0) return [@"private:" stringByAppendingString:sourceID];
    return [@"site:" stringByAppendingString:tab.site];
}

/// One volume per app: when the app publishes its own volume (found in its scripting dictionary,
/// not by name), the row slider drives that and SpotRoute never attenuates on top of it.
- (SRScriptableApp *)scriptFor:(SREngineSource *)source {
    if (self.preview || source.session.process.stream != nil || source.session.process.parentSourceIdentifier != nil) return nil;
    if (!source.appScriptChecked && source.session.process != nil) {
        source.appScriptChecked = YES;
        source.appScript = [SRScriptableApp appForBundleIdentifier:source.session.process.bundleIdentifier
                                                            processID:source.session.process.processID];
        if (source.appScript != nil) {
            // Permission is looked up off the main thread; once it is found, the app's own volume takes over.
            __weak SREngine *weakSelf = self;
            __weak SREngineSource *weakSource = source;
            source.appScript.permissionGranted = ^{
                SREngine *engine = weakSelf;
                SREngineSource *current = weakSource;
                if (!engine || !current || engine.sources[current.session.process.sourceIdentifier] != current) return;
                BOOL native = [engine nativeVolumeApplied:current];
                if (native && current.askingAutomation && current.volumeRevision) [engine scheduleAppVolumeWrite:current];
                else if (native) [engine readAppVolume:current];
                [engine runPendingPlayer:current];
                [current.session applyControlsWithNativeVolume:native];
                [engine reconcile:current showErrors:NO];
                [engine publishChange];
            };
            SRLogEvent(@"volume", @"%@ publishes:%@%@%@", SRJournalName(source),
                       source.appScript.hasVolume ? @" volume" : @"", source.appScript.hasPlayPause ? @" play/pause" : @"",
                       source.appScript.hasSkip ? @" next/previous" : @"");
        }
    }
    return source.appScript;
}

- (BOOL)usesNativeVolume:(SREngineSource *)source {
    if (!self.appVolumeSyncEnabled) return NO;
    // A tab whose page has its own player: the row's slider is that player's volume.
    id<SRTabStream> tab = self.tabsBySource[source.session.process.sourceIdentifier];
    if (tab != nil) return tab.playerVolume >= 0;
    if (self.preview) return NO;
    BOOL first = !source.appScriptChecked;
    SRScriptableApp *script = [self scriptFor:source];
    if (first && script.hasVolume && script.isPermitted) [self readAppVolume:source];
    return script.hasVolume && script.isPermitted;
}

/// What the router plays with: the app's own volume only once it carries SpotRoute's level.
/// The first time a source turns native while SpotRoute attenuates it, SpotRoute's level is written
/// to the app first and the attenuation stays until the app confirms it. Without that step the
/// router went to 100 % at once while the app still played at its own (often full) level: a sudden
/// jump in loudness (audit 2026-12-19, P0-1). Quieter for a moment is fine, louder is not.
- (BOOL)nativeVolumeApplied:(SREngineSource *)source {
    if (![self usesNativeVolume:source]) {
        source.nativeAligned = NO;
        source.nativeAlignPending = NO;
        return NO;
    }
    if (source.nativeAligned) return YES;
    if (source.session.volume >= 0.999f && !source.nativeAlignPending) {
        // No attenuation to hand over: the app's own level is what plays already.
        source.nativeAligned = YES;
        return YES;
    }
    if (!source.nativeAlignPending) {
        source.nativeAlignPending = YES;
        SRLogEvent(@"volume", @"%@: handing SpotRoute's level to the app before its own volume takes over", SRJournalName(source));
        [self scheduleAppVolumeWrite:source];
    }
    return NO;
}

/// The app (or page) confirmed SpotRoute's level: from now on its own volume is the one control.
- (void)finishNativeAlignment:(SREngineSource *)source {
    source.nativeAlignPending = NO;
    source.nativeAligned = YES;
    SRLogEvent(@"volume", @"%@: the app's own volume took over", SRJournalName(source));
    [source.session applyControlsWithNativeVolume:YES];
    [self refreshInheritedLevels];
    [self reconcile:source showErrors:NO];
    [self publishChange];
}

- (void)readAppVolume:(SREngineSource *)source {
    if (source.volumeReading) return;
    source.volumeReading = YES;
    NSUInteger revision = source.volumeRevision;
    SRScriptableApp *script = source.appScript;
    [script performEvent:^NSInteger{
        NSInteger value = 0;
        return [script readVolume:&value] ? value : -1;
    } completion:^(NSInteger volume) {
        source.volumeReading = NO;
        if (!self.started || source != self.sources[source.session.process.sourceIdentifier] || !self.appVolumeSyncEnabled ||
            revision != source.volumeRevision || source.appVolumeWritePending) return;
        [self acceptVolume:volume source:source];
    }];
}

- (void)acceptVolume:(NSInteger)volume source:(SREngineSource *)source {
    if (volume < 0) {
        if (source.appScript.isDenied) {
            SRLogEvent(@"volume", @"Automation refused for %@: SpotRoute attenuates it itself", SRJournalName(source));
            [self postMessage:SRTextF(@"msg.appVolumeDenied", source.session.process.name ?: @"")];
            [source.session applyControlsWithNativeVolume:NO];
            source.session.router.volume = source.session.outputVolume;
            [self reconcile:source showErrors:NO];
        }
        return;
    }
    if (source.nativeAlignPending) {
        // Only the confirmation of SpotRoute's level ends the hand-over; any other reading waits.
        if (source.appVolumeConfirmUntil > 0 && labs(volume - source.appVolumeRequested) <= 1) {
            source.appVolumeConfirmUntil = 0;
            [self finishNativeAlignment:source];
        }
        return;
    }
    if (!source.nativeAligned) return;
    if (NSProcessInfo.processInfo.systemUptime < source.appVolumeConfirmUntil && volume != source.appVolumeRequested) return;
    source.appVolumeConfirmUntil = 0;
    float value = volume / 100.0f;
    if (lrintf(source.session.volume * 100.0f) == volume) return;
    source.session.volume = value;
    [self.defaults setFloat:value forKey:[self defaultsKey:@"volume" source:source.session.process.sourceIdentifier]];
    [source.session applyControlsWithNativeVolume:YES]; // the app applies it; never attenuate twice
    [self publishChange];
}

- (void)runPendingPlayer:(SREngineSource *)source {
    void (^action)(void) = source.pendingPlayer;
    source.pendingPlayer = nil;
    if (self.started && action && source.playerDeadline >= NSProcessInfo.processInfo.systemUptime &&
        self.sources[source.session.process.sourceIdentifier] == source) action();
}

/// A person used this app's control: the one moment SpotRoute may ask macOS for Automation. Asked off
/// the main thread; once granted the app's own volume and player take over.
- (void)askAutomationForSource:(SREngineSource *)source {
    SRScriptableApp *script = [self scriptFor:source];
    if (!script || self.preview) return;
    if (source.askingAutomation) {
        if (source.pendingPlayer) [self postMessage:SRTextF(@"msg.appVolumeWaiting", source.session.process.name ?: @"")];
        return;
    }
    if (script.isPermitted) { [self runPendingPlayer:source]; return; }
    if (script.isDenied) {
        source.pendingPlayer = nil;
        [self postMessage:SRTextF(@"msg.playerDenied", source.session.process.name ?: @"")];
        return;
    }
    source.askingAutomation = YES;
    __weak SREngine *weakSelf = self;
    __weak SREngineSource *weakSource = source;
    // macOS may never show its question (a stuck dialog service): say so instead of two silent sliders.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine == nil || current == nil || current.appScript != script || script.isPermitted || script.isDenied) return;
        SRLogEvent(@"volume", @"Automation for %@: macOS has not answered in 5 s", SRJournalName(current));
        [engine postMessage:SRTextF(@"msg.appVolumeWaiting", current.session.process.name ?: @"")];
    });
    [script askPermissionThen:^(BOOL granted) {
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine == nil || current == nil) return;
        if (current.appScript != script) return;
        current.askingAutomation = NO;
        if (!engine.started || engine.sources[current.session.process.sourceIdentifier] != current) return;
        if (granted) [engine runPendingPlayer:current];
        else {
            current.pendingPlayer = nil;
            [engine postMessage:SRTextF(@"msg.playerDenied", current.session.process.name ?: @"")];
        }
        SRLogEvent(@"volume", @"Automation for %@: %@", SRJournalName(current), granted ? @"allowed" : @"not allowed");
        BOOL native = [engine nativeVolumeApplied:current];
        [current.session applyControlsWithNativeVolume:native];
        if (native && current.volumeRevision) [engine scheduleAppVolumeWrite:current];   // the app takes over the level set so far
        [engine reconcile:current showErrors:NO];
        [engine publishChange];
    }];
}

- (void)appVolumeTimerFired:(NSTimer *)timer {
    (void)timer;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    for (SREngineSource *source in self.sources.allValues) {
        if (source.appScript != nil && !source.appVolumeWritePending && [self nativeVolumeApplied:source]) {
            [self readAppVolume:source];
        }
        // The app's own player state drives its ▶/II; often while the window is open, rarely else.
        SRScriptableApp *script = [self scriptFor:source];
        if (script.hasPlayPause && !source.stateReading && script.isPermitted &&
            now - source.appStateReadAt >= (self.windowVisible ? 0.6 : 3.0)) {
            source.appStateReadAt = now;
            source.stateReading = YES;
            NSUInteger revision = source.playerRevision;
            [script performEvent:^NSInteger{
                BOOL playing = NO;
                return [script readPlaying:&playing] ? playing : -1;
            } completion:^(NSInteger state) {
                source.stateReading = NO;
                if (state < 0 || revision != source.playerRevision || source.appPlaying == state ||
                    self.sources[source.session.process.sourceIdentifier] != source) return;
                source.appPlaying = state;
                [self publishChange];
            }];
        }
    }
}

- (void)scheduleAppVolumeWrite:(SREngineSource *)source {
    source.volumeRevision++;
    if (source.appVolumeWritePending) return;
    source.appVolumeWritePending = YES;
    __weak SREngineSource *weakSource = source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SREngineSource *current = weakSource;
        if (current == nil) return;
        if (!self.started || !self.appVolumeSyncEnabled || self.sources[current.session.process.sourceIdentifier] != current) {
            current.appVolumeWritePending = NO;
            return;
        }
        NSInteger percentage = lrintf(current.session.volume * 100.0f);
        NSUInteger revision = current.volumeRevision;
        id<SRTabStream> tab = self.tabsBySource[current.session.process.sourceIdentifier];
        if (tab != nil) {
            // The page's player: one message, its next report confirms it (reports come about once a second).
            current.appVolumeWritePending = NO;
            [self.tabsBridge setPlayerVolume:percentage / 100.0 forTab:tab];
            current.appVolumeRequested = percentage;
            current.appVolumeConfirmUntil = NSProcessInfo.processInfo.systemUptime + 1.5;
            return;
        }
        SRScriptableApp *script = current.appScript;
        [script performEvent:^NSInteger{ return [script writeVolume:percentage]; }
                  completion:^(NSInteger sent) {
            current.appVolumeWritePending = NO;
            if (self.sources[current.session.process.sourceIdentifier] != current || !self.appVolumeSyncEnabled) return;
            if (revision != current.volumeRevision) { [self scheduleAppVolumeWrite:current]; return; }
            if (sent) {
                current.appVolumeRequested = percentage;
                current.appVolumeConfirmUntil = NSProcessInfo.processInfo.systemUptime + 0.35;
                if (current.nativeAlignPending) [self finishNativeAlignment:current];
            } else {
                current.nativeAlignPending = NO;   // not handed over: SpotRoute keeps attenuating, retried later
                if (script.isDenied) [self acceptVolume:-1 source:current];
            }
        }];
    });
}

- (void)setAppVolumeSyncEnabled:(BOOL)enabled {
    _appVolumeSyncEnabled = enabled;
    [self.defaults setBool:enabled forKey:@"SpotRoute.appVolumeSync"];
    for (SREngineSource *source in self.sources.allValues) {
        [source.session applyControlsWithNativeVolume:[self nativeVolumeApplied:source]];
        [self reconcile:source showErrors:NO];
    }
    [self publishChange];
}

- (BOOL)needsRouter:(SREngineSource *)source {
    // A handed-over tab no longer plays in the browser: it always needs its own route.
    id<SRTabStream> tab = self.tabsBySource[source.session.process.sourceIdentifier];
    if (source.session.process.stream != nil) return tab.isCaptured;
    // Every process of the app has its own route: nothing is left for the app row's own tap.
    if (source.session.process.objectIDs.count == 0) return NO;
    return [source.session needsRouterWithNativeVolume:[self nativeVolumeApplied:source]];
}

- (SRDevice *)destinationForSource:(SREngineSource *)source {
    NSString *uid = source.session.desiredDeviceUID;
    // A tab left "with browser" follows the browser row's output.
    NSString *parent = source.session.process.parentSourceIdentifier;
    if (uid.length == 0 && parent.length > 0) uid = self.sources[parent].session.desiredDeviceUID;
    return uid.length > 0 ? [self deviceWithUID:uid] : [self defaultOutputDevice];
}

#pragma mark Browser tabs

- (void)startTabsBridge {
    // Settings of private tabs never outlive a launch.
    for (NSString *key in self.defaults.dictionaryRepresentation.allKeys) {
        if ([key rangeOfString:@".private:tab:"].location != NSNotFound
            || [key rangeOfString:@"destinationEQ.private:"].location != NSNotFound) {
            [self.defaults removeObjectForKey:key];
        }
    }
    [self updateTabsService];
}

/// Tabs are a Pro feature of the official build: the service runs only while the gate allows it.
/// When it stops, every handed-over tab goes back to its browser, so nothing falls silent.
- (void)updateTabsService {
    BOOL allowed = [SRFeatureGate.shared isEnabled:SRFeatureTabs];
    if (!allowed && self.tabsBridge != nil) {
        // A handed-over tab that plays keeps its output until it falls quiet (trial end never moves sound).
        for (SREngineSource *source in self.sources.allValues) {
            if (source.gateGrace && self.tabsBySource[source.session.process.sourceIdentifier].isCaptured) allowed = YES;
        }
    }
    if (allowed && self.tabsBridge == nil) {
        self.tabsBridge = [SRFeatureGate.shared.provider makeTabsServiceForPreview:self.preview];
        __weak SREngine *weakSelf = self;
        self.tabsBridge.onChange = ^{ [weakSelf tabsChanged]; };
        if (self.preview) [self loadPreviewTabs];
    } else if (!allowed && self.tabsBridge != nil) {
        for (id<SRTabStream> tab in self.tabsBridge.tabs) {
            if (tab.isCaptured) [self.tabsBridge releaseTab:tab];
        }
        id<SRTabsService> bridge = self.tabsBridge;
        self.tabsBridge = nil;
        bridge.onChange = nil;
        // Give the browser a moment to receive the release before the socket closes.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [bridge stop]; });
        [self tabsChanged];
    }
}

/// A browser is any app that opens https links; no names are checked.
- (BOOL)isBrowserBundle:(NSString *)bundleIdentifier {
    static NSMutableDictionary<NSString *, NSNumber *> *cache;
    if (cache == nil) cache = [NSMutableDictionary dictionary];
    if (bundleIdentifier.length == 0) return NO;
    if (self.preview) return [bundleIdentifier isEqualToString:@"example.browser"];
    NSNumber *known = cache[bundleIdentifier];
    if (known != nil) return known.boolValue;
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleIdentifier];
    NSArray<NSURL *> *handlers = [NSWorkspace.sharedWorkspace URLsForApplicationsToOpenURL:[NSURL URLWithString:@"https://example.invalid/"]];
    BOOL browser = NO;
    for (NSURL *handler in handlers) browser = browser || (app != nil && [handler.URLByResolvingSymlinksInPath isEqual:app.URLByResolvingSymlinksInPath]);
    cache[bundleIdentifier] = @(browser);
    return browser;
}

/// A Chromium-family browser (where the SpotRoute extension works): a browser whose bundle carries a
/// "… Helper (Renderer).app" inside its framework. No names: Safari and Firefox simply have none.
- (BOOL)isChromiumBrowserBundle:(NSString *)bundleIdentifier {
    static NSMutableDictionary<NSString *, NSNumber *> *cache;
    if (cache == nil) cache = [NSMutableDictionary dictionary];
    if (self.preview) return [self isBrowserBundle:bundleIdentifier];
    if (![self isBrowserBundle:bundleIdentifier]) return NO;
    NSNumber *known = cache[bundleIdentifier];
    if (known != nil) return known.boolValue;
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleIdentifier];
    NSString *frameworks = [app.path stringByAppendingPathComponent:@"Contents/Frameworks"];
    BOOL chromium = NO;
    for (NSString *framework in [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:NULL] ?: @[]) {
        if (![framework hasSuffix:@".framework"]) continue;
        NSString *helpers = [frameworks stringByAppendingPathComponent:[framework stringByAppendingPathComponent:@"Versions/Current/Helpers"]];
        for (NSString *helper in [NSFileManager.defaultManager contentsOfDirectoryAtPath:helpers error:NULL] ?: @[]) {
            chromium = chromium || [helper hasSuffix:@"Helper (Renderer).app"];
        }
    }
    cache[bundleIdentifier] = @(chromium);
    return chromium;
}

- (NSString *)bundleForBrowserPID:(pid_t)pid {
    if (self.preview) return @"example.browser";
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    return app.bundleIdentifier ?: @"";
}

- (NSSet<NSString *> *)connectedBrowserBundles {
    NSMutableSet *bundles = [NSMutableSet set];
    for (NSNumber *pid in self.tabsBridge.connectedBrowserPIDs) {
        NSString *bundle = [self bundleForBrowserPID:pid.intValue];
        if (bundle.length > 0) [bundles addObject:bundle];
    }
    return bundles;
}

- (void)tabsChanged {
    NSMutableArray<SRAudioProcess *> *streams = [NSMutableArray array];
    NSMutableDictionary<NSString *, id<SRTabStream>> *bySource = [NSMutableDictionary dictionary];
    for (id<SRTabStream> tab in self.tabsBridge.tabs) {
        // The extension reports only tabs that matter (handed over, waiting for the click, sounding
        // now or lately, a paused player); a paused tab keeps its row, so its ▶ stays reachable.
        NSString *bundle = [self bundleForBrowserPID:tab.browserPID];
        NSString *parent = bundle.length > 0 ? [@"app:" stringByAppendingString:bundle] : nil;
        NSString *name = tab.title.length > 0 ? tab.title : (tab.isPrivate ? SRText(@"tab.private") : SRText(@"tab.untitled"));
        SRAudioProcess *existing = self.sources[tab.sourceID].session.process;
        SRAudioProcess *process = existing != nil && existing.stream == tab && [existing.name isEqualToString:name]
            ? existing
            : [[SRAudioProcess alloc] initWithStream:tab sourceIdentifier:tab.sourceID parentSourceIdentifier:parent
                                     bundleIdentifier:bundle name:name icon:nil];
        [streams addObject:process];
        bySource[tab.sourceID] = tab;
    }
    self.tabsBySource = bySource;
    self.streamProcesses = streams;
    [self syncSourcesWithProcesses];
    NSMutableSet<NSString *> *captured = [NSMutableSet set];
    for (NSString *sourceID in bySource) {
        id<SRTabStream> tab = bySource[sourceID];
        if (!tab.isCaptured) continue;
        [captured addObject:sourceID];
        if (![self.capturedTabs containsObject:sourceID]) {
            SRLogEvent(@"tabs", @"tab %ld handed over", (long)tab.tabID);   // no site: the journal goes into reports
        }
    }
    for (NSString *sourceID in self.capturedTabs) {
        if (![captured containsObject:sourceID]) SRLogEvent(@"tabs", @"%@ back with the browser", sourceID);
    }
    self.capturedTabs = captured;
    // The page's own volume moved (its slider, a keyboard key, the site itself): the row follows it.
    for (NSString *sourceID in bySource) {
        SREngineSource *source = self.sources[sourceID];
        if (source == nil || source.appVolumeWritePending || ![self usesNativeVolume:source]) continue;
        [self acceptVolume:lrint(bySource[sourceID].playerVolume * 100.0) source:source];
    }
    [self publishChange];
}

/// Nested rows take their parent's volume, mute and (while their own EQ is flat) EQ: a tab handed
/// over keeps sounding like the rest of its browser instead of jumping to 100 %.
- (void)refreshInheritedLevels {
    for (SREngineSource *source in self.sources.allValues) {
        NSString *parentID = source.session.process.parentSourceIdentifier;
        if (parentID == nil) continue;
        SREngineSource *parent = self.sources[parentID];
        SRRouteSession *p = parent.session;
        float volume = (p == nil || [self nativeVolumeApplied:parent]) ? 1.0f : p.volume;
        BOOL muted = p.isMuted;
        NSArray *gains = p != nil && SRGainsActive(p.effectiveEqualizerGains) ? p.effectiveEqualizerGains : nil;
        SRRouteSession *s = source.session;
        if (fabsf(s.inheritedVolume - volume) < 0.0001f && s.inheritedMuted == muted
            && (s.inheritedEqualizerGains == gains || [s.inheritedEqualizerGains isEqualToArray:gains])) continue;
        s.inheritedVolume = volume;
        s.inheritedMuted = muted;
        s.inheritedEqualizerGains = gains;
        [s applyControlsWithNativeVolume:[self nativeVolumeApplied:source]];
    }
}

/// A tab's route changed in SpotRoute. Not handed over and now changed: keep the choice and ask for
/// the click in the browser. Handed over and back to all defaults ("with browser", 100 %, no mute,
/// flat EQ): give it back to the browser, nothing is left for SpotRoute to do.
- (void)tabRouteChanged:(SREngineSource *)source {
    [self refreshInheritedLevels];
    // A nested process that gets or loses its own route moves in or out of its app's tap.
    if (source.session.process.parentSourceIdentifier != nil && source.session.process.stream == nil
        && ![[self signatureForDevices:@[] processes:[self effectiveProcesses]] isEqualToString:self.effectiveProcessSignature ?: @""]) {
        [self syncSourcesWithProcesses];
    }
    id<SRTabStream> tab = self.tabsBySource[source.session.process.sourceIdentifier];
    if (tab == nil) return;
    SRRouteSession *session = source.session;
    // The page's own volume plays in the browser too, so it never needs the hand-over.
    BOOL plainVolume = session.volume > 0.995f || [self usesNativeVolume:source];
    BOOL plain = session.desiredDeviceUID.length == 0 && plainVolume && !session.isMuted
        && !SRGainsActive(session.effectiveEqualizerGains);
    if (tab.isCaptured && plain) {
        [self.tabsBridge releaseTab:tab];
        if (self.preview) [self previewSetTab:tab.tabID captured:NO];
        [self postMessage:SRTextF(@"msg.tabBack", session.process.name)];
    } else if (!tab.isCaptured && !plain && !tab.isPending) {
        [self.tabsBridge setPending:YES forTab:tab];
        [self postMessage:SRText(@"msg.tabNeedsClick")];
        if (self.preview) {
            // Preview stands in for the click in the browser.
            NSInteger tabID = tab.tabID;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self previewSetTab:tabID captured:YES];
            });
        }
    } else if (!tab.isCaptured && plain && tab.isPending) {
        [self.tabsBridge setPending:NO forTab:tab];
    }
}

#pragma mark Inventory

- (NSString *)signatureForDevices:(NSArray<SRDevice *> *)devices
                        processes:(NSArray<SRAudioProcess *> *)processes {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (SRDevice *device in devices) {
        [parts addObject:[NSString stringWithFormat:@"d:%@:%u:%u:%.0f:%u", device.uid, device.deviceID,
                          device.outputChannels, device.capability.nominalSampleRate, device.transportType]];
    }
    for (SRAudioProcess *process in processes) {
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (NSNumber *objectID in process.objectIDs) [ids addObject:objectID.stringValue];
        [parts addObject:[NSString stringWithFormat:@"p:%@:%@", process.sourceIdentifier,
                          [ids componentsJoinedByString:@","]]];
    }
    [parts sortUsingSelector:@selector(compare:)];
    return [parts componentsJoinedByString:@"|"];
}

- (void)applyDevices:(NSArray<SRDevice *> *)devices
           processes:(NSArray<SRAudioProcess *> *)processes
             changes:(SRInventoryChangeKind)changes {
    NSString *signature = [self signatureForDevices:devices processes:processes];
    BOOL changed = ![signature isEqualToString:self.inventorySignature];
    if (changed && devices.count != self.devices.count) {
        SRLogEvent(@"devices", @"outputs: %lu → %lu", (unsigned long)self.devices.count,
                   (unsigned long)devices.count);
    }
    self.inventorySignature = signature;
    self.devices = devices;
    [self rememberDeviceNames:devices];
    self.processes = processes;
    if (!self.preview) [self updateVolumeListeners];
    if (changed) {
        [self syncSourcesWithProcesses];
    } else if ((changes & (SRInventoryChangeDevices | SRInventoryChangeDefaults)) != 0) {
        for (SREngineSource *source in self.sources.allValues) {
            if (source.session.desiredDeviceUID.length == 0 && [self needsRouter:source]) {
                [self reconcile:source showErrors:NO];
            }
        }
    }
    [self publishChange];
}

- (void)syncSourcesWithProcesses {
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSArray<SRAudioProcess *> *effective = [self effectiveProcesses];
    self.effectiveProcessSignature = [self signatureForDevices:@[] processes:effective];
    for (SRAudioProcess *process in [effective arrayByAddingObjectsFromArray:self.streamProcesses]) {
        [seen addObject:process.sourceIdentifier];
        SREngineSource *source = self.sources[process.sourceIdentifier];
        BOOL fresh = source == nil;
        if (fresh) {
            source = [self restoredSourceForProcess:process];
            self.sources[process.sourceIdentifier] = source;
        }
        if (source.appScript && !source.appScript.isRunning) {
            source.appScript.permissionGranted = nil;
            source.pendingPlayer = nil;
            source.askingAutomation = NO;
            source.appScriptChecked = NO;
            source.appScript = nil;
            source.playerRevision++;
            source.volumeRevision++;
            source.appPlaying = NO;
        }
        source.session.process = process;
        if (fresh) {
            [self gateSource:source];
            [self parkIfOverLimit:source];
        }
        [source.session applyControlsWithNativeVolume:[self nativeVolumeApplied:source]];
        source.session.visualizerActive = [self.inspectedSourceID isEqualToString:process.sourceIdentifier];
        source.session.router.spectrumEnabled = source.session.visualizerActive;
        [self reconcile:source showErrors:NO];
    }
    for (NSString *sourceID in self.sources.allKeys.copy) {
        if ([seen containsObject:sourceID]) continue;
        SREngineSource *gone = self.sources[sourceID];
        if (gone.learningKey.length > 0) [self.learning discardEpisodeForKey:gone.learningKey];
        [gone.session.process.stream attachFeed:nil];
        [gone.session stop];
        [self.sources removeObjectForKey:sourceID];
    }
    if (self.inspectedSourceID != nil && self.sources[self.inspectedSourceID] == nil) {
        _inspectedSourceID = nil;
    }
    [self refreshInheritedLevels];
}

/// Settings come back exactly as the user left them: output, volume, mute and the EQ curve
/// saved for this source on this output (the "last preset").
- (SREngineSource *)restoredSourceForProcess:(SRAudioProcess *)process {
    SREngineSource *source = [[SREngineSource alloc] init];
    NSString *sourceID = process.sourceIdentifier;
    NSString *volumeKey = [self defaultsKey:@"volume" source:sourceID];
    source.session.volume = [self.defaults objectForKey:volumeKey] != nil
        ? [self.defaults floatForKey:volumeKey] : 1.0f;
    source.session.muted = [self.defaults boolForKey:[self defaultsKey:@"muted" source:sourceID]];
    source.session.desiredDeviceUID = [self.defaults stringForKey:[self defaultsKey:@"device" source:sourceID]] ?: @"";
    NSArray *gains = [self.defaults arrayForKey:[self defaultsKey:@"eq" source:sourceID]];
    source.session.equalizerGains = gains.count == 10 ? gains : SRFlatEqualizerGains();
    source.session.equalizerBypassed = [self.defaults boolForKey:[self defaultsKey:@"eqBypassed" source:sourceID]];
    NSDictionary *profile = [SRDestinationEQStore profileInDefaults:self.defaults source:[self storageID:sourceID]
                                                       destination:source.session.desiredDeviceUID];
    if (profile != nil) {
        source.session.equalizerGains = profile[@"gains"];
        source.session.equalizerBypassed = [profile[@"bypassed"] boolValue];
    }
    // Free limit: an app parked on the macOS output keeps its saved output for later.
    NSString *slot = process.stream != nil ? nil : (process.parentSourceIdentifier ?: sourceID);
    if (slot != nil && [self.parkedApps containsObject:slot]) source.session.desiredDeviceUID = @"";
    return source;
}

- (void)persistEqualizer:(SREngineSource *)source {
    NSString *sourceID = source.session.process.sourceIdentifier;
    if (sourceID.length == 0) return;
    [SRDestinationEQStore saveInDefaults:self.defaults source:[self storageID:sourceID]
                             destination:source.session.desiredDeviceUID
                                   gains:source.session.equalizerGains
                                bypassed:source.session.equalizerBypassed];
    [self.defaults setObject:source.session.equalizerGains forKey:[self defaultsKey:@"eq" source:sourceID]];
    [self.defaults setBool:source.session.equalizerBypassed forKey:[self defaultsKey:@"eqBypassed" source:sourceID]];
}

#pragma mark Snapshots and messages

- (void)publishChange {
    if (self.changePending) return;
    self.changePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.changePending = NO;
        [self rebuildSnapshots];
        [NSNotificationCenter.defaultCenter postNotificationName:SREngineDidChangeNotification object:self];
    });
}

- (void)rebuildSnapshots {
    NSMutableArray<SRAppRoute *> *routes = [NSMutableArray array];
    for (SREngineSource *source in self.sources.allValues) {
        SRAudioProcess *process = source.session.process;
        if (process == nil) continue;
        SRRouteSession *session = source.session;
        SRAppRoute *route = [[SRAppRoute alloc] init];
        route.sourceID = process.sourceIdentifier;
        route.parentID = process.parentSourceIdentifier;
        route.name = process.name;
        route.site = @"";
        route.bundleIdentifier = process.bundleIdentifier;
        route.icon = process.icon;
        route.deviceUID = session.desiredDeviceUID ?: @"";
        route.volume = session.volume;
        route.muted = session.isMuted;
        route.equalizerGains = session.equalizerGains;
        route.equalizerEnabled = !session.equalizerBypassed;
        route.equalizerActive = SRGainsActive(session.effectiveEqualizerGains);
        route.volumeLocked = session.volumeLocked;
        route.equalizerLocked = session.equalizerOverride != nil;
        NSString *slot = [self slotKeyForSource:source];
        route.parked = slot != nil && [self.parkedApps containsObject:slot] && session.desiredDeviceUID.length == 0;
        route.routed = self.accessGranted && [self needsRouter:source];
        route.phase = session.routeHealth != nil ? session.routeHealth.phase : SRRouteHealthPhaseInactive;
        route.retryAttempt = session.routeHealth.retryAttempt;
        route.flow = route.routed ? source.flow : SRRouteFlowNone;
        route.checkIssue = route.routed ? source.selfCheck.confirmed : SRSelfCheckIssueNone;
        route.checkDetail = route.checkIssue == SRSelfCheckIssueNone ? @"" : SRSelfCheckExplanation(route.checkIssue,
            process.name ?: @"", [self destinationForSource:source].name ?: SRText(@"row.followsMacOS"));
        route.destinationAvailable = route.deviceUID.length == 0 || [self deviceWithUID:route.deviceUID] != nil;
        SRScriptableApp *script = [self scriptFor:source];
        id<SRTabStream> tab = self.tabsBySource[route.sourceID];
        if (tab != nil) {
            route.tab = YES;
            route.captured = tab.isCaptured;
            route.pending = tab.isPending;
            route.site = tab.site;
            route.mutedInBrowser = tab.isMutedInBrowser;
            route.playing = SRTabPlaying(tab);
            route.playbackControl = (tab.actions.count > 0 || ![tab.playbackState isEqualToString:@"none"])
                ? SRPlaybackControlTab : SRPlaybackControlNone;
            route.canSkip = [tab.actions containsObject:@"nexttrack"] || [tab.actions containsObject:@"previoustrack"];
            if (!tab.isCaptured) route.flow = SRRouteFlowNone;
        } else if (self.preview) {
            route.playing = route.flow == SRRouteFlowPlaying;
            route.playbackControl = route.phase == SRRouteHealthPhaseActive ? SRPlaybackControlApp : SRPlaybackControlNone;
            route.canSkip = YES;
        } else if (script.hasPlayPause) {
            route.playing = script.isPermitted ? source.appPlaying : [self isPlaying:source];
            route.playbackControl = SRPlaybackControlApp;
            route.canSkip = script.hasSkip;
        } else {
            route.playing = [self isPlaying:source];
            // The system key reaches one app chosen by macOS: offered only on the predicted owner,
            // and only when macOS lets SpotRoute press it.
            route.playbackControl = (AXIsProcessTrusted() && [route.sourceID isEqualToString:[self playbackOwnerSourceID]])
                ? SRPlaybackControlSystemKey : SRPlaybackControlNone;
            route.canSkip = route.playbackControl == SRPlaybackControlSystemKey;
        }
        if (tab == nil && process.stream == nil) {
            route.browser = self.tabsBridge != nil && [self isChromiumBrowserBundle:process.bundleIdentifier];
            route.extensionConnected = route.browser && [self.connectedBrowserBundles containsObject:process.bundleIdentifier];
        }
        [routes addObject:route];
    }
    [routes sortUsingComparator:^NSComparisonResult(SRAppRoute *left, SRAppRoute *right) {
        return [left.name localizedCaseInsensitiveCompare:right.name];
    }];
    // Nested rows (tabs) follow their parent; a tab whose browser has no row stays at the top level.
    NSMutableSet<NSString *> *present = [NSMutableSet set];
    for (SRAppRoute *route in routes) if (route.parentID == nil) [present addObject:route.sourceID];
    NSMutableArray<SRAppRoute *> *ordered = [NSMutableArray array];
    for (SRAppRoute *route in routes) {
        if (route.parentID != nil && [present containsObject:route.parentID]) continue;
        [ordered addObject:route];
        for (SRAppRoute *child in routes) {
            if ([child.parentID isEqualToString:route.sourceID]) [ordered addObject:child];
        }
    }
    self.routes = ordered;
}

- (void)postMessage:(NSString *)message {
    if (message.length == 0) return;
    [NSNotificationCenter.defaultCenter postNotificationName:SREngineMessageNotification object:self
                                                    userInfo:@{SREngineMessageKey: message}];
}

- (NSString *)readyMessage {
    if (!self.accessGranted) return SRText(@"msg.paused");
    if (self.sources.count == 0) return SRText(@"msg.noApps");
    [self rebuildSnapshots];
    return SRTextF(@"msg.ready", (unsigned long)self.routes.count, (unsigned long)self.routedCount,
                   (unsigned long)self.devices.count);
}

#pragma mark Route intents

- (SREngineSource *)sourceFor:(NSString *)sourceID {
    return self.sources[sourceID];
}

- (void)setDeviceUID:(NSString *)uid forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil) return;
    uid = uid ?: @"";
    NSString *slot = [self slotKeyForSource:source];
    if (uid.length > 0 && slot != nil && ![SRFeatureGate.shared isEnabled:SRFeatureUnlimitedApps]) {
        NSOrderedSet *holders = [self slotHoldersExcluding:sourceID];
        if (![holders containsObject:slot] && holders.count >= SRFreeRouteLimit) {
            // Never breaks the routes that run: the 4th app simply stays where it is.
            SRLogEvent(@"license", @"free limit: %@ stays on its output", SRJournalName(source));
            [self postNotice:SRText(SRFeatureGate.shared.hasProModule ? @"notice.limit" : @"notice.limitCore")];
            [self publishChange];
            return;
        }
    }
    if (slot != nil && [self.parkedApps containsObject:slot]) {
        [self.parkedApps removeObject:slot];
        [self saveParked];
    }
    if (uid.length > 0 && slot != nil) [self noteUse:slot];
    [source.session.routeRecovery cancel];
    [self persistEqualizer:source]; // keep the curve of the output we leave
    source.session.desiredDeviceUID = uid;
    source.quietSince = 0;
    NSDictionary *profile = [SRDestinationEQStore profileInDefaults:self.defaults source:[self storageID:sourceID] destination:uid];
    // Each output keeps its own curve; an output never used with this app starts flat (as in 0.11).
    source.session.equalizerGains = profile[@"gains"] ?: SRFlatEqualizerGains();
    source.session.equalizerBypassed = [profile[@"bypassed"] boolValue];
    [self gateSource:source];
    [self persistEqualizer:source];
    [self.defaults setObject:uid forKey:[self defaultsKey:@"device" source:sourceID]];
    source.session.router.equalizerGains = source.session.routerEqualizerGains;
    [self reconcile:source showErrors:YES];
    SRDevice *device = [self deviceWithUID:uid];
    [self postMessage:SRTextF(@"msg.routed", source.session.process.name,
                              device != nil ? device.name : SRText(@"row.followsMacOS"))];
    [self tabRouteChanged:source];
    [self publishChange];
}

- (void)setVolume:(float)volume forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil) return;
    // Locked (Free): new attenuation is refused, but raising a level kept from before is always allowed.
    if (![SRFeatureGate.shared isEnabled:SRFeatureAppVolume] && volume < source.session.volume + 0.001f) {
        [self postNotice:SRText(@"notice.volume")];
        [self publishChange];
        return;
    }
    source.volumeRevision++;
    if (self.appVolumeSyncEnabled) [self askAutomationForSource:source];
    source.session.volume = fmaxf(0.0f, fminf(1.0f, volume));
    [self.defaults setFloat:source.session.volume forKey:[self defaultsKey:@"volume" source:sourceID]];
    if ([self usesNativeVolume:source]) [self scheduleAppVolumeWrite:source];
    if (![self nativeVolumeApplied:source]) source.session.router.volume = source.session.outputVolume;
    [self reconcile:source showErrors:NO];
    [self tabRouteChanged:source];
    [self publishChange];
}

- (void)setMuted:(BOOL)muted forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil) return;
    source.session.muted = muted;
    source.session.router.muted = source.session.outputMuted;
    [self.defaults setBool:muted forKey:[self defaultsKey:@"muted" source:sourceID]];
    [self reconcile:source showErrors:NO];
    [self tabRouteChanged:source];
    [self publishChange];
}

- (void)setEqualizerGains:(NSArray<NSNumber *> *)gains forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil || gains.count != 10) return;
    if (!SREqualizerGainsArePreset(gains) && ![SRFeatureGate.shared isEnabled:SRFeatureCustomEqualizer]) {
        [self postNotice:SRText(@"notice.eq")];
        [self publishChange];
        return;
    }
    source.session.equalizerGains = [gains copy];
    [self gateSource:source];
    source.session.router.equalizerGains = source.session.routerEqualizerGains;
    [self persistEqualizer:source];
    [self reconcile:source showErrors:NO];
    [self tabRouteChanged:source];
    [self publishChange];
}

- (void)setEqualizerEnabled:(BOOL)enabled forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil) return;
    source.session.equalizerBypassed = !enabled;
    source.session.router.equalizerGains = source.session.routerEqualizerGains;
    [self persistEqualizer:source];
    [self reconcile:source showErrors:NO];
    [self tabRouteChanged:source];
    [self publishChange];
}

#pragma mark Reconcile (one transition, no UI)

- (void)updateHealth:(SREngineSource *)source reason:(NSString *)reason {
    BOOL needsRoute = self.accessGranted && [self needsRouter:source];
    SRDevice *destination = [self destinationForSource:source];
    BOOL available = !needsRoute || destination != nil;
    NSString *uid = source.session.desiredDeviceUID.length > 0 ? source.session.desiredDeviceUID : (destination.uid ?: @"");
    [source.session updateHealthWithNeedsRoute:needsRoute destinationAvailable:available
                                destinationUID:uid reason:reason];
    SRRouteHealthSnapshot *health = source.session.routeHealth;
    NSString *transition = [NSString stringWithFormat:@"%@|%@|%@", SRRouteHealthPhaseName(health.phase),
                            health.reason, health.destinationUID];
    if (![source.lastLoggedHealth isEqualToString:transition]) {
        source.lastLoggedHealth = transition;
        SRLogEvent(@"route", @"%@ → %@: %@ (%@), attempt %lu", SRJournalName(source),
                   destination.name ?: (uid.length > 0 ? uid : @"system"), SRRouteHealthPhaseName(health.phase),
                   health.reason, (unsigned long)health.retryAttempt);
    }
    if (health.phase != SRRouteHealthPhaseActive) {
        source.flow = SRRouteFlowNone;
    } else if (source.flow == SRRouteFlowNone) {
        source.flow = SRRouteFlowStarting;
    }
}

- (void)reconcile:(SREngineSource *)source showErrors:(BOOL)showErrors {
    if (source.session.process == nil) return;
    if (self.preview) {
        [self reconcilePreview:source];
        return;
    }
    NSString *deviceUID = source.session.desiredDeviceUID.length > 0
        ? source.session.desiredDeviceUID : ([self defaultOutputDevice].uid ?: @"");
    NSString *key = [SRRecoveryLearning keyForApplication:source.session.process.sourceIdentifier device:deviceUID];
    if (![source.learningKey isEqualToString:key] || !self.accessGranted || ![self needsRouter:source]) {
        if (source.learningKey.length > 0) [self.learning discardEpisodeForKey:source.learningKey];
        source.learningGeneration += 1;
        source.learningKey = key;
    }
    if (!self.accessGranted) {
        [source.session.routeRecovery cancel];
        [source.session stopRouter];
        source.quietSince = 0;
        [self updateHealth:source reason:SRRouteHealthReasonRoutingSuppressed];
        return;
    }
    if (![self needsRouter:source]) {
        [source.session.routeRecovery cancel];
        [source.session stopRouter];
        source.quietSince = 0;
        [self updateHealth:source reason:SRRouteHealthReasonNotRequested];
        return;
    }
    BOOL native = [self nativeVolumeApplied:source];
    SRDevice *destination = [self destinationForSource:source];
    if (destination == nil) {
        // The chosen output is gone. Pause mode (the default): pause the app if it plays and keep it
        // captured but silent, whatever the pause did, so its sound never jumps from the lost
        // headphones to the Mac speakers (audit 2026-12-19, P0-2). Only "Play on the macOS output"
        // releases it there. Recovery keeps retrying; the route comes back when the output does.
        [self.learning discardEpisodeForKey:source.learningKey];
        source.learningGeneration += 1;
        BOOL firstTime = !source.handledOutputLoss;
        source.handledOutputLoss = YES;
        NSString *name = source.session.process.name ?: @"";
        NSString *lost = [self deviceWithUID:source.session.desiredDeviceUID].name
            ?: [self nameForDeviceUID:source.session.desiredDeviceUID];
        if (firstTime && !self.playOnMacWhenOutputLost) [self pauseAfterOutputLoss:source lostName:lost];
        if (self.playOnMacWhenOutputLost) {
            [source.session stopRouter];
            source.quietSince = 0;
            if (firstTime) [self postMessage:SRTextF(@"msg.lostPlayOnMac", lost, name)];
        } else {
            NSError *holdError = nil;
            SRRouteApplyOutcome hold = [self.coordinator applySession:source.session destination:nil
                                                         holdingDevice:[self defaultOutputDevice] nativeVolume:native
                                                  destinationAvailable:^BOOL(NSString *uid) { (void)uid; return NO; }
                                                                 error:&holdError];
            if (hold == SRRouteApplyOutcomeHoldingFailed) {
                // No output to hold on (or the tap failed): nothing keeps it silent; say so plainly.
                SRLogEvent(@"route", @"%@ lost %@: could not hold it silent", SRJournalName(source), lost);
                if (firstTime) [self postMessage:SRTextF(@"msg.lostPlayOnMac", lost, name)];
            } else if (firstTime && !source.pausedByOutputLoss && !source.pauseCheckPending) {
                [self postMessage:SRTextF(@"msg.lostHeld", lost, name)];
            }
        }
        [self beginRecovery:source];
        [self updateHealth:source reason:SRRouteHealthReasonDestinationUnavailable];
        if (showErrors && !firstTime) [self postMessage:SRTextF(@"msg.deviceMissing", name)];
        return;
    }
    // The route comes back for everyone (held silent until then); resuming playback by itself is Pro.
    // Only a resume spends a trial day: the return itself is free.
    if (source.handledOutputLoss && source.pausedByOutputLoss
        && [SRFeatureGate.shared isEnabled:SRFeatureBluetoothRestore]) {
        [self wantResume:source delay:1.0 window:30.0];
        [SRFeatureGate.shared featureDidWork:SRFeatureBluetoothRestore subject:source.session.process.sourceIdentifier];
    }
    source.handledOutputLoss = NO;
    source.pausedByOutputLoss = NO;
    source.pauseCheckPending = NO;
    NSError *error = nil;
    __weak SREngine *weakSelf = self;
    SRRouteApplyOutcome outcome = [self.coordinator applySession:source.session destination:destination
                                                   holdingDevice:nil nativeVolume:native
                                            destinationAvailable:^BOOL(NSString *uid) {
        return [weakSelf deviceWithUID:uid] != nil;
    } error:&error];
    if (outcome == SRRouteApplyOutcomeAlreadyCorrect) {
        [source.session.routeRecovery cancel];
        [self updateHealth:source reason:SRRouteHealthReasonRunning];
        return;
    }
    NSUInteger generation = ++source.learningGeneration;
    if (outcome == SRRouteApplyOutcomeStartFailed) {
        [self.learning recordFailureForKey:source.learningKey];
        [self beginRecovery:source];
        [self updateHealth:source reason:SRRouteHealthReasonStartFailed];
        [self postMessage:error.localizedDescription ?: SRTextF(@"msg.startFailed", source.session.process.name)];
        return;
    }
    [self scheduleStableRecoveryCheck:source generation:generation destination:destination];
    [source.session.routeRecovery cancel];
    [self updateHealth:source reason:SRRouteHealthReasonRunning];
}

/// A route that stays up for 10 s teaches the learning model that this retry delay works.
- (void)scheduleStableRecoveryCheck:(SREngineSource *)source generation:(NSUInteger)generation
                        destination:(SRDevice *)destination {
    if (!self.learning.enabled) return;
    NSUInteger modelGeneration = self.learning.generation;
    SRAudioRouter *router = source.session.router;
    NSString *key = source.learningKey.copy;
    __weak SREngine *weakSelf = self;
    __weak SREngineSource *weakSource = source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine != nil && current != nil && current.learningGeneration == generation
            && engine.learning.generation == modelGeneration
            && engine.sources[current.session.process.sourceIdentifier] == current
            && current.session.router == router && router.isRunning
            && current.session.appliedDeviceID == destination.deviceID
            && [current.learningKey isEqualToString:key]
            && [router.destinationUID isEqualToString:destination.uid]) {
            [engine.learning recordStableRecoveryForKey:key];
        }
    });
}

- (void)beginRecovery:(SREngineSource *)source {
    if (![source.session.routeRecovery beginIfAllowedWithRoutingSuppressed:!self.accessGranted
                                                                needsRoute:[self needsRouter:source]]) {
        return;
    }
    [self scheduleRecovery:source];
}

- (void)scheduleRecovery:(SREngineSource *)source {
    if (!source.session.routeRecovery.isActive || !self.accessGranted || ![self needsRouter:source]) return;
    NSUInteger generation = source.session.routeRecovery.generation;
    NSTimeInterval delay = [source.session.routeRecovery nextDelay];
    if (self.learning != nil && source.learningKey.length > 0) {
        delay = [self.learning delayForKey:source.learningKey baseline:delay];
    }
    __weak SREngine *weakSelf = self;
    __weak SREngineSource *weakSource = source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine == nil || current == nil || ![current.session.routeRecovery isCurrentGeneration:generation]
            || engine.sources[current.session.process.sourceIdentifier] != current) {
            return;
        }
        engine.devices = SROutputDevices();
        [engine reconcile:current showErrors:NO];
        NSString *name = current.session.process.name;
        if (current.session.routeHealth.phase == SRRouteHealthPhaseActive) {
            [engine postMessage:SRTextF(@"msg.recovered", name, current.session.router.destinationName ?: @"")];
        } else if (current.session.routeRecovery.isActive) {
            SRDevice *wanted = [engine deviceWithUID:current.session.desiredDeviceUID];
            [engine postMessage:SRTextF(@"msg.waitingDevice", wanted.name ?: current.session.desiredDeviceUID)];
            [engine scheduleRecovery:current];
        }
        [engine publishChange];
    });
}

- (void)routerDidStop:(NSNotification *)notification {
    SRAudioRouter *router = notification.object;
    SREngineSource *stopped = nil;
    for (SREngineSource *source in self.sources.allValues) {
        if (source.session.router == router) { stopped = source; break; }
    }
    NSString *reason = notification.userInfo[SRAudioRouterStopReasonKey];
    SRLogEvent(@"route", @"router stopped for %@: %@", SRJournalName(stopped), reason ?: @"no reason");
    if (stopped == nil) return;
    [stopped.session invalidateAppliedDevice];
    BOOL present = stopped.session.desiredDeviceUID.length == 0;
    for (SRDevice *device in SROutputDevices()) {
        if ([device.uid isEqualToString:stopped.session.desiredDeviceUID]) { present = YES; break; }
    }
    if (present) {
        [self.learning recordFailureForKey:stopped.learningKey];
    } else {
        // A device that was switched off is availability, not a failed start.
        [self.learning discardEpisodeForKey:stopped.learningKey];
        stopped.learningGeneration += 1;
    }
    [self beginRecovery:stopped];
    [self updateHealth:stopped reason:SRRouteHealthReasonRouterStopped];
    [self publishChange];
}

#pragma mark Playback: pause on loss, resume on return and after sleep

/// Playing = the app's tap carried sound in the last 2 s. Works for any app.
- (BOOL)isPlaying:(SREngineSource *)source {
    return source.lastAudibleAt > 0 && [NSDate timeIntervalSinceReferenceDate] - source.lastAudibleAt < 2.0;
}

- (void)pauseAfterOutputLoss:(SREngineSource *)source lostName:(NSString *)lost {
    NSString *name = source.session.process.name ?: @"";
    SRScriptableApp *script = [self scriptFor:source];
    if (script.hasPlayPause && !script.isPermitted) return;
    if (script.hasPlayPause) {
        source.pauseCheckPending = YES;
        NSUInteger revision = ++source.playerRevision;
        [script performEvent:^NSInteger{
            BOOL playing = NO;
            return [script readPlaying:&playing] && playing;
        } completion:^(NSInteger playing) {
            if (!source.pauseCheckPending || !source.handledOutputLoss ||
                source != self.sources[source.session.process.sourceIdentifier]) return;
            void (^finish)(NSInteger) = ^(NSInteger paused) {
                if (source != self.sources[source.session.process.sourceIdentifier]) return;
                if (paused && revision == source.playerRevision) {
                    source.appPlaying = NO;
                    if (!source.handledOutputLoss) {
                        if ([SRFeatureGate.shared isEnabled:SRFeatureBluetoothRestore]) [self wantResume:source delay:1 window:30];
                        return;
                    }
                    source.pausedByOutputLoss = YES;
                    [self postMessage:SRTextF([SRFeatureGate.shared isEnabled:SRFeatureBluetoothRestore] ? @"msg.lostPaused" : @"msg.lostPausedHeld", lost, name)];
                }
                if (!source.handledOutputLoss) return;
                source.pauseCheckPending = NO;
                if (!paused) [self postMessage:SRTextF(@"msg.lostHeld", lost, name)];
                [self reconcile:source showErrors:NO];
            };
            if (playing && revision == source.playerRevision)
                [script performEvent:^NSInteger{ return [script pause]; } completion:finish];
            else finish(NO);
        }];
        return;
    }
    if (![self isPlaying:source]) {
        SRLogEvent(@"route", @"%@ lost %@: was not playing, held silent", name, lost);
        return;
    }
    if (!SRSendPlayPauseKey()) {
        SRLogEvent(@"route", @"%@ lost %@: no Accessibility for the pause key, held silent", name, lost);
        return;
    }
    source.pausedByOutputLoss = YES;
    source.pauseCheckPending = YES;
    NSTimeInterval pressedAt = [NSDate timeIntervalSinceReferenceDate];
    SRLogEvent(@"route", @"%@ lost %@: Play/Pause sent", name, lost);
    [self postMessage:SRTextF([SRFeatureGate.shared isEnabled:SRFeatureBluetoothRestore] ? @"msg.lostPaused" : @"msg.lostPausedHeld", lost, name)];
    // The key goes to whichever app owns playback. If this app still sounds 3 s later, the key
    // paused some other app: press it again to give that one back, and keep this one silent.
    __weak SREngine *weakSelf = self;
    __weak SREngineSource *weakSource = source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine == nil || current == nil || !current.pauseCheckPending) return;
        current.pauseCheckPending = NO;
        if (current.pausedByOutputLoss && current.lastAudibleAt > pressedAt + 1.5) {
            SRSendPlayPauseKey();
            current.pausedByOutputLoss = NO;
            SRLogEvent(@"route", @"%@ kept playing: Play/Pause reached another app, undone; held silent", name);
            [engine postMessage:SRTextF(@"msg.lostHeld", lost, name)];
        }
        // Held silent either way (pause mode); the route itself comes back when the output does.
        if (current.handledOutputLoss) [engine reconcile:current showErrors:NO];
    });
}

/// Prediction of the app macOS treats as owning playback: the routed source that sounded most
/// recently (within 30 min). macOS gives the Play/Pause key to the last app that played media,
/// and only routed sources have a tap that shows when they sound. Checked after every press.
- (NSString *)playbackOwnerSourceID {
    if (self.preview) return nil;
    // Apps with their own player commands have their own buttons; the system key goes to the app
    // among the rest that sounded last (a browser tab, a game, any app), the one macOS most likely
    // treats as now playing. A wrong guess is detected and undone in togglePlaybackForSource.
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    SREngineSource *best = nil;
    for (SREngineSource *source in self.sources.allValues) {
        if ([self scriptFor:source].hasPlayPause) continue;
        if (source.lastAudibleAt <= 0 || now - source.lastAudibleAt > 1800.0) continue;
        if (best == nil || source.lastAudibleAt > best.lastAudibleAt) best = source;
    }
    return best.session.process.sourceIdentifier;
}

/// Zero toggles playback. Positive and negative commands skip one track.
- (void)playerCommand:(NSInteger)command source:(SREngineSource *)source {
    SRScriptableApp *script = source.appScript;
    NSString *sourceID = source.session.process.sourceIdentifier;
    if (!script.isPermitted) {
        __weak SREngine *engine = self;
        __weak SREngineSource *target = source;
        source.playerDeadline = NSProcessInfo.processInfo.systemUptime + 10;
        source.pendingPlayer = ^{
            SREngineSource *current = target;
            if (current && current.appScript.isPermitted) [engine playerCommand:command source:current];
        };
        [self askAutomationForSource:source];
        return;
    }
    source.resumeUntil = 0;
    NSUInteger revision = ++source.playerRevision;
    [script performEvent:^NSInteger{
        if (command) return (command > 0 ? [script nextTrack] : [script previousTrack]) ? 2 : -1;
        BOOL playing = NO;
        if (![script readPlaying:&playing]) return -1;
        return (playing ? [script pause] : [script play]) ? !playing : -1;
    } completion:^(NSInteger state) {
        if (self.sources[sourceID] != source || revision != source.playerRevision) return;
        if (state < 0) [self postMessage:SRTextF(script.isDenied ? @"msg.playerDenied" : @"msg.playerFailed",
                                                source.session.process.name ?: @"")];
        else if (state < 2) source.appPlaying = state;
        source.appStateReadAt = 0;
        [self publishChange];
    }];
}

- (void)togglePlaybackForSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil) return;
    id<SRTabStream> tab = self.tabsBySource[sourceID];
    if (tab != nil) {
        // The tab's own Media Session (or its media elements): only this tab reacts.
        BOOL playing = SRTabPlaying(tab);
        [self.tabsBridge sendPlayback:playing ? @"pause" : @"play" toTab:tab];
        SRLogEvent(@"playback", @"tab %ld %@", (long)tab.tabID, playing ? @"pause" : @"play");
        return;
    }
    NSString *name = source.session.process.name ?: @"";
    if (self.preview) {
        if (self.previewPaused == nil) self.previewPaused = [NSMutableSet set];
        if ([self.previewPaused containsObject:sourceID]) [self.previewPaused removeObject:sourceID];
        else [self.previewPaused addObject:sourceID];
        [self reconcile:source showErrors:NO];
        [self publishChange];
        return;
    }
    SRScriptableApp *script = [self scriptFor:source];
    if (script.hasPlayPause) {
        [self playerCommand:0 source:source];
        return;
    }
    BOOL wasPlaying = [self isPlaying:source];
    if (![[self playbackOwnerSourceID] isEqualToString:sourceID]) {
        // The system key would reach another app: never press it, but never stay silent either.
        SRLogEvent(@"playback", @"Play/Pause for %@ not sent: another app owns playback", name);
        [self postMessage:SRTextF(@"msg.playbackNotOwner", name)];
        return;
    }
    if (!SRSendPlayPauseKey()) {
        [self openAccessibilitySettings];
        [self postMessage:SRText(@"msg.playbackNeedsAccess")];
        return;
    }
    SRLogEvent(@"playback", @"Play/Pause for %@ (was %@)", name, wasPlaying ? @"playing" : @"silent");
    NSTimeInterval pressedAt = [NSDate timeIntervalSinceReferenceDate];
    __weak SREngine *weakSelf = self;
    __weak SREngineSource *weakSource = source;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SREngine *engine = weakSelf;
        SREngineSource *current = weakSource;
        if (engine == nil || current == nil) return;
        BOOL soundedAfter = current.lastAudibleAt > pressedAt + 1.0;
        BOOL worked = wasPlaying ? !soundedAfter : soundedAfter;
        if (!worked) {
            SRSendPlayPauseKey(); // give the key back to the app that really took it
            SRLogEvent(@"playback", @"%@ did not react: macOS sent the key to another app; undone", name);
            [engine postMessage:SRTextF(@"msg.playbackNotOwner", name)];
        }
        [engine publishChange];
    });
}

- (void)skipTrack:(BOOL)forward forSource:(NSString *)sourceID {
    SREngineSource *source = [self sourceFor:sourceID];
    if (source == nil || self.preview) return;
    id<SRTabStream> tab = self.tabsBySource[sourceID];
    if (tab != nil) {
        [self.tabsBridge sendPlayback:forward ? @"nexttrack" : @"previoustrack" toTab:tab];
        return;
    }
    SRScriptableApp *script = [self scriptFor:source];
    if (script.hasSkip) [self playerCommand:forward ? 1 : -1 source:source];
    else if (script.hasPlayPause) return;   // a player without skip commands: the row shows no skip buttons
    else if ([[self playbackOwnerSourceID] isEqualToString:sourceID]) SRSendTrackKey(forward);
    else [self postMessage:SRTextF(@"msg.playbackNotOwner", source.session.process.name ?: @"")];
}

- (void)wantResume:(SREngineSource *)source delay:(NSTimeInterval)delay window:(NSTimeInterval)window {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    source.resumeNotBefore = now + delay;
    source.resumeUntil = now + window;
}

/// Called from the activity timer. One key press resumes playback for every waiting app, and only
/// when none of them already plays again by itself (a toggle must never pause what just resumed).
- (void)resumeWaitingPlayback:(NSTimeInterval)now {
    NSMutableArray<SREngineSource *> *waiting = [NSMutableArray array];
    BOOL anyPlaying = NO;
    for (SREngineSource *source in self.sources.allValues) {
        if (source.resumeUntil == 0) continue;
        if (now > source.resumeUntil) { source.resumeUntil = 0; continue; }
        if ([self isPlaying:source]) { source.resumeUntil = 0; anyPlaying = YES; continue; }
        BOOL ready = now >= source.resumeNotBefore
            && (![self needsRouter:source] || source.session.routeHealth.phase == SRRouteHealthPhaseActive);
        if (ready) [waiting addObject:source];
    }
    if (waiting.count == 0) return;
    NSMutableArray<SREngineSource *> *byKey = [NSMutableArray array];
    for (SREngineSource *source in waiting) {
        source.resumeUntil = 0;
        SRScriptableApp *script = [self scriptFor:source];
        if (script.hasPlayPause) {
            if (!script.isPermitted) continue;
            NSUInteger revision = ++source.playerRevision;
            [script performEvent:^NSInteger{
                BOOL playing = NO;
                return [script readPlaying:&playing] && !playing;
            } completion:^(NSInteger silent) {
                if (!silent || revision != source.playerRevision || source.handledOutputLoss ||
                    self.sources[source.session.process.sourceIdentifier] != source) return;
                [script performEvent:^NSInteger{ return [script play]; } completion:^(NSInteger played) {
                    if (!played || revision != source.playerRevision) return;
                    source.appPlaying = YES;
                    [self postMessage:SRText(@"msg.resumed")];
                }];
            }];
        } else {
            [byKey addObject:source];
        }
    }
    waiting = byKey;
    if (waiting.count == 0 || anyPlaying) return;
    if (SRSendPlayPauseKey()) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (SREngineSource *each in waiting) [names addObject:SRJournalName(each)];
        SRLogEvent(@"route", @"Play/Pause sent to resume %@", [names componentsJoinedByString:@", "]);
        [self postMessage:SRText(@"msg.resumed")];
    }
}

- (void)willSleep:(NSNotification *)notification {
    (void)notification;
    for (SREngineSource *source in self.sources.allValues) {
        source.playingAtSleep = [self isPlaying:source] || source.appPlaying || source.pausedByOutputLoss;
        source.resumeUntil = 0;
    }
}

- (void)didWake:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{
        SRLogEvent(@"power", @"wake: reconciling %lu routes", (unsigned long)self.sources.count);
        [SRFeatureGate.shared refresh];   // a new day or an expired key after sleep
        if (!self.accessGranted) return;
        if (!self.preview) [self.registry refreshNow];
        for (SREngineSource *source in self.sources.allValues) {
            [self reconcile:source showErrors:NO];
            // Resume what played before sleep, once its route runs again (a Bluetooth speaker can
            // take a while to reconnect after wake).
            if (source.playingAtSleep) [self wantResume:source delay:2.0 window:60.0];
            source.playingAtSleep = NO;
        }
        [self publishChange];
    });
}

#pragma mark Timers

- (void)processHeartbeat:(NSTimer *)timer {
    (void)timer;
    for (SREngineSource *source in self.sources.allValues) [source.session.router updateClockCorrection];
    [self.registry refreshProcessesNow];
    [self updateBypassSignals];
    // A helper process that starts or stops sound adds or removes a nested row without any
    // inventory change.
    if (![[self signatureForDevices:@[] processes:[self effectiveProcesses]] isEqualToString:self.effectiveProcessSignature ?: @""]) {
        [self syncSourcesWithProcesses];
        [self publishChange];
    }
}

#pragma mark Apps with several audio processes

static BOOL SRProcessObjectRunsOutput(AudioObjectID objectID) {
    AudioObjectPropertyAddress address = {kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 value = 0, size = sizeof(value);
    return AudioObjectGetPropertyData(objectID, &address, 0, NULL, &size, &value) == noErr && value != 0;
}

static pid_t SRProcessObjectPID(AudioObjectID objectID) {
    AudioObjectPropertyAddress address = {kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    pid_t value = 0;
    UInt32 size = sizeof(value);
    return AudioObjectGetPropertyData(objectID, &address, 0, NULL, &size, &value) == noErr ? value : 0;
}

/// The process list the engine routes: an app whose audio comes from two or more processes that
/// sounded in the last 15 s (or that have their own route) gets one nested row per process. A process
/// with its own route leaves the app's tap; the others keep following the app's row. No names checked.
- (NSArray<SRAudioProcess *> *)effectiveProcesses {
    if (self.processLastRunning == nil) self.processLastRunning = [NSMutableDictionary dictionary];
    if (self.shownProcessRows == nil) self.shownProcessRows = [NSMutableSet set];
    NSMutableSet<NSString *> *alive = [NSMutableSet set];
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    NSMutableArray<SRAudioProcess *> *result = [NSMutableArray array];
    for (SRAudioProcess *app in self.processes) {
        if (app.objectIDs.count < 2) { [result addObject:app]; continue; }
        NSMutableArray<NSDictionary *> *kids = [NSMutableArray array];
        BOOL anyOwnRoute = NO;
        for (NSNumber *objectID in app.objectIDs) {
            BOOL previewObject = self.preview;
            pid_t pid = previewObject ? (pid_t)objectID.intValue : SRProcessObjectPID(objectID.unsignedIntValue);
            if (pid <= 0) continue;
            NSString *key = [NSString stringWithFormat:@"proc:%@:%d", app.bundleIdentifier, pid];
            [alive addObject:key];
            if (previewObject || SRProcessObjectRunsOutput(objectID.unsignedIntValue)) self.processLastRunning[key] = @(now);
            SREngineSource *existing = self.sources[key];
            BOOL ownRoute = existing != nil && [existing.session needsRouterWithNativeVolume:NO];
            anyOwnRoute = anyOwnRoute || ownRoute;
            if (ownRoute || [self.shownProcessRows containsObject:key] || now - self.processLastRunning[key].doubleValue < 15.0) {
                [kids addObject:@{@"object": objectID, @"pid": @(pid), @"key": key, @"own": @(ownRoute)}];
            }
        }
        if (kids.count < 2 && !anyOwnRoute) { [result addObject:app]; continue; }
        NSMutableArray<NSNumber *> *kept = [app.objectIDs mutableCopy];
        NSMutableArray<SRAudioProcess *> *children = [NSMutableArray array];
        NSCountedSet<NSString *> *names = [NSCountedSet set];
        NSMutableArray<NSString *> *kidNames = [NSMutableArray array];
        for (NSDictionary *kid in kids) {
            pid_t pid = [kid[@"pid"] intValue];
            char buffer[2 * MAXCOMLEN + 1] = {0};
            NSString *name = self.preview ? (pid % 2 ? app.name : [app.name stringByAppendingString:@" Helper"])
                : (proc_name(pid, buffer, sizeof(buffer)) > 0 ? @(buffer) : app.name);
            [names addObject:name];
            [kidNames addObject:name];
        }
        [kids enumerateObjectsUsingBlock:^(NSDictionary *kid, NSUInteger index, BOOL *stop) {
            (void)stop;
            NSString *name = kidNames[index];
            if ([names countForObject:name] > 1) name = [NSString stringWithFormat:@"%@ · %@", name, kid[@"pid"]];
            if ([kid[@"own"] boolValue]) [kept removeObject:kid[@"object"]];
            [children addObject:[[SRAudioProcess alloc] initWithObjectIDs:@[kid[@"object"]] processID:[kid[@"pid"] intValue]
                sourceIdentifier:kid[@"key"] parentSourceIdentifier:app.sourceIdentifier
                bundleIdentifier:app.bundleIdentifier name:name icon:app.icon]];
        }];
        SRAudioProcess *parent = kept.count == app.objectIDs.count ? app
            : [[SRAudioProcess alloc] initWithObjectIDs:kept processID:app.processID sourceIdentifier:app.sourceIdentifier
                                  parentSourceIdentifier:nil bundleIdentifier:app.bundleIdentifier name:app.name icon:app.icon];
        [result addObject:parent];
        [result addObjectsFromArray:children];
        for (SRAudioProcess *child in children) [self.shownProcessRows addObject:child.sourceIdentifier];
    }
    [self.shownProcessRows intersectSet:alive];
    [self.processLastRunning removeObjectsForKeys:[self.processLastRunning.allKeys filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSString *key, NSDictionary *bindings) { (void)bindings; return ![alive containsObject:key]; }]]];
    return result;
}

- (void)inventoryWatchdog:(NSTimer *)timer {
    (void)timer;
    [self.registry refreshNow];
}

- (void)deviceVolumeHeartbeat:(NSTimer *)timer {
    (void)timer;
    if (self.windowVisible) [self publishChange];
}

- (void)activityTimerFired:(NSTimer *)timer {
    (void)timer;
    [self updateSystemSpectrum];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    [self resumeWaitingPlayback:now];
    [self followPlayingDevice:now];
    BOOL changed = NO;
    for (SREngineSource *source in self.sources.allValues) {
        SRAudioRouter *router = source.session.router;
        if (!router.isRunning) {
            if (source.flow != SRRouteFlowNone && source.session.routeHealth.phase != SRRouteHealthPhaseActive) {
                source.flow = SRRouteFlowNone;
                changed = YES;
            }
            continue;
        }
        SRDevice *destination = [self destinationForSource:source];
        SRRouteActivitySnapshot *activity = SRRouteActivityEvaluate(
            destination.isBluetooth, router.isRunning, router.isOutputActive, router.isMuted,
            router.isOutputSuppressed, source.session.volume, router.flowStatistics,
            source.lastCapturedFrames, source.lastRenderedFrames, source.quietSince, now);
        BOOL receiving = activity.capturedFrames > source.lastCapturedFrames;
        BOOL rendering = activity.renderedFrames > source.lastRenderedFrames;
        source.lastCapturedFrames = activity.capturedFrames;
        source.lastRenderedFrames = activity.renderedFrames;
        source.quietSince = activity.quietSince;
        if (activity.isSourceAudible) source.lastAudibleAt = now;
        BOOL outputActive = router.isOutputActive;
        if (activity.outputAction == SRRouteOutputActionResume) {
            NSError *resumeError = nil;
            if ([router resumeOutputWithError:&resumeError]) {
                outputActive = YES;
                [self postMessage:SRTextF(@"msg.btResumed", source.session.process.name, destination.name ?: @"")];
            } else {
                [source.session invalidateAppliedDevice];
                [self reconcile:source showErrors:NO];
            }
        } else if (activity.outputAction == SRRouteOutputActionSuspend) {
            [router suspendOutput];
            outputActive = NO;
            [self postMessage:SRTextF(@"msg.btFree", destination.name ?: @"")];
        }
        SRRouteFlow flow;
        if (source.session.isMuted || router.isOutputSuppressed || source.session.volume <= 0.0f) {
            flow = SRRouteFlowMuted;
        } else if (!outputActive && destination.isBluetooth) {
            flow = SRRouteFlowBluetoothFree;
        } else if (!receiving) {
            flow = SRRouteFlowWaiting;
        } else if (!activity.isSourceAudible) {
            flow = SRRouteFlowSilent;
        } else if (rendering) {
            flow = SRRouteFlowPlaying;
        } else {
            flow = SRRouteFlowBuffering;
        }
        if (flow != source.flow) {
            source.flow = flow;
            changed = YES;
        }
        // Route self-check (docs/SELFCHECK.md).
        uint64_t underruns = [router.flowStatistics[@"underruns"] unsignedLongLongValue];
        if (underruns > source.lastUnderruns && activity.isSourceAudible) {
            for (uint64_t i = source.lastUnderruns; i < underruns && i < source.lastUnderruns + 8; i++) [source.underrunTimes addObject:@(now)];
        }
        source.lastUnderruns = underruns;
        while (source.underrunTimes.count > 0 && now - source.underrunTimes.firstObject.doubleValue > 10.0) [source.underrunTimes removeObjectAtIndex:0];
        SRSelfCheckInputs inputs = {
            .sourceAudible = activity.isSourceAudible && receiving,
            .rendering = rendering,
            .outputExpected = outputActive && flow != SRRouteFlowMuted && flow != SRRouteFlowBluetoothFree,
            .deviceMismatch = destination != nil && router.destinationUID.length > 0
                && ![router.destinationUID isEqualToString:destination.uid],
            .bypass = source.bypassSeen,
            .recentUnderruns = source.underrunTimes.count,
        };
        if ([self observeSelfCheck:SRSelfCheckEvaluate(inputs) forSource:source at:now]) changed = YES;
    }
    if (changed) [self publishChange];
}

/// Feeds one self-check finding. An episode is journalled at its start and end, and gets one
/// repair try at its start where one exists. Returns YES when the row must redraw.
- (BOOL)observeSelfCheck:(SRSelfCheckIssue)raw forSource:(SREngineSource *)source at:(NSTimeInterval)now {
    SRSelfCheckIssue before = source.selfCheck.confirmed;
    if (self.selfCheckOnset > 0) source.selfCheck.onset = self.selfCheckOnset;
    if (self.selfCheckOnset > 0) source.selfCheck.clearAfter = self.selfCheckOnset / 2.0;
    if (![source.selfCheck observe:raw at:now]) return NO;
    SRSelfCheckIssue issue = source.selfCheck.confirmed;
    NSString *name = source.session.process.name ?: @"?";
    if (source.session.process.stream != nil) name = @"tab";   // no page titles in the journal
    if (issue == SRSelfCheckIssueNone) {
        SRLogEvent(@"selfcheck", @"%@: %@ cleared", name, SRSelfCheckLogName(before));
        return YES;
    }
    SRLogEvent(@"selfcheck", @"%@: %@", name, SRSelfCheckLogName(issue));
    if (self.preview) return YES;
    if (issue == SRSelfCheckIssueBypass) {
        [self syncSourcesWithProcesses];
        [source.session invalidateAppliedDevice];
        [self reconcile:source showErrors:NO];
    } else if (issue == SRSelfCheckIssueWrongDevice) {
        [source.session invalidateAppliedDevice];
        [self reconcile:source showErrors:NO];
    }
    return YES;
}

/// Self-check signal #1: an audio object of a routed app plays while no running route carries it.
- (void)updateBypassSignals {
    if (self.preview) return;
    NSMutableSet<NSNumber *> *carried = [NSMutableSet set];
    for (SREngineSource *source in self.sources.allValues) {
        if (source.session.router.isRunning) [carried addObjectsFromArray:source.session.router.processObjectIDs];
    }
    for (SREngineSource *source in self.sources.allValues) {
        BOOL bypass = NO;
        SRAudioProcess *own = source.session.process;
        if (own.stream == nil && source.session.router.isRunning && own.parentSourceIdentifier == nil) {
            for (SRAudioProcess *app in self.processes) {
                if (![app.bundleIdentifier isEqualToString:own.bundleIdentifier]) continue;
                for (NSNumber *objectID in app.objectIDs) {
                    if (![carried containsObject:objectID] && SRProcessObjectRunsOutput(objectID.unsignedIntValue)) bypass = YES;
                }
            }
        }
        source.bypassSeen = bypass;
    }
}

#pragma mark System analyzer

- (void)setWindowVisible:(BOOL)windowVisible {
    _windowVisible = windowVisible;
    [self updateSystemSpectrum];
}

/// The system-wide analyzer tap lights the macOS capture indicator, so it runs only while it
/// adds nothing new: some route already runs (its own tap keeps the indicator on) and the
/// window is visible. 3 s hysteresis: switching windows must not rebuild the tap.
- (void)updateSystemSpectrum {
    if (self.preview) return;
    BOOL shouldRun = NO;
    if (self.accessGranted && self.windowVisible) {
        for (SREngineSource *source in self.sources.allValues) {
            if (source.session.router.isRunning) { shouldRun = YES; break; }
        }
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (shouldRun) self.systemSpectrumOffSince = 0;
    if (shouldRun && !self.systemSpectrum.isRunning && now - self.systemSpectrumLastFailure > 5.0) {
        NSError *error = nil;
        if ([self.systemSpectrum startWithError:&error]) {
            SRLogEvent(@"spectrum", @"system analyzer on");
        } else {
            self.systemSpectrumLastFailure = now;
            SRLogEvent(@"spectrum", @"system analyzer failed to start");
        }
    } else if (!shouldRun && self.systemSpectrum.isRunning) {
        if (self.systemSpectrumOffSince == 0) { self.systemSpectrumOffSince = now; return; }
        if (now - self.systemSpectrumOffSince < 3.0) return;
        self.systemSpectrumOffSince = 0;
        [self.systemSpectrum stop];
        SRLogEvent(@"spectrum", @"system analyzer off");
    }
}

- (NSArray<NSNumber *> *)systemSpectrumLevels {
    if (self.preview) return [self previewLevelsWithSeed:0];
    return self.systemSpectrum.isRunning ? (self.systemSpectrum.spectrumLevels ?: @[]) : @[];
}

- (void)setInspectedSourceID:(NSString *)inspectedSourceID {
    if ([_inspectedSourceID isEqualToString:inspectedSourceID] || (_inspectedSourceID == nil && inspectedSourceID == nil)) return;
    SREngineSource *previous = _inspectedSourceID != nil ? self.sources[_inspectedSourceID] : nil;
    previous.session.visualizerActive = NO;
    previous.session.router.spectrumEnabled = NO;
    _inspectedSourceID = [inspectedSourceID copy];
    SREngineSource *next = inspectedSourceID != nil ? self.sources[inspectedSourceID] : nil;
    next.session.visualizerActive = YES;
    next.session.router.spectrumEnabled = YES;
}

- (NSArray<NSNumber *> *)inspectedSpectrumLevels {
    SREngineSource *source = self.inspectedSourceID != nil ? self.sources[self.inspectedSourceID] : nil;
    if (source == nil) return @[];
    if (self.preview) {
        return source.flow == SRRouteFlowPlaying ? [self previewLevelsWithSeed:3] : @[];
    }
    return source.session.router.isRunning ? (source.session.router.spectrumLevels ?: @[]) : @[];
}

#pragma mark macOS outputs

- (NSString *)defaultOutputUID {
    if (self.preview) return self.previewOutputUID;
    return [self defaultOutputDevice].uid ?: @"";
}

- (NSString *)alertOutputUID {
    if (self.preview) return self.previewAlertUID;
    AudioDeviceID alertID = SRDefaultSystemOutputDevice();
    for (SRDevice *device in self.devices) {
        if (device.deviceID == alertID) return device.uid;
    }
    return @"";
}

- (void)setDefaultOutputUID:(NSString *)uid {
    SRDevice *device = [self deviceWithUID:uid];
    if (device == nil) return;
    if (self.preview) {
        self.previewOutputUID = uid;
    } else {
        NSError *error = nil;
        if (!SRSetDefaultOutputDevice(device.deviceID, &error)) {
            [self postMessage:error.localizedDescription ?: SRText(@"msg.outputFailed")];
            return;
        }
        for (SREngineSource *source in self.sources.allValues) {
            if (source.session.desiredDeviceUID.length == 0 && [self needsRouter:source]) {
                [self reconcile:source showErrors:NO];
            }
        }
    }
    [self postMessage:SRTextF(@"msg.routed", SRText(@"output.label"), device.name)];
    [self publishChange];
}

- (void)setAlertOutputUID:(NSString *)uid {
    SRDevice *device = [self deviceWithUID:uid];
    if (device == nil) return;
    if (self.preview) {
        self.previewAlertUID = uid;
    } else {
        NSError *error = nil;
        if (!SRSetDefaultSystemOutputDevice(device.deviceID, &error)) {
            [self postMessage:error.localizedDescription ?: SRText(@"msg.outputFailed")];
            return;
        }
    }
    [self postMessage:SRTextF(@"msg.routed", SRText(@"output.alerts"), device.name)];
    [self publishChange];
}

- (float)outputVolume {
    if (self.preview) return self.previewOutputVolume;
    Float32 volume = 0;
    return SRGetOutputDeviceVolume(SRDefaultOutputDevice(), &volume, NULL) ? volume : -1.0f;
}

- (BOOL)isOutputMuted {
    if (self.preview) return self.previewOutputMuted;
    BOOL muted = NO;
    return SRGetOutputDeviceMuted(SRDefaultOutputDevice(), &muted, NULL) && muted;
}

- (BOOL)outputHasMute {
    if (self.preview) return YES;
    BOOL muted = NO;
    return SRGetOutputDeviceMuted(SRDefaultOutputDevice(), &muted, NULL);
}

- (void)setOutputVolume:(float)volume {
    volume = fmaxf(0.0f, fminf(1.0f, volume));
    if (self.preview) {
        self.previewOutputVolume = volume;
    } else {
        NSError *error = nil;
        if (!SRSetOutputDeviceVolume(SRDefaultOutputDevice(), volume, &error)) {
            [self postMessage:error.localizedDescription];
        }
    }
    [self publishChange];
}

- (void)toggleOutputMute {
    if (self.preview) {
        self.previewOutputMuted = !self.previewOutputMuted;
    } else {
        AudioDeviceID device = SRDefaultOutputDevice();
        BOOL muted = NO;
        NSError *error = nil;
        if (!SRGetOutputDeviceMuted(device, &muted, &error) || !SRSetOutputDeviceMuted(device, !muted, &error)) {
            [self postMessage:error.localizedDescription];
        }
    }
    [self publishChange];
}

- (void)removeVolumeListeners {
    for (NSDictionary *registration in self.volumeRegistrations) {
        AudioObjectPropertyAddress address = {0};
        [registration[@"address"] getValue:&address size:sizeof(address)];
        AudioObjectRemovePropertyListenerBlock([registration[@"device"] unsignedIntValue], &address,
                                               dispatch_get_main_queue(), self.volumeListener);
    }
    self.volumeRegistrations = @[];
    self.volumeListener = nil;
    self.volumeDeviceIDs = nil;
}

/// A device's own volume can change from its hardware buttons (Bluetooth absolute volume) or
/// another app. For outputs that routes play on, the footer says so: "<device> volume: 40%".
- (void)reportRoutedDeviceVolumes {
    NSMutableDictionary<NSNumber *, NSNumber *> *last = self.routedDeviceVolumes ?: [NSMutableDictionary dictionary];
    AudioDeviceID macOutput = SRDefaultOutputDevice();
    for (SREngineSource *source in self.sources.allValues) {
        if (!source.session.router.isRunning || source.session.desiredDeviceUID.length == 0) continue;
        SRDevice *device = [self deviceWithUID:source.session.desiredDeviceUID];
        if (device == nil || device.deviceID == macOutput) continue;
        Float32 volume = 0;
        if (!SRGetOutputDeviceVolume(device.deviceID, &volume, NULL)) continue;
        int percent = (int)lrintf(volume * 100.0f);
        NSNumber *previous = last[@(device.deviceID)];
        last[@(device.deviceID)] = @(percent);
        if (previous != nil && previous.intValue != percent) {
            [self postMessage:SRTextF(@"msg.keyVolume", device.name, percent)];
        }
    }
    self.routedDeviceVolumes = last;
}

- (void)updateVolumeListeners {
    NSMutableSet<NSNumber *> *ids = [NSMutableSet set];
    for (SRDevice *device in self.devices) [ids addObject:@(device.deviceID)];
    if ([ids isEqualToSet:self.volumeDeviceIDs]) return;
    [self removeVolumeListeners];
    self.volumeDeviceIDs = ids;
    __weak SREngine *weakSelf = self;
    self.volumeListener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        (void)count; (void)addresses;
        [weakSelf reportRoutedDeviceVolumes];
        [weakSelf publishChange];
    };
    NSMutableArray *registrations = [NSMutableArray array];
    AudioObjectPropertySelector selectors[] = {kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute};
    for (NSNumber *device in ids) {
        for (NSUInteger index = 0; index < 2; index++) {
            for (UInt32 channel = 0; channel <= 2; channel++) {
                AudioObjectPropertyAddress address = {selectors[index], kAudioObjectPropertyScopeOutput, channel};
                if (AudioObjectHasProperty(device.unsignedIntValue, &address)
                    && AudioObjectAddPropertyListenerBlock(device.unsignedIntValue, &address,
                                                           dispatch_get_main_queue(), self.volumeListener) == noErr) {
                    [registrations addObject:@{@"device": device,
                                               @"address": [NSValue valueWithBytes:&address
                                                                          objCType:@encode(AudioObjectPropertyAddress)]}];
                }
            }
        }
    }
    self.volumeRegistrations = registrations;
}

#pragma mark macOS output follows the playing device

/// macOS sends every volume command (keyboard keys, the buttons of a speaker or headphones, its own
/// volume window) to its default output. So the default output follows the device a route is
/// playing on: one volume level per device, no event interception, no extra permission.
/// It switches only when every playing route uses one device for 1.5 s, and never within 60 s of
/// someone else choosing the output (System Settings, Control Center, SpotRoute's OUTPUT row).
- (void)followPlayingDevice:(NSTimeInterval)now {
    if (self.preview || !self.accessGranted) return;
    NSString *current = [self defaultOutputUID] ?: @"";
    if (self.lastSeenDefaultUID != nil && ![current isEqualToString:self.lastSeenDefaultUID]
        && ![current isEqualToString:self.lastFollowedUID ?: @""]) {
        self.manualOutputChangeAt = now;
    }
    self.lastSeenDefaultUID = current;
    if (!self.outputFollowsPlayback || ![SRFeatureGate.shared isEnabled:SRFeatureOutputFollows]
        || now - self.manualOutputChangeAt < 60.0) return;
    NSMutableSet<NSString *> *playingOn = [NSMutableSet set];
    for (SREngineSource *source in self.sources.allValues) {
        if (![self isPlaying:source] || source.session.isMuted) continue;
        NSString *uid = source.session.desiredDeviceUID.length > 0 ? source.session.desiredDeviceUID : current;
        if ([self deviceWithUID:uid] != nil) [playingOn addObject:uid];
    }
    NSString *candidate = playingOn.count == 1 ? playingOn.anyObject : nil;
    if (candidate == nil || [candidate isEqualToString:current]) {
        self.followCandidateUID = nil;
        return;
    }
    if (![candidate isEqualToString:self.followCandidateUID]) {
        self.followCandidateUID = candidate;
        self.followCandidateSince = now;
        return;
    }
    if (now - self.followCandidateSince < 1.5) return;
    SRDevice *device = [self deviceWithUID:candidate];
    NSError *error = nil;
    NSString *before = current;
    if (device != nil && SRSetDefaultOutputDevice(device.deviceID, &error)) {
        if ([self.defaults stringForKey:@"SpotRoute.outputBeforeFollow"] == nil) {
            [self.defaults setObject:before forKey:@"SpotRoute.outputBeforeFollow"];
        }
        [self.defaults setObject:candidate forKey:@"SpotRoute.followedOutput"];
        self.lastFollowedUID = candidate;
        self.lastSeenDefaultUID = candidate;
        SRLogEvent(@"devices", @"macOS output follows the playing device: %@", device.name);
        [SRFeatureGate.shared featureDidWork:SRFeatureOutputFollows subject:candidate];
        [self postMessage:SRTextF(@"msg.outputFollows", device.name)];
        [self publishChange];
    } else {
        SRLogEvent(@"devices", @"could not make %@ the macOS output: %@", device.name ?: candidate, error.localizedDescription ?: @"?");
    }
    self.followCandidateUID = nil;
}

/// Gives macOS back the output the person had before SpotRoute started following, unless they
/// chose another one since.
- (void)restoreOutputBeforeFollow {
    NSString *before = [self.defaults stringForKey:@"SpotRoute.outputBeforeFollow"];
    NSString *followed = [self.defaults stringForKey:@"SpotRoute.followedOutput"];
    [self.defaults removeObjectForKey:@"SpotRoute.outputBeforeFollow"];
    [self.defaults removeObjectForKey:@"SpotRoute.followedOutput"];
    if (before.length == 0 || ![[self defaultOutputUID] isEqualToString:followed ?: @""]) return;
    SRDevice *device = [self deviceWithUID:before];
    if (device != nil && SRSetDefaultOutputDevice(device.deviceID, NULL)) {
        SRLogEvent(@"devices", @"macOS output back to %@", device.name);
        [self postMessage:SRTextF(@"msg.outputRestored", device.name)];
    }
}

- (void)setOutputFollowsPlayback:(BOOL)enabled {
    if (enabled && ![SRFeatureGate.shared isEnabled:SRFeatureOutputFollows]) {
        [self postNotice:SRText(@"notice.follow")];
        return;
    }
    _outputFollowsPlayback = enabled;
    [self.defaults setBool:enabled forKey:@"SpotRoute.outputFollowsPlayback"];
    self.manualOutputChangeAt = 0;
    if (!enabled) [self restoreOutputBeforeFollow];
    [self postMessage:SRText(enabled ? @"msg.followOn" : @"msg.followOff")];
    [self publishChange];
}

/// Pausing and resuming another app's playback presses the system Play/Pause key, and macOS lets
/// an app press keys only with Accessibility. Volume never needs it.
- (BOOL)playbackControlNeedsAccess {
    return !self.preview && !AXIsProcessTrusted();
}

- (void)openAccessibilitySettings {
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)setPlayOnMacWhenOutputLost:(BOOL)enabled {
    _playOnMacWhenOutputLost = enabled;
    [self.defaults setObject:(enabled ? @"mac" : @"pause") forKey:@"SpotRoute.outputLostAction"];
    for (SREngineSource *source in self.sources.allValues) {
        if (source.handledOutputLoss) {
            source.handledOutputLoss = NO;
            [self reconcile:source showErrors:NO];
        }
    }
    [self publishChange];
}

#pragma mark Feature gates (Free / Supporter / Pro)

- (void)postNotice:(NSString *)notice {
    if (notice.length == 0) return;
    [NSNotificationCenter.defaultCenter postNotificationName:SREngineNoticeNotification object:self
                                                    userInfo:@{SREngineMessageKey: notice}];
}

- (void)featureGateChanged:(NSNotification *)notification {
    (void)notification;
    [self applyFeatureGates:YES];
}

- (void)gateTick:(NSTimer *)timer {
    (void)timer;
    [SRFeatureGate.shared refresh];
}

/// Locked features keep their saved values and simply stop applying them.
- (void)gateSource:(SREngineSource *)source {
    SRFeatureGate *gate = SRFeatureGate.shared;
    SRRouteSession *session = source.session;
    session.volumeLocked = ![gate isEnabled:SRFeatureAppVolume];
    BOOL customLocked = ![gate isEnabled:SRFeatureCustomEqualizer] && !SREqualizerGainsArePreset(session.equalizerGains)
        && !source.gateGrace;
    session.equalizerOverride = customLocked ? SRFlatEqualizerGains() : nil;
    [session applyControlsWithNativeVolume:[self nativeVolumeApplied:source]];
}

/// The tier just dropped: every source that plays right now keeps what it has until it falls quiet.
- (void)startGateGraceAnnounce:(BOOL)announce {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (SREngineSource *source in self.sources.allValues) {
        if (source.gateGrace || ![self isPlaying:source]) continue;
        source.gateGrace = YES;
        NSString *name = source.session.process.name ?: @"";
        if (name.length > 0 && ![names containsObject:name]) [names addObject:name];
    }
    if (names.count == 0) return;
    SRLogEvent(@"license", @"tier dropped: %lu playing sources keep their setup until quiet", (unsigned long)names.count);
    if (announce || self.preview) [self postNotice:SRTextF(@"notice.grace", [names componentsJoinedByString:@", "])];
}

/// A source in grace that has been quiet for `quiet` seconds (or is gone) takes the Free rules now.
- (void)endGateGracesQuietFor:(NSTimeInterval)quiet {
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    BOOL ended = NO;
    for (SREngineSource *source in self.sources.allValues) {
        if (!source.gateGrace) continue;
        BOOL sounding = source.lastAudibleAt > 0 && now - source.lastAudibleAt < MAX(quiet, 2.0);
        if (sounding && quiet > 0) continue;
        if (quiet <= 0 && [self isPlaying:source]) continue;
        source.gateGrace = NO;
        ended = YES;
        SRLogEvent(@"license", @"%@ fell quiet: Free rules apply now", SRJournalName(source));
    }
    // A tab in grace that closed (or an app that quit) leaves no source behind: stop what it kept.
    if (!ended && self.tabsBridge != nil && ![SRFeatureGate.shared isEnabled:SRFeatureTabs]) {
        BOOL graceTab = NO;
        for (SREngineSource *source in self.sources.allValues) graceTab = graceTab || source.gateGrace;
        ended = !graceTab;
    }
    if (ended) [self applyFeatureGates:YES];
}

- (void)applyFeatureGates:(BOOL)announce {
    SRTier tier = SRFeatureGate.shared.tier;
    if (self.gatesApplied && tier < self.appliedTier) [self startGateGraceAnnounce:announce];
    if (tier >= SRTierPro) for (SREngineSource *source in self.sources.allValues) source.gateGrace = NO;
    self.appliedTier = tier;
    self.gatesApplied = YES;
    for (SREngineSource *source in self.sources.allValues) [self gateSource:source];
    [self refreshInheritedLevels];
    if (!self.preview && self.outputFollowsPlayback && ![SRFeatureGate.shared isEnabled:SRFeatureOutputFollows]) {
        [self restoreOutputBeforeFollow];   // the setting stays saved; it works again when unlocked
    }
    if (self.started) [self updateTabsService];
    [self enforceRouteLimitAnnounce:announce];
    for (SREngineSource *source in self.sources.allValues) [self reconcile:source showErrors:NO];
    [self publishChange];
}

/// The app a source takes a slot for: a nested process counts with its app; a tab takes none.
- (NSString *)slotKeyForSource:(SREngineSource *)source {
    SRAudioProcess *process = source.session.process;
    if (process == nil || process.stream != nil) return nil;
    return process.parentSourceIdentifier ?: process.sourceIdentifier;
}

- (NSOrderedSet<NSString *> *)slotHoldersExcluding:(NSString *)sourceID {
    NSMutableOrderedSet<NSString *> *holders = [NSMutableOrderedSet orderedSet];
    for (SREngineSource *source in self.sources.allValues) {
        if (source.session.desiredDeviceUID.length == 0) continue;
        if (sourceID != nil && [source.session.process.sourceIdentifier isEqualToString:sourceID]) continue;
        NSString *slot = [self slotKeyForSource:source];
        if (slot != nil) [holders addObject:slot];
    }
    return holders;
}

- (NSUInteger)routeSlotsUsed {
    return [self slotHoldersExcluding:nil].count;
}

- (void)noteUse:(NSString *)slot {
    [self.defaults setDouble:NSDate.date.timeIntervalSince1970 forKey:[@"SpotRoute.lastUse." stringByAppendingString:slot]];
}

- (void)saveParked {
    [self.defaults setObject:self.parkedApps.allObjects forKey:@"SpotRoute.parkedRoutes"];
}

- (NSString *)nameForSlot:(NSString *)slot {
    SREngineSource *source = self.sources[slot];
    return source.session.process.name ?: slot;
}

/// An app that appears with a saved own output while the free slots are taken plays on the macOS output.
- (void)parkIfOverLimit:(SREngineSource *)source {
    if ([SRFeatureGate.shared isEnabled:SRFeatureUnlimitedApps] || source.session.desiredDeviceUID.length == 0) return;
    NSString *slot = [self slotKeyForSource:source];
    if (slot == nil) return;
    NSOrderedSet *holders = [self slotHoldersExcluding:source.session.process.sourceIdentifier];
    if ([holders containsObject:slot] || holders.count < SRFreeRouteLimit) return;
    source.session.desiredDeviceUID = @"";
    [self.parkedApps addObject:slot];
    [self saveParked];
    SRLogEvent(@"license", @"free limit: %@ parked on the macOS output", SRJournalName(source));
    [self postNotice:SRTextF(@"notice.parkedOne", source.session.process.name ?: @"")];
}

/// Downgrade: keeps the SRFreeRouteLimit apps used most recently, the others play on the macOS output
/// with a note. Upgrade: every parked app gets its saved output back.
- (void)enforceRouteLimitAnnounce:(BOOL)announce {
    if ([SRFeatureGate.shared isEnabled:SRFeatureUnlimitedApps]) {
        if (self.parkedApps.count == 0) return;
        for (SREngineSource *source in self.sources.allValues) {
            NSString *slot = [self slotKeyForSource:source];
            if (slot == nil || ![self.parkedApps containsObject:slot]) continue;
            source.session.desiredDeviceUID = [self.defaults stringForKey:[self defaultsKey:@"device" source:source.session.process.sourceIdentifier]] ?: @"";
        }
        [self.parkedApps removeAllObjects];
        [self saveParked];
        return;
    }
    NSOrderedSet<NSString *> *holders = [self slotHoldersExcluding:nil];
    if (holders.count <= SRFreeRouteLimit) return;
    NSArray<NSString *> *byUse = [holders.array sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        double ua = [self.defaults doubleForKey:[@"SpotRoute.lastUse." stringByAppendingString:a]];
        double ub = [self.defaults doubleForKey:[@"SpotRoute.lastUse." stringByAppendingString:b]];
        if (ua != ub) return ua > ub ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    NSMutableSet<NSString *> *graceSlots = [NSMutableSet set];
    for (SREngineSource *source in self.sources.allValues) {
        NSString *slot = [self slotKeyForSource:source];
        if (slot != nil && source.gateGrace) [graceSlots addObject:slot];
    }
    NSMutableArray<NSString *> *parked = [NSMutableArray array];
    for (NSString *slot in [byUse subarrayWithRange:NSMakeRange(SRFreeRouteLimit, byUse.count - SRFreeRouteLimit)]) {
        if (![graceSlots containsObject:slot]) [parked addObject:slot];   // a playing app is never moved mid-track
    }
    if (parked.count == 0) return;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *slot in parked) [names addObject:[self nameForSlot:slot]];
    for (SREngineSource *source in self.sources.allValues) {
        NSString *slot = [self slotKeyForSource:source];
        if (slot != nil && [parked containsObject:slot]) source.session.desiredDeviceUID = @"";
    }
    [self.parkedApps addObjectsFromArray:parked];
    [self saveParked];
    SRLogEvent(@"license", @"free limit: %lu apps parked on the macOS output", (unsigned long)parked.count);
    if (announce || self.preview) [self postNotice:SRTextF(@"notice.parked", [names componentsJoinedByString:@", "])];
}

/// Every 30 s: which features above the key's tier actually carried sound. Only these days count
/// against the trial (docs/LICENSING.md).
- (void)proUsageTick:(NSTimer *)timer {
    (void)timer;
    [self endGateGracesQuietFor:60.0];
    SRFeatureGate *gate = SRFeatureGate.shared;
    NSMutableSet<NSString *> *playingSlots = [NSMutableSet set];
    for (SREngineSource *source in self.sources.allValues) {
        SRRouteSession *session = source.session;
        if (!session.router.isRunning || ![self isPlaying:source]) continue;
        NSString *slot = [self slotKeyForSource:source];
        if (slot != nil) {
            [self noteUse:slot];
            if (session.desiredDeviceUID.length > 0) [playingSlots addObject:slot];
        }
        NSString *subject = slot ?: session.process.sourceIdentifier ?: @"";
        if (!session.equalizerBypassed && session.equalizerOverride == nil && SRGainsActive(session.equalizerGains)
            && !SREqualizerGainsArePreset(session.equalizerGains)) {
            [gate featureDidWork:SRFeatureCustomEqualizer subject:subject];
        }
        if (!session.volumeLocked && session.volume < 0.999f) [gate featureDidWork:SRFeatureAppVolume subject:subject];
        if (self.tabsBySource[session.process.sourceIdentifier].isCaptured) {
            [gate featureDidWork:SRFeatureTabs subject:session.process.sourceIdentifier];
        }
    }
    if ([self routeSlotsUsed] > SRFreeRouteLimit && playingSlots.count > 0) {
        [gate featureDidWork:SRFeatureUnlimitedApps subject:@""];
    }
}

#pragma mark Diagnostics

- (NSString *)diagnosticsSummary {
    NSMutableString *text = [NSMutableString string];
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    [text appendFormat:@"SpotRoute %@ (%@) · macOS %@\n", info[@"CFBundleShortVersionString"] ?: @"?",
     info[@"CFBundleVersion"] ?: @"?", NSProcessInfo.processInfo.operatingSystemVersionString];
    [text appendFormat:@"Outputs (%lu):\n", (unsigned long)self.devices.count];
    for (SRDevice *device in self.devices) {
        [text appendFormat:@"- %@%@%@\n", device.name, device.isBluetooth ? @" · bluetooth" : @"",
         [device.uid isEqualToString:self.defaultOutputUID] ? @" · macOS output" : @""];
    }
    [self rebuildSnapshots];
    [text appendFormat:@"Apps (%lu):\n", (unsigned long)self.routes.count];
    for (SRAppRoute *route in self.routes) {
        // Page titles and sites are personal: a tab is written as its state only.
        NSString *label = route.isTab ? [NSString stringWithFormat:@"tab (%@)", route.isCaptured ? @"handed over"
                                         : (route.isPending ? @"waiting for click" : @"in browser")] : route.name;
        [text appendFormat:@"- %@ → %@ · vol %d%% · %@%@ · %@\n", label,
         route.deviceUID.length > 0 ? ([self deviceWithUID:route.deviceUID].name ?: @"missing device") : @"macOS",
         (int)lrintf(route.volume * 100.0f), route.isMuted ? @"muted · " : @"",
         route.isEqualizerActive ? @"EQ on" : @"EQ flat", SRRouteHealthPhaseName(route.phase)];
        if (route.checkIssue != SRSelfCheckIssueNone) [text appendFormat:@"  self-check: %@\n", SRSelfCheckLogName(route.checkIssue)];
    }
    return text;
}

#pragma mark Preview

- (SRAudioProcess *)previewProcess:(NSString *)bundle name:(NSString *)name {
    NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle];
    NSImage *icon = url != nil ? [NSWorkspace.sharedWorkspace iconForFile:url.path]
                               : [NSImage imageWithSystemSymbolName:@"app" accessibilityDescription:nil];
    return [[SRAudioProcess alloc] initWithObjectIDs:@[@(1000 + name.length)] processID:0
                                    bundleIdentifier:bundle name:name icon:icon ?: [[NSImage alloc] init]];
}

- (void)loadPreviewInventory {
    SRDeviceCapability *speaker = [[SRDeviceCapability alloc] initWithTransportType:kAudioDeviceTransportTypeBuiltIn
        outputChannels:2 nominalSampleRate:48000 latencyFrames:0 supportsVolume:YES supportsMute:YES];
    SRDeviceCapability *bluetooth = [[SRDeviceCapability alloc] initWithTransportType:kAudioDeviceTransportTypeBluetooth
        outputChannels:2 nominalSampleRate:48000 latencyFrames:0 supportsVolume:YES supportsMute:YES];
    NSArray<SRDevice *> *devices = @[
        [[SRDevice alloc] initWithDeviceID:1 uid:@"preview:mbp" name:@"Built-in Speakers" capability:speaker],
        [[SRDevice alloc] initWithDeviceID:2 uid:@"preview:speaker" name:@"Speaker" capability:bluetooth],
        [[SRDevice alloc] initWithDeviceID:3 uid:@"preview:phones" name:@"Headphones" capability:bluetooth],
        [[SRDevice alloc] initWithDeviceID:4 uid:@"preview:sd" name:@"Display" capability:speaker],
    ];
    NSMutableArray<SRAudioProcess *> *processes = [NSMutableArray arrayWithArray:@[
        [self previewProcess:@"preview.music" name:@"Music"],
        [self previewProcess:@"example.browser" name:@"Browser"],
        [self previewProcess:@"preview.chat" name:@"Chat"],
        [self previewProcess:@"preview.player" name:@"Player"],
        [[SRAudioProcess alloc] initWithObjectIDs:@[@501, @502] processID:0 bundleIdentifier:@"preview.calls" name:@"Calls"
                                             icon:[NSImage imageWithSystemSymbolName:@"app" accessibilityDescription:nil]],
    ]];
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    if ([arguments containsObject:@"--many"]) {
        for (NSString *name in @[@"Radio", @"Podcasts", @"Video Player", @"Game", @"Notes", @"Messenger", @"Recorder", @"Editor", @"Studio", @"Mixer", @"Synth", @"Drums", @"Meeting", @"Stream", @"Clips", @"Books", @"Movies", @"Lessons", @"Workout", @"Timer", @"Alarm", @"Maps", @"Terminal", @"Design", @"Team Chat"]) {
            [processes addObject:[self previewProcess:[@"preview." stringByAppendingString:name] name:name]];
        }
    }
    if ([arguments containsObject:@"--empty"]) [processes removeAllObjects];
    if ([arguments containsObject:@"--long-names"]) {
        processes[0] = [self previewProcess:@"preview.music"
                                       name:@"Music — Late Night Jazz Playlist For Long Evenings"];
    }
    [self.defaults setObject:@"preview:speaker" forKey:@"SpotRoute.device.app:preview.music"];
    [self.defaults setFloat:0.3f forKey:@"SpotRoute.volume.app:example.browser"];
    [self.defaults setObject:@"preview:phones" forKey:@"SpotRoute.device.app:preview.player"];
    [self.defaults setFloat:0.7f forKey:@"SpotRoute.volume.app:preview.player"];
    [self.defaults setObject:@[@5, @4, @3, @1, @0, @-1, @-1, @0, @1, @1] forKey:@"SpotRoute.eq.app:preview.music"];
    if ([arguments containsObject:@"--no-access"]) self.accessGranted = NO;
    self.previewAllDevices = devices;
    self.previewAbsentDevices = [NSMutableSet set];
    self.previewProcesses = processes;
    [self applyDevices:devices processes:processes changes:SRInventoryChangeAll];
    [self updateTabsService];
    [self postMessage:[self readyMessage]];
}

/// Preview browser tabs fed through the real bridge code (no socket). `--no-extension` shows the
/// browser without the extension, `--no-tabs` hides tabs.
- (void)loadPreviewTabs {
    NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
    if ([arguments containsObject:@"--no-extension"] || [arguments containsObject:@"--empty"] || self.tabsBridge == nil) return;
    [self.defaults setObject:@"preview:sd" forKey:@"SpotRoute.device.site:radio.example"];
    self.previewTabList = [NSMutableArray array];
    if (![arguments containsObject:@"--no-tabs"]) {
        [self.previewTabList addObject:[@{@"id": @101, @"title": @"Lo-fi beats radio", @"site": @"radio.example",
            @"audible": @YES, @"captured": @YES, @"rate": @48000,
            @"player": @{@"state": @"playing", @"title": @"", @"actions": @[@"play", @"pause", @"previoustrack", @"nexttrack"]}} mutableCopy]];
        [self.previewTabList addObject:[@{@"id": @102, @"title": @"Conference talk", @"site": @"video.example",
            @"audible": @YES, @"captured": @NO, @"rate": @48000,
            @"player": @{@"state": @"playing", @"title": @"", @"actions": @[@"play", @"pause"]}} mutableCopy]];
    }
    [self.tabsBridge handleMessage:@{@"t": @"tabs", @"tabs": self.previewTabList} fromBrowser:4242];
}

- (void)previewSetTabs:(NSArray<NSDictionary *> *)tabs {
    if (self.tabsBridge == nil) return;
    self.previewTabList = [NSMutableArray array];
    for (NSDictionary *tab in tabs) [self.previewTabList addObject:[tab mutableCopy]];
    [self.tabsBridge handleMessage:@{@"t": @"tabs", @"tabs": self.previewTabList} fromBrowser:4242];
}

- (void)previewSetSelfCheckIssue:(SRSelfCheckIssue)issue forSource:(NSString *)sourceID {
    self.sources[sourceID].previewCheckRaw = issue;
}

- (void)previewBrowserGone {
    [self.previewTabList removeAllObjects];
    [self.tabsBridge forgetBrowser:4242];
}

- (NSArray<NSNumber *> *)previewObjectIDsForSource:(NSString *)sourceID {
    return self.sources[sourceID].session.process.objectIDs ?: @[];
}

- (float)previewOutputVolumeForSource:(NSString *)sourceID {
    return self.sources[sourceID].session.router.volume;
}

- (BOOL)previewOutputMutedForSource:(NSString *)sourceID {
    return self.sources[sourceID].session.router.isMuted;
}

- (void)previewSetTab:(NSInteger)tabID captured:(BOOL)captured {
    for (NSMutableDictionary *item in self.previewTabList) {
        if ([item[@"id"] integerValue] == tabID) item[@"captured"] = @(captured);
    }
    if (!captured) [self.tabsBridge handleMessage:@{@"t": @"captureEnded", @"tab": @(tabID), @"reason": @"preview"} fromBrowser:4242];
    [self.tabsBridge handleMessage:@{@"t": @"tabs", @"tabs": self.previewTabList} fromBrowser:4242];
}

#pragma mark Scenario test (preview only)

- (void)previewApplyInventory:(SRInventoryChangeKind)changes {
    NSMutableArray<SRDevice *> *present = [NSMutableArray array];
    for (SRDevice *device in self.previewAllDevices) {
        if (![self.previewAbsentDevices containsObject:device.uid]) [present addObject:device];
    }
    [self applyDevices:present processes:[self.previewProcesses copy] changes:changes];
}

- (void)previewSetDevice:(NSString *)uid present:(BOOL)present {
    if (!self.preview) return;
    if (present) [self.previewAbsentDevices removeObject:uid]; else [self.previewAbsentDevices addObject:uid];
    [self previewApplyInventory:SRInventoryChangeDevices];
}

- (void)previewSetApp:(NSString *)bundleIdentifier name:(NSString *)name running:(BOOL)running {
    if (!self.preview) return;
    NSIndexSet *existing = [self.previewProcesses indexesOfObjectsPassingTest:^BOOL(SRAudioProcess *process, NSUInteger index, BOOL *stop) {
        (void)index; (void)stop; return [process.bundleIdentifier isEqualToString:bundleIdentifier];
    }];
    [self.previewProcesses removeObjectsAtIndexes:existing];
    if (running) [self.previewProcesses addObject:[self previewProcess:bundleIdentifier name:name]];
    [self previewApplyInventory:SRInventoryChangeProcesses];
}

- (void)previewSleepAndWake {
    if (!self.preview) return;
    [self willSleep:nil];
    [self didWake:nil];
}

- (void)previewSetAudible:(BOOL)audible forSource:(NSString *)sourceID {
    if (!self.preview) return;
    [self sourceFor:sourceID].lastAudibleAt = audible ? NSDate.timeIntervalSinceReferenceDate : 0;
}

- (void)previewEndQuietGraces {
    if (self.preview) [self endGateGracesQuietFor:0];
}

- (void)reconcilePreview:(SREngineSource *)source {
    BOOL needs = self.accessGranted && [self needsRouter:source];
    SRDevice *destination = [self destinationForSource:source];
    NSString *uid = source.session.desiredDeviceUID;
    BOOL lost = [NSProcessInfo.processInfo.arguments containsObject:@"--device-lost"]
        && [uid isEqualToString:@"preview:speaker"];
    BOOL reconnecting = [NSProcessInfo.processInfo.arguments containsObject:@"--reconnecting"]
        && [uid isEqualToString:@"preview:speaker"];
    SRRouteHealthPhase phase = !needs ? SRRouteHealthPhaseInactive
        : (lost || destination == nil) ? SRRouteHealthPhaseDestinationMissing
        : reconnecting ? SRRouteHealthPhaseRecovering : SRRouteHealthPhaseActive;
    source.session.routeHealth = [[SRRouteHealthSnapshot alloc] initWithPhase:phase reason:@"preview"
        destinationUID:uid retryAttempt:(reconnecting ? 3 : 0) sequence:0];
    BOOL playsByDefault = [@[@"Music", @"Browser"] containsObject:source.session.process.name]
        || [source.session.process.bundleIdentifier isEqualToString:@"preview.music"]
        || source.session.process.stream != nil;
    // previewPaused holds toggled sources: a toggle flips the default either way.
    BOOL playing = playsByDefault != [self.previewPaused containsObject:source.session.process.sourceIdentifier];
    source.flow = phase != SRRouteHealthPhaseActive ? SRRouteFlowNone
        : source.session.isMuted ? SRRouteFlowMuted : (playing ? SRRouteFlowPlaying : SRRouteFlowSilent);
}

- (void)previewTimerFired:(NSTimer *)timer {
    (void)timer;
    self.previewTick += 1;
    BOOL checkChanged = NO;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    for (SREngineSource *source in self.sources.allValues) {
        if ([self observeSelfCheck:source.previewCheckRaw forSource:source at:now]) checkChanged = YES;
    }
    if (checkChanged) { [self publishChange]; return; }
    if (self.windowVisible) [NSNotificationCenter.defaultCenter postNotificationName:SREngineDidChangeNotification object:self];
}

- (NSArray<NSNumber *> *)previewLevelsWithSeed:(NSUInteger)seed {
    BOOL anyPlaying = NO;
    for (SREngineSource *source in self.sources.allValues) anyPlaying = anyPlaying || source.flow == SRRouteFlowPlaying;
    if (!anyPlaying) return @[];
    NSMutableArray<NSNumber *> *levels = [NSMutableArray arrayWithCapacity:64];
    double t = self.previewTick * 0.12;
    for (NSUInteger band = 0; band < 64; band++) {
        double value = 0.55 + 0.25 * sin(t * 2.1 + band * 0.31 + seed) + 0.15 * sin(t * 5.3 + band * 0.07)
            - band * 0.006;
        [levels addObject:@(fmax(0.0, fmin(1.0, value)))];
    }
    return levels;
}

@end

#pragma mark - Self-test

BOOL SREngineSelfTest(NSError **error) {
    SREngine *engine = [SREngine previewEngine];
    [engine start];
    [engine rebuildSnapshots];
    NSString *failure = nil;
    SREngineSource *testPlayer = [engine sourceFor:@"app:preview.music"];
    __block NSInteger commands = 0;
    testPlayer.playerDeadline = NSProcessInfo.processInfo.systemUptime + 10;
    testPlayer.pendingPlayer = ^{ commands++; };
    [engine runPendingPlayer:testPlayer];
    [engine runPendingPlayer:testPlayer];
    testPlayer.playerDeadline = 0;
    testPlayer.pendingPlayer = ^{ commands++; };
    [engine runPendingPlayer:testPlayer];
    if (commands != 1) failure = @"player intent replayed or dropped";
    // An intent survives only for the source it was made for: a relaunched app is a new source.
    if (failure == nil && testPlayer != nil) {
        SREngineSource *stale = [[SREngineSource alloc] init];
        stale.session = testPlayer.session;
        stale.playerDeadline = NSProcessInfo.processInfo.systemUptime + 10;
        stale.pendingPlayer = ^{ commands++; };
        [engine runPendingPlayer:stale];
        if (commands != 1 || stale.pendingPlayer != nil) failure = @"player intent ran for a replaced source";
    }
    SRAppRoute *music = [engine routeWithSourceID:@"app:preview.music"];
    NSUInteger apps = 0;
    for (SRAppRoute *route in engine.routes) if (route.parentID == nil) apps += 1;
    if (apps != 5) failure = @"preview should list 5 apps";
    else if (music == nil || ![music.deviceUID isEqualToString:@"preview:speaker"]) failure = @"saved output not restored";
    else if (!music.isEqualizerActive) failure = @"saved EQ curve not restored";
    else if (!music.isRouted || music.phase != SRRouteHealthPhaseActive) failure = @"Music should be routed";
    if (failure == nil) {
        SRAppRoute *chat = [engine routeWithSourceID:@"app:preview.chat"];
        if (chat.isRouted) failure = @"untouched app must not be routed";
    }
    if (failure == nil) {
        // An EQ curve belongs to one output: switching outputs swaps curves and back again.
        [engine setDeviceUID:@"preview:phones" forSource:@"app:preview.music"];
        [engine rebuildSnapshots];
        if ([engine routeWithSourceID:@"app:preview.music"].isEqualizerActive) failure = @"new output should start flat";
        [engine setDeviceUID:@"preview:speaker" forSource:@"app:preview.music"];
        [engine rebuildSnapshots];
        if (failure == nil && ![engine routeWithSourceID:@"app:preview.music"].isEqualizerActive) failure = @"curve of the old output lost";
    }
    if (failure == nil) {
        [engine setEqualizerEnabled:NO forSource:@"app:preview.music"];
        [engine setDeviceUID:@"" forSource:@"app:preview.music"];
        [engine setEqualizerGains:SRFlatEqualizerGains() forSource:@"app:preview.music"];
        [engine rebuildSnapshots];
        if ([engine routeWithSourceID:@"app:preview.music"].isRouted) failure = @"follows macOS + flat EQ must not route";
    }
    if (failure == nil) {
        [engine setMuted:YES forSource:@"app:preview.chat"];
        [engine rebuildSnapshots];
        SRAppRoute *chat = [engine routeWithSourceID:@"app:preview.chat"];
        if (!chat.isRouted || chat.flow != SRRouteFlowMuted) failure = @"mute must route and show muted";
    }
    if (failure == nil && [engine.defaults objectForKey:@"SpotRoute.muted.app:preview.chat"] == nil) {
        failure = @"mute not persisted";
    }
    [engine stop];
    if (failure != nil && error != NULL) *error = SRError(1301, failure);
    return failure == nil;
}
