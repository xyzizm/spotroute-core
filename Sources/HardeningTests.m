#import "HardeningTests.h"

#import "AudioRouterTesting.h"
#import "CoreAudioHelpers.h"
#import "DeviceCapability.h"
#import "DestinationEQStore.h"
#import "DeviceRegistryTesting.h"
#import "RouteHealth.h"
#import "RouteActivity.h"
#import "VolumeKeys.h"
#import "LCDControls.h"
#import "UIComponents.h"
#import "RecoveryLearning.h"
#import "RouteSession.h"
#import "RouteStatusText.h"
#import "PixelFont.h"
#import "RouteCoordinator.h"
#import <AppKit/AppKit.h>
#import "SpectrumPipeline.h"

#import <AppKit/AppKit.h>
#import <float.h>
#import <math.h>

@interface SRSourceProviderFixture : NSObject <SRSourceProvider>
@property (nonatomic, copy) NSArray<SRAudioProcess *> *snapshot;
@property (nonatomic) NSUInteger reads;
@end
@implementation SRSourceProviderFixture
- (NSArray<SRAudioProcess *> *)sources {
    self.reads += 1;
    return self.snapshot;
}
@end

static BOOL SRSourceProviderSelfTest(NSError **error) {
    SRSourceProviderFixture *provider = [SRSourceProviderFixture new];
    NSImage *icon = [NSImage new];
    SRAudioProcess *first = [[SRAudioProcess alloc] initWithObjectIDs:@[@7, @3]
        processID:42 bundleIdentifier:@"org.example.source" name:@"Source" icon:icon];
    provider.snapshot = @[first];
    SRDeviceRegistry *registry = [[SRDeviceRegistry alloc] initWithSourceProvider:provider
        changeHandler:^(NSArray<SRDevice *> *devices, NSArray<SRAudioProcess *> *sources,
                        SRInventoryChangeKind changes) {
            (void)devices; (void)sources; (void)changes;
        }];
    NSArray<SRAudioProcess *> *old = [registry discoverSources];
    SRAudioProcess *replacement = [[SRAudioProcess alloc] initWithObjectIDs:@[@9, @3]
        processID:42 bundleIdentifier:@"org.example.source" name:@"Source" icon:icon];
    provider.snapshot = @[replacement];
    NSArray<SRAudioProcess *> *current = [registry discoverSources];
    BOOL valid = old.count == 1 && current.count == 1
        && [old.firstObject.objectIDs isEqualToArray:@[@3, @7]]
        && [current.firstObject.objectIDs isEqualToArray:@[@3, @9]]
        && [old.firstObject.sourceIdentifier isEqual:current.firstObject.sourceIdentifier]
        && provider.reads == 2 && !registry.isRunning;
    provider.snapshot = @[];
    valid = valid && [registry discoverSources].count == 0 && old.count == 1;
    if (!valid && error != NULL) {
        *error = SRError(111, @"SourceProvider lost identity, process membership or snapshot isolation.");
    }
    return valid;
}


typedef struct {
    NSUInteger createTapCalls;
    NSUInteger stopCalls;
    NSUInteger destroyIOProcCalls;
    NSUInteger destroyAggregateCalls;
    NSUInteger destroyTapCalls;
    NSUInteger destroyIOProcFailuresRemaining;
    NSUInteger destroyAggregateFailuresRemaining;
    NSUInteger destroyTapFailuresRemaining;
    AudioObjectID lastAggregateID;
    AudioObjectID lastTapID;
    AudioDeviceIOProcID lastIOProcID;
} SRSystemSpectrumLifecycleTestState;

static SRSystemSpectrumLifecycleTestState SRLifecycleTestState;

static OSStatus SRTestCreateProcessTap(CATapDescription *description, AudioObjectID *tapID) {
    (void)description;
    SRLifecycleTestState.createTapCalls += 1;
    if (tapID != NULL) {
        *tapID = 9001;
    }
    return noErr;
}

static OSStatus SRTestStopDevice(AudioDeviceID aggregateID, AudioDeviceIOProcID ioProcID) {
    SRLifecycleTestState.stopCalls += 1;
    SRLifecycleTestState.lastAggregateID = aggregateID;
    SRLifecycleTestState.lastIOProcID = ioProcID;
    return noErr;
}

static OSStatus SRTestDestroyIOProc(AudioDeviceID aggregateID, AudioDeviceIOProcID ioProcID) {
    SRLifecycleTestState.destroyIOProcCalls += 1;
    SRLifecycleTestState.lastAggregateID = aggregateID;
    SRLifecycleTestState.lastIOProcID = ioProcID;
    if (SRLifecycleTestState.destroyIOProcFailuresRemaining > 0) {
        SRLifecycleTestState.destroyIOProcFailuresRemaining -= 1;
        return kAudioHardwareUnspecifiedError;
    }
    return noErr;
}

static OSStatus SRTestDestroyAggregate(AudioObjectID aggregateID) {
    SRLifecycleTestState.destroyAggregateCalls += 1;
    SRLifecycleTestState.lastAggregateID = aggregateID;
    if (SRLifecycleTestState.destroyAggregateFailuresRemaining > 0) {
        SRLifecycleTestState.destroyAggregateFailuresRemaining -= 1;
        return kAudioHardwareUnspecifiedError;
    }
    return noErr;
}

static OSStatus SRTestDestroyProcessTap(AudioObjectID tapID) {
    SRLifecycleTestState.destroyTapCalls += 1;
    SRLifecycleTestState.lastTapID = tapID;
    if (SRLifecycleTestState.destroyTapFailuresRemaining > 0) {
        SRLifecycleTestState.destroyTapFailuresRemaining -= 1;
        return kAudioHardwareUnspecifiedError;
    }
    return noErr;
}

static const SRSystemSpectrumOperations SRTestSystemSpectrumOperations = {
    .createProcessTap = SRTestCreateProcessTap,
    .stopDevice = SRTestStopDevice,
    .destroyIOProc = SRTestDestroyIOProc,
    .destroyAggregate = SRTestDestroyAggregate,
    .destroyProcessTap = SRTestDestroyProcessTap,
};

static BOOL SRProcessObjectIDOrderingSelfTest(NSError **error) {
    NSImage *icon = [[NSImage alloc] initWithSize:NSMakeSize(1.0, 1.0)];
    SRAudioProcess *left = [[SRAudioProcess alloc]
                            initWithObjectIDs:@[@42, @7, @19, @3]
                            processID:100
                            bundleIdentifier:@"ru.spotroute.test"
                            name:@"Test"
                            icon:icon];
    SRAudioProcess *reordered = [[SRAudioProcess alloc]
                                 initWithObjectIDs:@[@19, @3, @42, @7]
                                 processID:100
                                 bundleIdentifier:@"ru.spotroute.test"
                                 name:@"Test"
                                 icon:icon];
    SRAudioProcess *changed = [[SRAudioProcess alloc]
                               initWithObjectIDs:@[@19, @3, @43, @7]
                               processID:100
                               bundleIdentifier:@"ru.spotroute.test"
                               name:@"Test"
                               icon:icon];
    NSArray<NSNumber *> *expected = @[@3, @7, @19, @42];
    if (![left.sourceIdentifier isEqualToString:@"app:ru.spotroute.test"]
        || ![left.objectIDs isEqualToArray:expected]
        || ![left.objectIDs isEqualToArray:reordered.objectIDs]
        || [left.objectIDs isEqualToArray:changed.objectIDs]) {
        if (error != NULL) {
            *error = SRError(41, @"Порядок Core Audio process IDs не нормализован.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRProcessOwnershipSelfTest(NSError **error) {
    NSArray<NSString *> *regular = @[@"example.browser", @"com.example.Player"];
    NSString *headlessHelper = SRCanonicalBundleIdentifierForAudioProcess(
        @"example.browser.helper", nil, NO, regular);
    NSString *directApplication = SRCanonicalBundleIdentifierForAudioProcess(
        @"com.example.Player", @"com.example.Player", YES, regular);
    NSString *unrelated = SRCanonicalBundleIdentifierForAudioProcess(
        @"example.browserbeta.helper", nil, NO, regular);
    if (![headlessHelper isEqualToString:@"example.browser"]
        || ![directApplication isEqualToString:@"com.example.Player"]
        || unrelated != nil) {
        if (error != NULL) {
            *error = SRError(74, @"Helper-процесс не сопоставлен логическому аудиоисточнику.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRDeviceRegistrySelfTest(NSError **error) {
    NSMutableArray<SRDevice *> *deviceSnapshot = [NSMutableArray arrayWithCapacity:128];
    NSMutableArray<SRAudioProcess *> *processSnapshot = [NSMutableArray arrayWithCapacity:128];
    SRDeviceCapability *capability = [[SRDeviceCapability alloc]
        initWithTransportType:kAudioDeviceTransportTypeUnknown outputChannels:2
        nominalSampleRate:48000 latencyFrames:128 supportsVolume:YES supportsMute:YES];
    NSImage *icon = [NSImage new];
    for (NSUInteger index = 0; index < 128; index++) {
        [deviceSnapshot addObject:[[SRDevice alloc]
            initWithDeviceID:(AudioDeviceID)(1000 + index)
            uid:[NSString stringWithFormat:@"device-%lu", (unsigned long)index]
            name:[NSString stringWithFormat:@"Output %lu", (unsigned long)index]
            capability:capability]];
        [processSnapshot addObject:[[SRAudioProcess alloc]
            initWithObjectIDs:@[@(2000 + index)] processID:(pid_t)(3000 + index)
            bundleIdentifier:[NSString stringWithFormat:@"org.example.source-%lu", (unsigned long)index]
            name:[NSString stringWithFormat:@"Source %lu", (unsigned long)index]
            icon:icon]];
    }
    __block NSUInteger deviceReads = 0;
    __block NSUInteger processReads = 0;
    __block NSUInteger deliveries = 0;
    __block NSUInteger deliveredDeviceCount = 0;
    __block NSUInteger deliveredProcessCount = 0;
    __block SRInventoryChangeKind deliveredChanges = SRInventoryChangeNone;
    SRDeviceRegistry *registry = [[SRDeviceRegistry alloc]
        initWithDevicesProvider:^NSArray<SRDevice *> *{
            deviceReads += 1;
            return deviceSnapshot;
        }
        processesProvider:^NSArray<SRAudioProcess *> *{
            processReads += 1;
            return processSnapshot;
        }
        changeHandler:^(NSArray<SRDevice *> *devices,
                        NSArray<SRAudioProcess *> *processes,
                        SRInventoryChangeKind changes) {
            deliveredDeviceCount = devices.count;
            deliveredProcessCount = processes.count;
            deliveries += 1;
            deliveredChanges |= changes;
        }];
    [registry startWithoutListenersForTesting];
    [registry simulateChangeForTesting:SRInventoryChangeDevices];
    [registry simulateChangeForTesting:SRInventoryChangeProcesses];
    [registry simulateChangeForTesting:SRInventoryChangeDefaults];
    [registry flushPendingChangeForTesting];
    BOOL coalesced = deliveries == 1 && deviceReads == 1 && processReads == 1
        && deliveredChanges == SRInventoryChangeAll;
    [registry refreshProcessesNow];
    BOOL sourceHeartbeat = deliveries == 2 && deviceReads == 1 && processReads == 2;
    [registry stop];
    [registry simulateChangeForTesting:SRInventoryChangeAll];
    [registry flushPendingChangeForTesting];
    [registry startWithoutListenersForTesting];
    [registry simulateChangeForTesting:SRInventoryChangeProcesses];
    [registry flushPendingChangeForTesting];
    BOOL restarted = deliveries == 3
        && deliveredChanges == SRInventoryChangeAll
        && deviceReads == 2
        && processReads == 3;
    [registry stop];
    BOOL selectorsMapped = SRInventoryChangeKindForSelector(kAudioHardwarePropertyDevices)
            == SRInventoryChangeDevices
        && SRInventoryChangeKindForSelector(kAudioHardwarePropertyProcessObjectList)
            == SRInventoryChangeProcesses
        && SRInventoryChangeKindForSelector(kAudioHardwarePropertyDefaultOutputDevice)
            == SRInventoryChangeDefaults
        && SRInventoryChangeKindForSelector(kAudioObjectPropertyName)
            == SRInventoryChangeNone;
    BOOL uncappedInventory = deliveredDeviceCount == deviceSnapshot.count
        && deliveredProcessCount == processSnapshot.count;
    if (!coalesced || !sourceHeartbeat || !restarted || !selectorsMapped
        || !uncappedInventory || registry.isRunning) {
        if (error != NULL) {
            *error = SRError(73, @"Device Registry ограничил inventory, не объединил события или доставил stale callback.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRRouteSessionSelfTest(NSError **error) {
    NSArray<NSNumber *> *flat = @[@0, @0, @0, @0, @0, @0, @0, @0, @0, @0];
    SRRouteSession *session = [[SRRouteSession alloc] initWithEqualizerGains:flat];
    if ([session needsRouterWithNativeVolume:NO]) {
        if (error != NULL) {
            *error = SRError(74, @"Новая Route Session ошибочно требует аудиомаршрут.");
        }
        return NO;
    }
    session.visualizerActive = YES;
    if ([session needsRouterWithNativeVolume:NO]) {
        if (error != NULL) {
            *error = SRError(78, @"Пассивный визуализатор ошибочно запускает аудиомаршрут.");
        }
        return NO;
    }
    session.visualizerActive = NO;
    session.equalizerGains = @[@0.01f, @0, @0, @0, @0, @0, @0, @0, @0, @0];
    if (![session needsRouterWithNativeVolume:YES]) {
        if (error != NULL) {
            *error = SRError(77, @"Route Session потеряла граничное значение активного EQ.");
        }
        return NO;
    }
    session.volume = 0.42f;
    // Bypass preserves the curve, avoids an unnecessary route, and survives router replacement.
    session.volume = 1.0f;
    NSArray *savedCurve = session.equalizerGains;
    session.equalizerBypassed = YES;
    [session replaceRouter];
    if ([session needsRouterWithNativeVolume:NO]
        || ![session.equalizerGains isEqualToArray:savedCurve]
        || ![session.router.equalizerGains isEqualToArray:flat]) {
        if (error != NULL) { *error = SRError(79, @"EQ bypass потерял кривую или создал маршрут."); }
        return NO;
    }
    session.equalizerBypassed = NO;
    session.volume = 0.42f;
    session.muted = YES;
    session.equalizerGains = @[@3, @0, @0, @0, @0, @0, @0, @0, @0, @0];
    [session applyControlsWithNativeVolume:NO];
    SRAudioRouter *oldRouter = session.router;
    [session markAppliedDeviceID:55];
    [session replaceRouter];
    [session updateHealthWithNeedsRoute:YES
                  destinationAvailable:NO
                         destinationUID:@"missing"
                                 reason:SRRouteHealthReasonDestinationUnavailable];
    BOOL valid = [session needsRouterWithNativeVolume:NO]
        && session.router != oldRouter
        && session.appliedDeviceID == kAudioObjectUnknown
        && fabsf(session.router.volume - 0.42f) < 0.001f
        && session.router.isMuted
        && session.routeHealth.phase == SRRouteHealthPhaseDestinationMissing
        && session.routeHealth.sequence == 1
        && [session.routeHealth.destinationUID isEqualToString:@"missing"];
    [session stop];
    if (!valid || session.routeRecovery.isActive) {
        if (error != NULL) {
            *error = SRError(75, @"Route Session потеряла настройки или lifecycle состояния.");
        }
        return NO;
    }
    // Audit P0-1: a feature lock never lifts an attenuation already in place.
    SRRouteSession *locked = [[SRRouteSession alloc] initWithEqualizerGains:flat];
    locked.volume = 0.2f;
    [locked applyControlsWithNativeVolume:NO];
    float before = locked.router.volume;
    locked.volumeLocked = YES;
    [locked applyControlsWithNativeVolume:NO];
    if (locked.router.volume > before + 0.0001f || locked.outputVolume > 0.2001f
        || ![locked needsRouterWithNativeVolume:NO]) {
        if (error != NULL) { *error = SRError(80, @"A volume lock made the source louder (or dropped its route)."); }
        return NO;
    }
    return YES;
}

static BOOL SRDeviceCapabilitySelfTest(NSError **error) {
    SRDeviceCapability *capability = [[SRDeviceCapability alloc]
        initWithTransportType:kAudioDeviceTransportTypeBluetooth
        outputChannels:2
        nominalSampleRate:44100
        latencyFrames:512
        supportsVolume:YES
        supportsMute:NO];
    SRDevice *device = [[SRDevice alloc] initWithDeviceID:7
                                                     uid:@"test"
                                                    name:@"Test"
                                              capability:capability];
    if (device.capability != capability || !device.isBluetooth
        || device.outputChannels != 2
        || device.capability.nominalSampleRate != 44100
        || device.capability.latencyFrames != 512
        || !device.capability.supportsVolume
        || device.capability.supportsMute) {
        if (error != NULL) {
            *error = SRError(76, @"Device Capability потеряла снимок возможностей устройства.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRSystemSpectrumLifecycleSelfTest(NSError **error) {
    memset(&SRLifecycleTestState, 0, sizeof(SRLifecycleTestState));
    SRLifecycleTestState.destroyIOProcFailuresRemaining = 21;
    SRSystemSpectrumMonitor *monitor = [[SRSystemSpectrumMonitor alloc] init];
    AudioDeviceIOProcID originalIOProcID = (AudioDeviceIOProcID)(uintptr_t)303;
    [monitor configureTestOperations:&SRTestSystemSpectrumOperations
                               tapID:101
                         aggregateID:202
                            ioProcID:originalIOProcID];
    NSError *startError = nil;
    if ([monitor startWithError:&startError]
        || startError == nil
        || SRLifecycleTestState.createTapCalls != 0
        || ![monitor hasTapID:101 aggregateID:202 ioProcID:originalIOProcID]
        || SRLifecycleTestState.destroyIOProcCalls != 21
        || SRLifecycleTestState.destroyAggregateCalls != 0
        || SRLifecycleTestState.destroyTapCalls != 0) {
        if (error != NULL) {
            *error = SRError(43, @"Новый system tap разрешён после неполной очистки либо старые IDs потеряны.");
        }
        return NO;
    }
    NSError *retryError = nil;
    if (![monitor stopWithError:&retryError]
        || retryError != nil
        || ![monitor hasTapID:kAudioObjectUnknown
                  aggregateID:kAudioObjectUnknown
                     ioProcID:NULL]
        || SRLifecycleTestState.lastTapID != 101
        || SRLifecycleTestState.lastAggregateID != 202
        || SRLifecycleTestState.lastIOProcID != originalIOProcID
        || SRLifecycleTestState.destroyIOProcCalls != 22
        || SRLifecycleTestState.destroyAggregateCalls != 1
        || SRLifecycleTestState.destroyTapCalls != 1) {
        if (error != NULL) {
            *error = SRError(44, @"Повторная очистка не освободила исходные Core Audio ресурсы.");
        }
        return NO;
    }
    NSUInteger stopCalls = SRLifecycleTestState.stopCalls;
    NSUInteger destroyCalls = SRLifecycleTestState.destroyIOProcCalls;
    if (![monitor stopWithError:&retryError]
        || SRLifecycleTestState.stopCalls != stopCalls
        || SRLifecycleTestState.destroyIOProcCalls != destroyCalls
        || SRLifecycleTestState.destroyAggregateCalls != 1
        || SRLifecycleTestState.destroyTapCalls != 1) {
        if (error != NULL) {
            *error = SRError(45, @"Повторный stop системного анализатора не идемпотентен.");
        }
        return NO;
    }

    memset(&SRLifecycleTestState, 0, sizeof(SRLifecycleTestState));
    SRLifecycleTestState.destroyAggregateFailuresRemaining = 1;
    monitor = [[SRSystemSpectrumMonitor alloc] init];
    [monitor configureTestOperations:&SRTestSystemSpectrumOperations
                               tapID:401
                         aggregateID:402
                            ioProcID:NULL];
    startError = nil;
    if ([monitor startWithError:&startError]
        || startError == nil
        || SRLifecycleTestState.createTapCalls != 0
        || ![monitor hasTapID:401 aggregateID:402 ioProcID:NULL]
        || SRLifecycleTestState.destroyAggregateCalls != 1
        || SRLifecycleTestState.destroyTapCalls != 0
        || ![monitor stopWithError:&retryError]
        || ![monitor hasTapID:kAudioObjectUnknown
                  aggregateID:kAudioObjectUnknown
                     ioProcID:NULL]
        || SRLifecycleTestState.destroyAggregateCalls != 2
        || SRLifecycleTestState.destroyTapCalls != 1) {
        if (error != NULL) {
            *error = SRError(48, @"Отказ удаления aggregate device не сохранил ресурсы для retry.");
        }
        return NO;
    }

    memset(&SRLifecycleTestState, 0, sizeof(SRLifecycleTestState));
    SRLifecycleTestState.destroyTapFailuresRemaining = 1;
    monitor = [[SRSystemSpectrumMonitor alloc] init];
    [monitor configureTestOperations:&SRTestSystemSpectrumOperations
                               tapID:501
                         aggregateID:kAudioObjectUnknown
                            ioProcID:NULL];
    startError = nil;
    if ([monitor startWithError:&startError]
        || startError == nil
        || SRLifecycleTestState.createTapCalls != 0
        || ![monitor hasTapID:501 aggregateID:kAudioObjectUnknown ioProcID:NULL]
        || SRLifecycleTestState.destroyTapCalls != 1
        || ![monitor stopWithError:&retryError]
        || ![monitor hasTapID:kAudioObjectUnknown
                  aggregateID:kAudioObjectUnknown
                     ioProcID:NULL]
        || SRLifecycleTestState.destroyTapCalls != 2) {
        if (error != NULL) {
            *error = SRError(49, @"Отказ удаления process tap не сохранил ресурс для retry.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRSpectrumTapStateSelfTest(NSError **error) {
    struct {
        BOOL enabled;
        BOOL ready;
        BOOL installed;
        SRSpectrumTapAction expected;
    } cases[] = {
        {NO, NO, NO, SRSpectrumTapActionNone},
        {YES, NO, NO, SRSpectrumTapActionNone},
        {NO, YES, NO, SRSpectrumTapActionNone},
        {YES, YES, NO, SRSpectrumTapActionInstall},
        {YES, YES, YES, SRSpectrumTapActionNone},
        {NO, YES, YES, SRSpectrumTapActionRemove},
    };
    for (NSUInteger index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
        SRSpectrumTapAction actual = SRSpectrumTapActionForState(cases[index].enabled,
                                                                 cases[index].ready,
                                                                 cases[index].installed);
        if (actual != cases[index].expected) {
            if (error != NULL) {
                *error = SRError(46, @"Переход состояния spectrum tap определён неверно.");
            }
            return NO;
        }
    }

    BOOL ready = NO;
    BOOL installed = NO;
    NSUInteger installs = 0;
    NSUInteger removals = 0;
    BOOL desiredStates[] = {YES, YES, NO, NO, YES};
    BOOL graphStates[] = {NO, YES, YES, YES, YES};
    for (NSUInteger index = 0; index < 5; index++) {
        ready = graphStates[index];
        SRSpectrumTapAction action = SRSpectrumTapActionForState(desiredStates[index],
                                                                 ready,
                                                                 installed);
        if (action == SRSpectrumTapActionInstall) {
            installs += 1;
            installed = YES;
        } else if (action == SRSpectrumTapActionRemove) {
            removals += 1;
            installed = NO;
        }
    }
    if (SRSpectrumTapActionForState(NO, ready, installed) == SRSpectrumTapActionRemove) {
        removals += 1;
        installed = NO;
    }
    if (installs != 2 || removals != 2 || installed) {
        if (error != NULL) {
            *error = SRError(47, @"Spectrum tap не соблюдает идемпотентный lifecycle.");
        }
        return NO;
    }
    return YES;
}

static BOOL SRRouteHealthSelfTest(NSError **error) {
    struct {
        BOOL needsRoute;
        BOOL running;
        BOOL destinationAvailable;
        SRRouteHealthPhase expected;
        __unsafe_unretained NSString *name;
    } cases[] = {
        {NO, NO, NO, SRRouteHealthPhaseInactive, @"inactive"},
        {YES, YES, YES, SRRouteHealthPhaseActive, @"active"},
        {YES, NO, YES, SRRouteHealthPhaseRecovering, @"recovering"},
        {YES, NO, NO, SRRouteHealthPhaseDestinationMissing, @"destination-missing"},
        {YES, YES, NO, SRRouteHealthPhaseDestinationMissing, @"destination-missing"},
    };
    for (NSUInteger index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
        SRRouteHealthPhase phase = SRRouteHealthResolvePhase(cases[index].needsRoute,
                                                             cases[index].running,
                                                             cases[index].destinationAvailable);
        if (phase != cases[index].expected
            || ![SRRouteHealthPhaseName(phase) isEqualToString:cases[index].name]) {
            if (error != NULL) {
                *error = SRError(61, @"Route Health неверно классифицировал состояние маршрута.");
            }
            return NO;
        }
    }
    if (!SRRouteRecoveryShouldBegin(NO, YES, NO)
        || SRRouteRecoveryShouldBegin(YES, YES, NO)
        || SRRouteRecoveryShouldBegin(NO, NO, NO)
        || SRRouteRecoveryShouldBegin(NO, YES, YES)) {
        if (error != NULL) {
            *error = SRError(62, @"Route recovery допускает подавленный или повторный запуск.");
        }
        return NO;
    }
    NSMutableString *reason = [@"start-failed" mutableCopy];
    NSMutableString *destinationUID = [@"test-device" mutableCopy];
    SRRouteHealthSnapshot *snapshot = [[SRRouteHealthSnapshot alloc]
                                       initWithPhase:SRRouteHealthPhaseRecovering
                                       reason:reason
                                       destinationUID:destinationUID
                                       retryAttempt:3
                                       sequence:9];
    [reason setString:@"mutated"];
    [destinationUID setString:@"mutated"];
    if (snapshot.phase != SRRouteHealthPhaseRecovering
        || ![snapshot.reason isEqualToString:@"start-failed"]
        || ![snapshot.destinationUID isEqualToString:@"test-device"]
        || snapshot.retryAttempt != 3
        || snapshot.sequence != 9) {
        if (error != NULL) {
            *error = SRError(63, @"Route Health snapshot не является стабильным снимком состояния.");
        }
        return NO;
    }
    for (NSUInteger cycle = 0; cycle < 500; cycle++) {
        if (SRRouteHealthResolvePhase(YES, YES, YES) != SRRouteHealthPhaseActive
            || SRRouteHealthResolvePhase(YES, NO, NO)
                != SRRouteHealthPhaseDestinationMissing
            || SRRouteHealthResolvePhase(YES, NO, YES) != SRRouteHealthPhaseRecovering
            || SRRouteHealthResolvePhase(NO, NO, YES) != SRRouteHealthPhaseInactive) {
            if (error != NULL) {
                *error = SRError(64, @"Rapid-toggle Route Health потерял детерминированный переход.");
            }
            return NO;
        }
    }

    SRRouteRecoveryTracker *tracker = [[SRRouteRecoveryTracker alloc] init];
    if (![tracker beginIfAllowedWithRoutingSuppressed:NO needsRoute:YES]) {
        if (error != NULL) {
            *error = SRError(65, @"Route recovery не запустился для требуемого маршрута.");
        }
        return NO;
    }
    NSUInteger generation = tracker.generation;
    if ([tracker beginIfAllowedWithRoutingSuppressed:NO needsRoute:YES]
        || tracker.generation != generation) {
        if (error != NULL) {
            *error = SRError(66, @"Route recovery создал повторную цепочку таймеров.");
        }
        return NO;
    }
    NSTimeInterval expectedDelays[] = {0.25, 0.5, 1.0, 2.0, 4.0, 5.0, 5.0, 5.0};
    for (NSUInteger index = 0;
         index < sizeof(expectedDelays) / sizeof(expectedDelays[0]);
         index++) {
        NSTimeInterval delay = [tracker nextDelay];
        if (fabs(delay - expectedDelays[index]) > DBL_EPSILON) {
            if (error != NULL) {
                *error = SRError(67, @"Route recovery нарушил ограниченную шкалу backoff.");
            }
            return NO;
        }
    }
    if (tracker.attempt != 6 || ![tracker isCurrentGeneration:generation]) {
        if (error != NULL) {
            *error = SRError(68, @"Route recovery не ограничил attempt или потерял поколение.");
        }
        return NO;
    }
    [tracker cancel];
    if (tracker.isActive || tracker.attempt != 0
        || [tracker isCurrentGeneration:generation]
        || tracker.generation <= generation) {
        if (error != NULL) {
            *error = SRError(69, @"Отмена recovery не инвалидировала устаревший callback.");
        }
        return NO;
    }
    if ([tracker beginIfAllowedWithRoutingSuppressed:YES needsRoute:YES]
        || [tracker beginIfAllowedWithRoutingSuppressed:NO needsRoute:NO]) {
        if (error != NULL) {
            *error = SRError(70, @"Recovery запущен при подавленном или ненужном маршруте.");
        }
        return NO;
    }
    NSUInteger previousGeneration = tracker.generation;
    for (NSUInteger cycle = 0; cycle < 20; cycle++) {
        if (![tracker beginIfAllowedWithRoutingSuppressed:NO needsRoute:YES]
            || [tracker beginIfAllowedWithRoutingSuppressed:NO needsRoute:YES]
            || tracker.generation <= previousGeneration
            || [tracker nextDelay] != 0.25) {
            if (error != NULL) {
                *error = SRError(71, @"Recovery lifecycle нестабилен при повторных отказах.");
            }
            return NO;
        }
        previousGeneration = tracker.generation;
        [tracker cancel];
        if (tracker.isActive || tracker.attempt != 0
            || tracker.generation <= previousGeneration) {
            if (error != NULL) {
                *error = SRError(72, @"Recovery lifecycle не завершил цикл очистки.");
            }
            return NO;
        }
        previousGeneration = tracker.generation;
    }
    return YES;
}

static BOOL SRRouteStatusTextSelfTest(NSError **error) {
    struct { SRRouteHealthPhase phase; BOOL pending; BOOL system; NSString *name; NSString *flow; NSString *expected; } cases[] = {
        {SRRouteHealthPhaseInactive, NO, YES, nil, nil, @"Как в macOS"},
        {SRRouteHealthPhaseInactive, NO, NO, @"Speaker", nil, @"Остановлен"},
        {SRRouteHealthPhaseActive, NO, NO, @"Speaker", nil, @"→ Speaker"},
        {SRRouteHealthPhaseActive, NO, NO, nil, nil, @"Направлено"},
        {SRRouteHealthPhaseActive, NO, NO, @"Speaker", @"Тишина источника", @"Тишина источника"},
        {SRRouteHealthPhaseRecovering, NO, NO, @"Speaker", nil, @"Переподключение…"},
        {SRRouteHealthPhaseDestinationMissing, NO, NO, @"Speaker", nil, @"Ждёт «Speaker»"},
        {SRRouteHealthPhaseDestinationMissing, NO, NO, nil, nil, @"Устройство отключено"},
        {SRRouteHealthPhaseActive, YES, NO, @"Speaker", nil, @"Нет доступа к аудио"},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSString *title = SRRouteStatusTitle(cases[i].phase, cases[i].pending, cases[i].system,
                                             cases[i].name, cases[i].flow);
        if (![title isEqualToString:cases[i].expected]) {
            if (error != NULL) {
                *error = SRError(120, [NSString stringWithFormat:@"Route status %zu: %@ != %@",
                                       i, title, cases[i].expected]);
            }
            return NO;
        }
    }
    BOOL summaryOK = [SRRouteStatusSummary(0, 0, 0, NO) isEqualToString:@"Все приложения звучат как в macOS"]
        && [SRRouteStatusSummary(2, 0, 0, NO) containsString:@"2"]
        && [SRRouteStatusSummary(2, 1, 0, NO) hasPrefix:@"Переподключается"]
        && [SRRouteStatusSummary(2, 1, 1, NO) hasPrefix:@"Ждут устройство"]
        && [SRRouteStatusSummary(2, 1, 1, YES) hasPrefix:@"Нет доступа"];
    if (!summaryOK) {
        if (error != NULL) { *error = SRError(121, @"Route status summary priority failed."); }
        return NO;
    }
    return YES;
}

static BOOL SRPixelFontSelfTest(NSError **error) {
    NSFont *font = SRPixelFont(8.0);
    NSCharacterSet *covered = font.coveredCharacterSet;
    NSString *sample = @"АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя→…«»%0123456789";
    BOOL cyrillic = YES;
    for (NSUInteger i = 0; i < sample.length; i++) {
        cyrillic = cyrillic && [covered characterIsMember:[sample characterAtIndex:i]];
    }
    if (!SRPixelFontAvailable() || !cyrillic) {
        if (error != NULL) { *error = SRError(122, @"Bundled pixel font missing or lacks Cyrillic."); }
        return NO;
    }
    return YES;
}

@interface SRFakeRouter : SRAudioRouter
@property (nonatomic) BOOL shouldFail;
@property (nonatomic) BOOL fakeRunning;
@property (nonatomic) BOOL stopped;
@property (nonatomic, copy) NSString *fakeDestinationUID;
@property (nonatomic, copy) NSArray<NSNumber *> *fakeObjectIDs;
@end

@implementation SRFakeRouter
- (BOOL)startWithProcessObjectIDs:(NSArray<NSNumber *> *)processObjectIDs
                       sourceName:(NSString *)sourceName
                           device:(SRDevice *)device
                            error:(NSError **)error {
    (void)sourceName;
    if (self.shouldFail) {
        if (error != NULL) { *error = SRError(130, @"fake start failure"); }
        return NO;
    }
    self.fakeRunning = YES;
    self.fakeDestinationUID = device.uid;
    self.fakeObjectIDs = processObjectIDs;
    return YES;
}
- (void)stop { self.stopped = YES; self.fakeRunning = NO; }
- (BOOL)isRunning { return self.fakeRunning; }
- (NSString *)destinationUID { return self.fakeDestinationUID; }
- (NSArray<NSNumber *> *)processObjectIDs { return self.fakeObjectIDs ?: @[]; }
@end

static BOOL SRRouteCoordinatorSelfTest(NSError **error) {
    __block BOOL nextFails = NO;
    SRRouteCoordinator *coordinator = [[SRRouteCoordinator alloc] initWithRouterFactory:^SRAudioRouter *{
        SRFakeRouter *router = [[SRFakeRouter alloc] init];
        router.shouldFail = nextFails;
        return router;
    }];
    SRRouteSession *session = [[SRRouteSession alloc] initWithEqualizerGains:@[@0, @0, @0, @0, @0, @0, @0, @0, @0, @0]];
    session.process = [[SRAudioProcess alloc] initWithObjectIDs:@[@41, @42] processID:1
                                               bundleIdentifier:@"test.app" name:@"Test" icon:[[NSImage alloc] init]];
    session.router = [[SRFakeRouter alloc] init];
    SRDevice *speaker = [[SRDevice alloc] initWithDeviceID:7 uid:@"speaker" name:@"Speaker" transportType:0 outputChannels:2];
    SRDevice *usb = [[SRDevice alloc] initWithDeviceID:8 uid:@"usb" name:@"USB" transportType:0 outputChannels:2];
    BOOL (^available)(NSString *) = ^BOOL(NSString *uid) { return [uid isEqualToString:@"speaker"]; };

    SRRouteApplyOutcome first = [coordinator applySession:session destination:speaker holdingDevice:nil
                                             nativeVolume:NO destinationAvailable:available error:nil];
    SRFakeRouter *speakerRouter = (SRFakeRouter *)session.router;
    SRRouteApplyOutcome again = [coordinator applySession:session destination:speaker holdingDevice:nil
                                             nativeVolume:NO destinationAvailable:available error:nil];
    nextFails = YES;
    SRRouteApplyOutcome failed = [coordinator applySession:session destination:usb holdingDevice:nil
                                              nativeVolume:NO destinationAvailable:available error:nil];
    BOOL keptOld = session.router == speakerRouter && !speakerRouter.stopped && !speakerRouter.isOutputSuppressed;
    nextFails = NO;
    SRRouteApplyOutcome swapped = [coordinator applySession:session destination:usb holdingDevice:nil
                                               nativeVolume:NO destinationAvailable:available error:nil];
    BOOL madeBeforeBreak = session.router != speakerRouter && speakerRouter.stopped
        && session.appliedDeviceID == 8 && [session.router.destinationUID isEqualToString:@"usb"];
    SRRouteApplyOutcome missing = [coordinator applySession:session destination:nil holdingDevice:speaker
                                               nativeVolume:NO destinationAvailable:available error:nil];
    BOOL heldSilent = session.router.isOutputSuppressed && session.router.isRunning;

    if (first != SRRouteApplyOutcomeStarted || again != SRRouteApplyOutcomeAlreadyCorrect
        || failed != SRRouteApplyOutcomeStartFailed || !keptOld
        || swapped != SRRouteApplyOutcomeStarted || !madeBeforeBreak
        || missing != SRRouteApplyOutcomeHolding || !heldSilent) {
        if (error != NULL) { *error = SRError(131, @"Route coordinator broke make-before-break or hold-in-silence."); }
        return NO;
    }
    return YES;
}

static BOOL SRRecoveryLearningSelfTest(NSError **error) {
    NSString *suite = @"ru.spotroute.tests.learning";
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults removePersistentDomainForName:suite];
    SRRecoveryLearning *learning = [[SRRecoveryLearning alloc] initWithDefaults:defaults];
    NSString *key = [SRRecoveryLearning keyForApplication:@"app" device:@"speaker"];
    BOOL valid = fabs([learning delayForKey:key baseline:0.25] - 0.25) < 0.001;
    for (NSUInteger round = 0; round < 3; round++) {
        [learning recordFailureForKey:key];
        [learning recordFailureForKey:key];
        [learning recordStableRecoveryForKey:key];
        if (round < 2) { valid = valid && [learning delayForKey:key baseline:0.25] == 0.25; }
    }
    double learned = [learning delayForKey:key baseline:0.25];
    valid = valid && learned > 0.25 && learned <= 2.0
        && [learning delayForKey:key baseline:5] == 5;
    SRRecoveryLearning *reloaded = [[SRRecoveryLearning alloc] initWithDefaults:defaults];
    valid = valid && [reloaded delayForKey:key baseline:0.25] == learned;
    [reloaded recordStableRecoveryForKey:key]; // No pending failure: cannot manufacture evidence.
    valid = valid && [reloaded delayForKey:key baseline:0.25] == learned;
    [reloaded recordFailureForKey:key];
    [reloaded discardEpisodeForKey:key];
    [reloaded recordStableRecoveryForKey:key];
    valid = valid && [reloaded delayForKey:key baseline:0.25] == learned;
    NSUInteger generation = reloaded.generation;
    reloaded.enabled = NO;
    valid = valid && reloaded.generation != generation && [reloaded delayForKey:key baseline:0.25] == 0.25;
    [reloaded recordFailureForKey:key];
    [reloaded recordStableRecoveryForKey:key];
    reloaded.enabled = YES;
    valid = valid && [reloaded delayForKey:key baseline:0.25] == learned;
    for (NSUInteger round = 0; round < 20; round++) {
        [reloaded recordFailureForKey:key]; [reloaded recordFailureForKey:key];
        [reloaded recordStableRecoveryForKey:key];
    }
    valid = valid && [reloaded delayForKey:key baseline:0.25] == 2.0;
    for (NSUInteger round = 0; round < 20; round++) {
        [reloaded recordFailureForKey:key]; [reloaded recordStableRecoveryForKey:key];
    }
    valid = valid && [reloaded delayForKey:key baseline:0.25] == 0.25;
    for (NSUInteger index = 0; index < 80; index++) {
        [reloaded recordFailureForKey:[NSString stringWithFormat:@"device-%lu", index]];
    }
    valid = valid && [[defaults dictionaryForKey:@"SpotRoute.recoveryLearning.v1"] count] <= 64;
    [reloaded reset];
    valid = valid && [defaults objectForKey:@"SpotRoute.recoveryLearning.v1"] == nil;
    [defaults setObject:@{@"broken": @"not a profile", @"bad": @{@"floor": @"invalid"},
        @"expired": @{@"floor": @1, @"recoveries": @8, @"failures": @9, @"updated": @1}}
                forKey:@"SpotRoute.recoveryLearning.v1"];
    SRRecoveryLearning *malformed = [[SRRecoveryLearning alloc] initWithDefaults:defaults];
    valid = valid && [malformed delayForKey:@"broken" baseline:0.25] == 0.25
        && [malformed delayForKey:@"expired" baseline:0.25] == 0.25;
    [defaults removePersistentDomainForName:suite];
    if (!valid && error != NULL) { *error = SRError(110, @"Recovery learning: confidence, persistence, bounds or reset failed."); }
    return valid;
}

static BOOL SREqualizerCurveSelfTest(NSError **error) {
    SREqualizerCurveView *curve = [[SREqualizerCurveView alloc] initWithFrame:NSMakeRect(0, 0, 300, 136)];
    curve.gains = @[@0, @0, @0, @0, @0, @0, @0, @0, @0, @0];
    curve.editable = YES;
    __block NSUInteger changedBand = NSNotFound;
    __block double changedGain = 99.0;
    curve.gainChangedHandler = ^(NSUInteger band, double gain) { changedBand = band; changedGain = gain; };
    [curve setGain:7.4 forBand:3];
    BOOL roundsOK = changedBand == 3 && changedGain == 7.0 && curve.gains[3].doubleValue == 7.0;
    [curve setGain:40.0 forBand:0];
    BOOL clampsOK = curve.gains[0].doubleValue == 12.0;
    NSPoint top = [curve pointForBand:0];
    NSPoint flat = [curve pointForBand:9];
    BOOL geometryOK = top.y > flat.y && top.x < flat.x && flat.x <= 300.0;
    changedBand = NSNotFound;
    [curve setGain:7.0 forBand:3];
    BOOL quietOK = changedBand == NSNotFound;
    if (!roundsOK || !clampsOK || !geometryOK || !quietOK) {
        if (error) *error = SRError(141, [NSString stringWithFormat:
            @"EQ curve editing failed: round=%d clamp=%d geometry=%d quiet=%d.",
            roundsOK, clampsOK, geometryOK, quietOK]);
        return NO;
    }
    return YES;
}

BOOL SRHardeningSelfTest(NSError **error) {
    BOOL bluetoothIdleOK = !SRBluetoothOutputShouldSuspend(NO, YES, YES, NO, 2)
        && !SRBluetoothOutputShouldSuspend(YES, NO, YES, NO, 2)
        && !SRBluetoothOutputShouldSuspend(YES, YES, NO, NO, 2)
        && !SRBluetoothOutputShouldSuspend(YES, YES, YES, YES, 2)
        && !SRBluetoothOutputShouldSuspend(YES, YES, YES, NO, 1.49)
        && SRBluetoothOutputShouldSuspend(YES, YES, YES, NO, 1.5)
        && !SRBluetoothOutputShouldResume(NO, YES, NO, YES)
        && !SRBluetoothOutputShouldResume(YES, NO, NO, YES)
        && !SRBluetoothOutputShouldResume(YES, YES, YES, YES)
        && !SRBluetoothOutputShouldResume(YES, YES, NO, NO)
        && SRBluetoothOutputShouldResume(YES, YES, NO, YES);
    if (!bluetoothIdleOK) {
        if (error) *error = SRError(116, @"Bluetooth idle release policy failed.");
        return NO;
    }
    NSDictionary *silentFlow = @{@"captured": @128, @"rendered": @128, @"inputPeak": @0};
    SRRouteActivitySnapshot *quiet = SRRouteActivityEvaluate(
        YES, YES, YES, NO, NO, 1.0f, silentFlow, 64, 64, 10.0, 11.49);
    SRRouteActivitySnapshot *suspend = SRRouteActivityEvaluate(
        YES, YES, YES, NO, NO, 1.0f, silentFlow, 64, 64, 10.0, 11.5);
    NSDictionary *audibleFlow = @{@"captured": @256, @"rendered": @256, @"inputPeak": @0.5};
    SRRouteActivitySnapshot *resume = SRRouteActivityEvaluate(
        YES, YES, NO, NO, NO, 1.0f, audibleFlow, 128, 128, 10.0, 12.0);
    BOOL routeActivityOK = quiet.outputAction == SRRouteOutputActionNone
        && suspend.outputAction == SRRouteOutputActionSuspend
        && resume.outputAction == SRRouteOutputActionResume
        && resume.quietSince == 0.0
        && [resume.title isEqualToString:@"Передача сигнала"];
    if (!routeActivityOK) {
        if (error) *error = SRError(117, @"Route activity evaluation failed.");
        return NO;
    }
    NSString *suite = @"ru.spotroute.tests.eq";
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults removePersistentDomainForName:suite];
    NSArray *flat = @[@0,@0,@0,@0,@0,@0,@0,@0,@0,@0];
    NSArray *boost = @[@3,@0,@0,@0,@0,@0,@0,@0,@0,@0];
    [SRDestinationEQStore saveInDefaults:defaults source:@"app:a" destination:@"usb" gains:boost bypassed:YES];
    [SRDestinationEQStore saveInDefaults:defaults source:@"app:a" destination:@"bt" gains:flat bypassed:NO];
    BOOL profilesOK = [[[SRDestinationEQStore profileInDefaults:defaults source:@"app:a" destination:@"usb"] objectForKey:@"gains"] isEqual:boost]
        && [[[SRDestinationEQStore profileInDefaults:defaults source:@"app:a" destination:@"bt"] objectForKey:@"gains"] isEqual:flat]
        && [SRDestinationEQStore profileInDefaults:defaults source:@"app:b" destination:@"usb"] == nil;
    [defaults setObject:@{@"bad": @{@"gains": @[@0], @"bypassed": @NO}} forKey:@"SpotRoute.destinationEQ.v1.app:a"];
    profilesOK = profilesOK && [SRDestinationEQStore profileInDefaults:defaults source:@"app:a" destination:@"bad"] == nil;
    [defaults removePersistentDomainForName:suite];
    if (!profilesOK) { if (error) *error = SRError(113, @"Destination EQ isolation/validation failed."); return NO; }
    return SRVolumeKeysSelfTest(error)
        && SRLCDControlsSelfTest(error)
        && SREqualizerCurveSelfTest(error)
        && SRProcessObjectIDOrderingSelfTest(error)
        && SRRoutingBufferSelfTest(error)
        && SROutputLimiterSelfTest(error)
        && SRClockCorrectionSelfTest(error)
        && SRStreamFeedSelfTest(error)
        && SRSourceProviderSelfTest(error)
        && SRProcessOwnershipSelfTest(error)
        && SRDeviceCapabilitySelfTest(error)
        && SRDeviceRegistrySelfTest(error)
        && SRRouteSessionSelfTest(error)
        && SRSystemSpectrumLifecycleSelfTest(error)
        && SRSpectrumTapStateSelfTest(error)
        && SRRouteHealthSelfTest(error)
        && SRRecoveryLearningSelfTest(error)
        && SRRouteStatusTextSelfTest(error)
        && SRPixelFontSelfTest(error)
        && SRRouteCoordinatorSelfTest(error)
        && SRSpectrumPipelineSelfTest(error);
}
