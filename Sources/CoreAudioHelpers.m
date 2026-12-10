#import "CoreAudioHelpers.h"
#import "DeviceCapability.h"

#import <AppKit/AppKit.h>
#import <math.h>

NSString * const SRErrorDomain = @"ru.spotroute.audio";

/// Any SpotRoute build (stable or side-by-side preview) is never offered as a source:
/// one instance must not tap another.
static BOOL SRIsSpotRouteBundle(NSString *bundleID) {
    return [bundleID isEqualToString:@"ru.spotroute.app"]
        || [bundleID hasPrefix:@"ru.spotroute.app."];
}

static AudioObjectPropertyAddress SRAddress(AudioObjectPropertySelector selector,
                                            AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = {
        .mSelector = selector,
        .mScope = scope,
        .mElement = kAudioObjectPropertyElementMain,
    };
    return address;
}

NSError *SRError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:SRErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

NSString *SROStatusDescription(OSStatus status) {
    UInt32 bigEndian = CFSwapInt32HostToBig((UInt32)status);
    char text[5] = {0};
    memcpy(text, &bigEndian, 4);
    BOOL printable = YES;
    for (NSUInteger index = 0; index < 4; index++) {
        if (text[index] < 32 || text[index] > 126) {
            printable = NO;
            break;
        }
    }
    return printable
        ? [NSString stringWithFormat:@"'%s' (%d)", text, (int)status]
        : [NSString stringWithFormat:@"%d", (int)status];
}

NSString * _Nullable SRStringProperty(AudioObjectID objectID,
                                      AudioObjectPropertySelector selector,
                                      AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = SRAddress(selector, scope);
    if (!AudioObjectHasProperty(objectID, &address)) {
        return nil;
    }

    CFStringRef value = NULL;
    UInt32 size = sizeof(value);
    OSStatus status = AudioObjectGetPropertyData(objectID, &address, 0, NULL, &size, &value);
    if (status != noErr || value == NULL) {
        return nil;
    }
    return CFBridgingRelease(value);
}

static BOOL SRUInt32Property(AudioObjectID objectID,
                             AudioObjectPropertySelector selector,
                             AudioObjectPropertyScope scope,
                             UInt32 *value) {
    AudioObjectPropertyAddress address = SRAddress(selector, scope);
    UInt32 size = sizeof(*value);
    return AudioObjectHasProperty(objectID, &address)
        && AudioObjectGetPropertyData(objectID, &address, 0, NULL, &size, value) == noErr;
}

static NSArray<NSNumber *> *SRObjectIDArray(AudioObjectID objectID,
                                            AudioObjectPropertySelector selector,
                                            AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = SRAddress(selector, scope);
    UInt32 size = 0;
    if (!AudioObjectHasProperty(objectID, &address)
        || AudioObjectGetPropertyDataSize(objectID, &address, 0, NULL, &size) != noErr
        || size == 0) {
        return @[];
    }

    AudioObjectID *values = calloc(1, size);
    if (values == NULL) {
        return @[];
    }

    OSStatus status = AudioObjectGetPropertyData(objectID, &address, 0, NULL, &size, values);
    if (status != noErr) {
        free(values);
        return @[];
    }

    NSUInteger count = size / sizeof(AudioObjectID);
    NSMutableArray<NSNumber *> *result = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger index = 0; index < count; index++) {
        [result addObject:@(values[index])];
    }
    free(values);
    return result;
}

static UInt32 SROutputChannelCount(AudioDeviceID deviceID) {
    AudioObjectPropertyAddress address = SRAddress(kAudioDevicePropertyStreamConfiguration,
                                                   kAudioObjectPropertyScopeOutput);
    UInt32 size = 0;
    if (!AudioObjectHasProperty(deviceID, &address)
        || AudioObjectGetPropertyDataSize(deviceID, &address, 0, NULL, &size) != noErr
        || size < sizeof(AudioBufferList)) {
        return 0;
    }

    AudioBufferList *buffers = calloc(1, size);
    if (buffers == NULL) {
        return 0;
    }
    if (AudioObjectGetPropertyData(deviceID, &address, 0, NULL, &size, buffers) != noErr) {
        free(buffers);
        return 0;
    }

    UInt32 channels = 0;
    for (UInt32 index = 0; index < buffers->mNumberBuffers; index++) {
        channels += buffers->mBuffers[index].mNumberChannels;
    }
    free(buffers);
    return channels;
}

static BOOL SRHasOutputControl(AudioDeviceID deviceID,
                               AudioObjectPropertySelector selector,
                               UInt32 channels) {
    AudioObjectPropertyAddress address = SRAddress(selector,
                                                   kAudioObjectPropertyScopeOutput);
    if (AudioObjectHasProperty(deviceID, &address)) {
        return YES;
    }
    for (UInt32 channel = 1; channel <= channels; channel++) {
        address.mElement = channel;
        if (AudioObjectHasProperty(deviceID, &address)) {
            return YES;
        }
    }
    return NO;
}

static SRDeviceCapability *SRCapabilityForDevice(AudioDeviceID deviceID,
                                                  UInt32 transport,
                                                  UInt32 channels) {
    Float64 sampleRate = 0;
    AudioObjectPropertyAddress sampleRateAddress = SRAddress(
        kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal);
    UInt32 sampleRateSize = sizeof(sampleRate);
    if (!AudioObjectHasProperty(deviceID, &sampleRateAddress)
        || AudioObjectGetPropertyData(deviceID, &sampleRateAddress, 0, NULL,
                                      &sampleRateSize, &sampleRate) != noErr) {
        sampleRate = 0;
    }
    UInt32 latency = 0;
    UInt32 safetyOffset = 0;
    SRUInt32Property(deviceID, kAudioDevicePropertyLatency,
                     kAudioObjectPropertyScopeOutput, &latency);
    SRUInt32Property(deviceID, kAudioDevicePropertySafetyOffset,
                     kAudioObjectPropertyScopeOutput, &safetyOffset);
    return [[SRDeviceCapability alloc]
            initWithTransportType:transport
            outputChannels:channels
            nominalSampleRate:sampleRate
            latencyFrames:latency + safetyOffset
            supportsVolume:SRHasOutputControl(deviceID,
                                              kAudioDevicePropertyVolumeScalar,
                                              channels)
            supportsMute:SRHasOutputControl(deviceID,
                                            kAudioDevicePropertyMute,
                                            channels)];
}

@implementation SRDevice

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                              uid:(NSString *)uid
                             name:(NSString *)name
                    transportType:(UInt32)transportType
                   outputChannels:(UInt32)outputChannels {
    SRDeviceCapability *capability = [[SRDeviceCapability alloc]
                                      initWithTransportType:transportType
                                      outputChannels:outputChannels
                                      nominalSampleRate:0
                                      latencyFrames:0
                                      supportsVolume:NO
                                      supportsMute:NO];
    return [self initWithDeviceID:deviceID uid:uid name:name capability:capability];
}

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                              uid:(NSString *)uid
                             name:(NSString *)name
                       capability:(SRDeviceCapability *)capability {
    self = [super init];
    if (self) {
        _deviceID = deviceID;
        _uid = [uid copy];
        _name = [name copy];
        _capability = capability;
        _transportType = capability.transportType;
        _outputChannels = capability.outputChannels;
    }
    return self;
}

- (BOOL)isBluetooth {
    return self.transportType == kAudioDeviceTransportTypeBluetooth
        || self.transportType == kAudioDeviceTransportTypeBluetoothLE;
}

- (NSString *)displayName {
    NSString *kind = nil;
    switch (self.transportType) {
        case kAudioDeviceTransportTypeBluetooth:
        case kAudioDeviceTransportTypeBluetoothLE:
            kind = @"Bluetooth";
            break;
        case kAudioDeviceTransportTypeBuiltIn:
            kind = @"встроенное";
            break;
        case kAudioDeviceTransportTypeUSB:
            kind = @"USB";
            break;
        case kAudioDeviceTransportTypeAirPlay:
            kind = @"AirPlay";
            break;
        case kAudioDeviceTransportTypeHDMI:
        case kAudioDeviceTransportTypeDisplayPort:
            kind = @"дисплей";
            break;
        default:
            break;
    }
    return kind.length > 0
        ? [NSString stringWithFormat:@"%@ — %@", self.name, kind]
        : self.name;
}

@end

@implementation SRAudioProcess

static NSArray<NSNumber *> *SRNormalizedObjectIDs(NSArray<NSNumber *> *objectIDs) {
    return [objectIDs sortedArrayUsingComparator:^NSComparisonResult(NSNumber *left,
                                                                      NSNumber *right) {
        return [left compare:right];
    }];
}

- (instancetype)initWithObjectIDs:(NSArray<NSNumber *> *)objectIDs
                         processID:(pid_t)processID
                  bundleIdentifier:(NSString *)bundleIdentifier
                              name:(NSString *)name
                              icon:(NSImage *)icon {
    self = [super init];
    if (self) {
        _objectIDs = SRNormalizedObjectIDs(objectIDs);
        _processID = processID;
        _bundleIdentifier = [bundleIdentifier copy];
        _sourceIdentifier = [[@"app:" stringByAppendingString:bundleIdentifier] copy];
        _name = [name copy];
        _icon = icon;
    }
    return self;
}

- (instancetype)initWithObjectIDs:(NSArray<NSNumber *> *)objectIDs
                         processID:(pid_t)processID
                  sourceIdentifier:(NSString *)sourceIdentifier
            parentSourceIdentifier:(NSString *)parentSourceIdentifier
                  bundleIdentifier:(NSString *)bundleIdentifier
                              name:(NSString *)name
                              icon:(NSImage *)icon {
    self = [super init];
    if (self) {
        _objectIDs = SRNormalizedObjectIDs(objectIDs);
        _processID = processID;
        _bundleIdentifier = [bundleIdentifier copy];
        _sourceIdentifier = [sourceIdentifier copy];
        _parentSourceIdentifier = [parentSourceIdentifier copy];
        _name = [name copy];
        _icon = icon;
    }
    return self;
}

- (instancetype)initWithStream:(id<SRStreamSource>)stream
              sourceIdentifier:(NSString *)sourceIdentifier
        parentSourceIdentifier:(NSString *)parentSourceIdentifier
              bundleIdentifier:(NSString *)bundleIdentifier
                          name:(NSString *)name
                          icon:(NSImage *)icon {
    self = [super init];
    if (self) {
        _objectIDs = @[];
        _processID = 0;
        _bundleIdentifier = [bundleIdentifier copy];
        _sourceIdentifier = [sourceIdentifier copy];
        _parentSourceIdentifier = [parentSourceIdentifier copy];
        _name = [name copy];
        _icon = icon;
        _stream = stream;
    }
    return self;
}

@end

NSArray<SRDevice *> *SROutputDevices(void) {
    NSArray<NSNumber *> *deviceIDs = SRObjectIDArray(kAudioObjectSystemObject,
                                                     kAudioHardwarePropertyDevices,
                                                     kAudioObjectPropertyScopeGlobal);
    NSMutableArray<SRDevice *> *devices = [NSMutableArray array];
    for (NSNumber *number in deviceIDs) {
        AudioDeviceID deviceID = number.unsignedIntValue;
        UInt32 channels = SROutputChannelCount(deviceID);
        if (channels == 0) {
            continue;
        }

        NSString *uid = SRStringProperty(deviceID,
                                         kAudioDevicePropertyDeviceUID,
                                         kAudioObjectPropertyScopeGlobal);
        NSString *name = SRStringProperty(deviceID,
                                          kAudioObjectPropertyName,
                                          kAudioObjectPropertyScopeGlobal);
        UInt32 transport = kAudioDeviceTransportTypeUnknown;
        SRUInt32Property(deviceID,
                         kAudioDevicePropertyTransportType,
                         kAudioObjectPropertyScopeGlobal,
                         &transport);
        if (uid.length == 0 || name.length == 0) {
            continue;
        }
        // Private aggregates that taps create inside this process (the system analyzer's
        // CADefaultDeviceAggregate-<pid>, our own ru.spotroute.* devices) are plumbing,
        // not outputs: listing them churned the inventory every time the analyzer toggled.
        if ([uid hasPrefix:@"CADefaultDeviceAggregate"] || [uid hasPrefix:@"ru.spotroute."]) {
            continue;
        }
        SRDeviceCapability *capability = SRCapabilityForDevice(deviceID,
                                                               transport,
                                                               channels);
        [devices addObject:[[SRDevice alloc] initWithDeviceID:deviceID
                                                         uid:uid
                                                        name:name
                                                  capability:capability]];
    }

    [devices sortUsingComparator:^NSComparisonResult(SRDevice *left, SRDevice *right) {
        if (left.isBluetooth != right.isBluetooth) {
            return left.isBluetooth ? NSOrderedAscending : NSOrderedDescending;
        }
        return [left.name localizedCaseInsensitiveCompare:right.name];
    }];
    return devices;
}


NSString *SRCanonicalBundleIdentifierForAudioProcess(
    NSString *audioBundleIdentifier,
    NSString *runningBundleIdentifier,
    BOOL runningApplicationIsRegular,
    NSArray<NSString *> *regularBundleIdentifiers) {
    if (runningApplicationIsRegular && runningBundleIdentifier.length > 0) {
        return runningBundleIdentifier;
    }
    NSString *bestMatch = nil;
    for (NSString *candidate in regularBundleIdentifiers) {
        if (candidate.length == 0) {
            continue;
        }
        NSString *helperPrefix = [candidate stringByAppendingString:@"."];
        if (([audioBundleIdentifier isEqualToString:candidate]
             || [audioBundleIdentifier hasPrefix:helperPrefix])
            && candidate.length > bestMatch.length) {
            bestMatch = candidate;
        }
    }
    return bestMatch;
}

NSArray<SRAudioProcess *> *SRAudioProcesses(void) {
    NSArray<NSNumber *> *processIDs = SRObjectIDArray(kAudioObjectSystemObject,
                                                      kAudioHardwarePropertyProcessObjectList,
                                                      kAudioObjectPropertyScopeGlobal);
    NSMutableArray<NSRunningApplication *> *regularApplications = [NSMutableArray array];
    for (NSRunningApplication *application in NSWorkspace.sharedWorkspace.runningApplications) {
        if (application.activationPolicy == NSApplicationActivationPolicyRegular
            && application.bundleIdentifier.length > 0
            && !SRIsSpotRouteBundle(application.bundleIdentifier)) {
            [regularApplications addObject:application];
        }
    }
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *objectsByBundle =
        [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSRunningApplication *> *applicationByBundle =
        [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSRunningApplication *> *regularApplicationByBundle =
        [NSMutableDictionary dictionary];
    for (NSRunningApplication *application in regularApplications) {
        regularApplicationByBundle[application.bundleIdentifier] = application;
    }
    NSArray<NSString *> *regularBundleIdentifiers = regularApplicationByBundle.allKeys;

    for (NSNumber *number in processIDs) {
        AudioObjectID objectID = number.unsignedIntValue;
        NSString *bundleID = SRStringProperty(objectID,
                                              kAudioProcessPropertyBundleID,
                                              kAudioObjectPropertyScopeGlobal);
        if (bundleID.length == 0 || SRIsSpotRouteBundle(bundleID)) {
            continue;
        }
        UInt32 processID = 0;
        if (!SRUInt32Property(objectID,
                              kAudioProcessPropertyPID,
                              kAudioObjectPropertyScopeGlobal,
                              &processID)
            || processID == 0) {
            continue;
        }
        NSRunningApplication *sourceApplication =
            [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)processID];
        BOOL sourceIsRegular = sourceApplication != nil
            && sourceApplication.activationPolicy == NSApplicationActivationPolicyRegular;
        NSString *canonicalBundleID = SRCanonicalBundleIdentifierForAudioProcess(
            bundleID,
            sourceApplication.bundleIdentifier,
            sourceIsRegular,
            regularBundleIdentifiers);
        if (canonicalBundleID.length == 0) {
            continue;
        }
        NSRunningApplication *canonicalApplication = sourceIsRegular
            ? sourceApplication
            : regularApplicationByBundle[canonicalBundleID];
        NSMutableArray<NSNumber *> *objects = objectsByBundle[canonicalBundleID];
        if (objects == nil) {
            objects = [NSMutableArray array];
            objectsByBundle[canonicalBundleID] = objects;
            applicationByBundle[canonicalBundleID] = canonicalApplication;
        }
        [objects addObject:number];
    }

    NSMutableArray<SRAudioProcess *> *result = [NSMutableArray array];
    [objectsByBundle enumerateKeysAndObjectsUsingBlock:^(NSString *bundleID,
                                                         NSMutableArray<NSNumber *> *objectIDs,
                                                         BOOL *stop) {
        (void)stop;
        NSRunningApplication *application = applicationByBundle[bundleID];
        pid_t processID = application.processIdentifier;
        NSString *name = application.localizedName;
        NSImage *icon = application.icon;
        if (name.length == 0 || icon == nil) {
            NSURL *applicationURL = [[NSWorkspace sharedWorkspace]
                                     URLForApplicationWithBundleIdentifier:bundleID];
            if (name.length == 0) {
                name = applicationURL.URLByDeletingPathExtension.lastPathComponent;
            }
            if (icon == nil && applicationURL != nil) {
                icon = [[NSWorkspace sharedWorkspace] iconForFile:applicationURL.path];
            }
        }
        if (name.length == 0) {
            name = bundleID;
        }
        if (icon == nil) {
            icon = [NSImage imageWithSystemSymbolName:@"app.fill"
                            accessibilityDescription:name];
        }
        [result addObject:[[SRAudioProcess alloc] initWithObjectIDs:objectIDs
                                                          processID:processID
                                                   bundleIdentifier:bundleID
                                                               name:name
                                                               icon:icon]];
    }];

    [result sortUsingComparator:^NSComparisonResult(SRAudioProcess *left,
                                                     SRAudioProcess *right) {
        return [left.name localizedCaseInsensitiveCompare:right.name];
    }];
    return result;
}

static AudioDeviceID SRDefaultDevice(AudioObjectPropertySelector selector) {
    AudioDeviceID deviceID = kAudioObjectUnknown;
    AudioObjectPropertyAddress address = SRAddress(selector,
                                                   kAudioObjectPropertyScopeGlobal);
    UInt32 size = sizeof(deviceID);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject,
                                   &address,
                                   0,
                                   NULL,
                                   &size,
                                   &deviceID) != noErr) {
        return kAudioObjectUnknown;
    }
    return deviceID;
}

AudioDeviceID SRDefaultOutputDevice(void) {
    return SRDefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
}

AudioDeviceID SRDefaultSystemOutputDevice(void) {
    return SRDefaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice);
}

NSString * _Nullable SRDeviceName(AudioDeviceID deviceID) {
    if (deviceID == kAudioObjectUnknown) {
        return nil;
    }
    return SRStringProperty(deviceID,
                            kAudioObjectPropertyName,
                            kAudioObjectPropertyScopeGlobal);
}

static BOOL SRSetDefaultDevice(AudioObjectPropertySelector selector,
                               AudioDeviceID deviceID,
                               NSString *kind,
                               NSError **error) {
    AudioObjectPropertyAddress address = SRAddress(selector,
                                                   kAudioObjectPropertyScopeGlobal);
    UInt32 size = sizeof(deviceID);
    OSStatus status = AudioObjectSetPropertyData(kAudioObjectSystemObject,
                                                  &address,
                                                  0,
                                                  NULL,
                                                  size,
                                                  &deviceID);
    if (status != noErr && error != NULL) {
        *error = SRError(status,
                         [NSString stringWithFormat:@"Не удалось изменить %@ аудиовыход: %@.",
                          kind,
                          SROStatusDescription(status)]);
    }
    return status == noErr;
}

BOOL SRSetDefaultOutputDevice(AudioDeviceID deviceID, NSError **error) {
    return SRSetDefaultDevice(kAudioHardwarePropertyDefaultOutputDevice,
                              deviceID,
                              @"основной",
                              error);
}

BOOL SRSetDefaultSystemOutputDevice(AudioDeviceID deviceID, NSError **error) {
    return SRSetDefaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice,
                              deviceID,
                              @"системный",
                              error);
}

static BOOL SRGetOutputControl(AudioDeviceID deviceID,
                               AudioObjectPropertySelector selector,
                               void *value,
                               UInt32 valueSize,
                               NSError **error) {
    AudioObjectPropertyAddress mainAddress = SRAddress(selector,
                                                       kAudioObjectPropertyScopeOutput);
    if (AudioObjectHasProperty(deviceID, &mainAddress)
        && AudioObjectGetPropertyData(deviceID,
                                      &mainAddress,
                                      0,
                                      NULL,
                                      &valueSize,
                                      value) == noErr) {
        return YES;
    }

    UInt32 channels = SROutputChannelCount(deviceID);
    if (selector == kAudioDevicePropertyVolumeScalar) {
        Float32 total = 0;
        UInt32 found = 0;
        for (UInt32 channel = 1; channel <= channels; channel++) {
            AudioObjectPropertyAddress address = mainAddress;
            address.mElement = channel;
            Float32 channelValue = 0;
            UInt32 size = sizeof(channelValue);
            if (AudioObjectHasProperty(deviceID, &address)
                && AudioObjectGetPropertyData(deviceID,
                                              &address,
                                              0,
                                              NULL,
                                              &size,
                                              &channelValue) == noErr) {
                total += channelValue;
                found++;
            }
        }
        if (found > 0) {
            *(Float32 *)value = total / found;
            return YES;
        }
    } else if (selector == kAudioDevicePropertyMute) {
        UInt32 combined = 0;
        BOOL found = NO;
        for (UInt32 channel = 1; channel <= channels; channel++) {
            AudioObjectPropertyAddress address = mainAddress;
            address.mElement = channel;
            UInt32 channelValue = 0;
            UInt32 size = sizeof(channelValue);
            if (AudioObjectHasProperty(deviceID, &address)
                && AudioObjectGetPropertyData(deviceID,
                                              &address,
                                              0,
                                              NULL,
                                              &size,
                                              &channelValue) == noErr) {
                combined |= channelValue;
                found = YES;
            }
        }
        if (found) {
            *(UInt32 *)value = combined;
            return YES;
        }
    }

    if (error != NULL) {
        *error = SRError(15, @"Устройство не поддерживает этот регулятор.");
    }
    return NO;
}

static BOOL SRSetOutputControl(AudioDeviceID deviceID,
                               AudioObjectPropertySelector selector,
                               const void *value,
                               UInt32 valueSize,
                               NSError **error) {
    AudioObjectPropertyAddress mainAddress = SRAddress(selector,
                                                       kAudioObjectPropertyScopeOutput);
    Boolean settable = false;
    if (AudioObjectHasProperty(deviceID, &mainAddress)
        && AudioObjectIsPropertySettable(deviceID, &mainAddress, &settable) == noErr
        && settable
        && AudioObjectSetPropertyData(deviceID,
                                      &mainAddress,
                                      0,
                                      NULL,
                                      valueSize,
                                      value) == noErr) {
        return YES;
    }

    UInt32 channels = SROutputChannelCount(deviceID);
    BOOL changed = NO;
    for (UInt32 channel = 1; channel <= channels; channel++) {
        AudioObjectPropertyAddress address = mainAddress;
        address.mElement = channel;
        settable = false;
        if (AudioObjectHasProperty(deviceID, &address)
            && AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr
            && settable
            && AudioObjectSetPropertyData(deviceID,
                                          &address,
                                          0,
                                          NULL,
                                          valueSize,
                                          value) == noErr) {
            changed = YES;
        }
    }
    if (!changed && error != NULL) {
        *error = SRError(16, @"Устройство не позволяет изменить этот регулятор.");
    }
    return changed;
}

BOOL SRGetOutputDeviceVolume(AudioDeviceID deviceID, Float32 *volume, NSError **error) {
    if (volume == NULL) {
        if (error != NULL) {
            *error = SRError(17, @"Не передан указатель громкости.");
        }
        return NO;
    }
    UInt32 size = sizeof(*volume);
    return SRGetOutputControl(deviceID,
                              kAudioDevicePropertyVolumeScalar,
                              volume,
                              size,
                              error);
}

BOOL SRSetOutputDeviceVolume(AudioDeviceID deviceID, Float32 volume, NSError **error) {
    Float32 clamped = fmaxf(0.0f, fminf(1.0f, volume));
    return SRSetOutputControl(deviceID,
                              kAudioDevicePropertyVolumeScalar,
                              &clamped,
                              sizeof(clamped),
                              error);
}

BOOL SRGetOutputDeviceMuted(AudioDeviceID deviceID, BOOL *muted, NSError **error) {
    if (muted == NULL) {
        if (error != NULL) {
            *error = SRError(18, @"Не передан указатель mute.");
        }
        return NO;
    }
    UInt32 value = 0;
    BOOL succeeded = SRGetOutputControl(deviceID,
                                        kAudioDevicePropertyMute,
                                        &value,
                                        sizeof(value),
                                        error);
    if (succeeded) {
        *muted = value != 0;
    }
    return succeeded;
}

BOOL SRSetOutputDeviceMuted(AudioDeviceID deviceID, BOOL muted, NSError **error) {
    UInt32 value = muted ? 1 : 0;
    return SRSetOutputControl(deviceID,
                              kAudioDevicePropertyMute,
                              &value,
                              sizeof(value),
                              error);
}

BOOL SRSetDefaultOutputToBuiltIn(NSString * _Nullable * _Nullable deviceName,
                                 AudioDeviceID * _Nullable builtInDeviceID,
                                 NSError * _Nullable * _Nullable error) {
    SRDevice *builtIn = nil;
    for (SRDevice *device in SROutputDevices()) {
        if (device.transportType == kAudioDeviceTransportTypeBuiltIn) {
            builtIn = device;
            break;
        }
    }
    if (builtIn == nil) {
        if (error != NULL) {
            *error = SRError(10, @"Встроенные динамики Mac не найдены.");
        }
        return NO;
    }

    AudioDeviceID previousOutput = SRDefaultOutputDevice();
    AudioDeviceID previousSystemOutput = SRDefaultSystemOutputDevice();
    if (previousOutput == kAudioObjectUnknown
        || previousSystemOutput == kAudioObjectUnknown) {
        if (error != NULL) {
            *error = SRError(14,
                             @"macOS не сообщила текущий системный выход; безопасное переключение отменено.");
        }
        return NO;
    }
    if (!SRSetDefaultOutputDevice(builtIn.deviceID, error)) {
        return NO;
    }
    NSError *systemError = nil;
    if (!SRSetDefaultSystemOutputDevice(builtIn.deviceID, &systemError)) {
        NSError *rollbackError = nil;
        BOOL rollbackSucceeded = SRSetDefaultOutputDevice(previousOutput, &rollbackError);
        if (error != NULL) {
            if (rollbackSucceeded) {
                *error = systemError;
            } else {
                *error = SRError(systemError.code,
                                 [NSString stringWithFormat:@"%@ Ошибка отката: %@",
                                  systemError.localizedDescription,
                                  rollbackError.localizedDescription]);
            }
        }
        return NO;
    }
    if (deviceName != NULL) {
        *deviceName = builtIn.name;
    }
    if (builtInDeviceID != NULL) {
        *builtInDeviceID = builtIn.deviceID;
    }
    return YES;
}

BOOL SRFirstStreamFormat(AudioDeviceID deviceID,
                         AudioObjectPropertyScope scope,
                         AudioStreamBasicDescription *format,
                         NSError * _Nullable * _Nullable error) {
    NSArray<NSNumber *> *streamIDs = SRObjectIDArray(deviceID,
                                                     kAudioDevicePropertyStreams,
                                                     scope);
    if (streamIDs.count == 0) {
        if (error != NULL) {
            NSString *side = scope == kAudioObjectPropertyScopeInput ? @"входной" : @"выходной";
            *error = SRError(11, [NSString stringWithFormat:@"У устройства отсутствует %@ поток.", side]);
        }
        return NO;
    }

    AudioObjectID streamID = streamIDs.firstObject.unsignedIntValue;
    AudioObjectPropertyAddress address = SRAddress(kAudioStreamPropertyVirtualFormat,
                                                   kAudioObjectPropertyScopeGlobal);
    UInt32 size = sizeof(*format);
    OSStatus status = AudioObjectGetPropertyData(streamID,
                                                  &address,
                                                  0,
                                                  NULL,
                                                  &size,
                                                  format);
    if (status != noErr) {
        if (error != NULL) {
            *error = SRError(status,
                             [NSString stringWithFormat:@"Не удалось прочитать формат потока: %@.",
                              SROStatusDescription(status)]);
        }
        return NO;
    }
    return YES;
}

NSString *SRFormatDescription(AudioStreamBasicDescription format) {
    NSString *layout = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved)
        ? @"non-interleaved"
        : @"interleaved";
    NSString *sample = (format.mFormatFlags & kAudioFormatFlagIsFloat)
        ? @"float"
        : @"integer";
    return [NSString stringWithFormat:@"%.0f Hz, %u ch, %@ %u-bit, %@",
            format.mSampleRate,
            (unsigned)format.mChannelsPerFrame,
            sample,
            (unsigned)format.mBitsPerChannel,
            layout];
}
