#import "DeviceRegistry.h"
#import "DeviceRegistryTesting.h"

static const NSTimeInterval SRRegistryCoalescingDelay = 0.05;

@interface SRDeviceRegistry ()
@property (nonatomic, copy) SRDeviceProvider devicesProvider;
@property (nonatomic, copy) SRAudioProcessProvider processesProvider;
@property (nonatomic, copy) SRDeviceRegistryChangeHandler changeHandler;
@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, readwrite, getter=isFullyEventDriven) BOOL fullyEventDriven;
@property (nonatomic) SRInventoryChangeKind pendingChanges;
@property (nonatomic) NSUInteger refreshGeneration;
@property (nonatomic, copy) AudioObjectPropertyListenerBlock listenerBlock;
@property (nonatomic, copy) NSArray<NSValue *> *registeredAddresses;
@property (nonatomic, copy) NSArray<SRDevice *> *latestDevices;
@property (nonatomic, copy) NSArray<SRAudioProcess *> *latestProcesses;
@end

@implementation SRDeviceRegistry

- (instancetype)initWithChangeHandler:(SRDeviceRegistryChangeHandler)changeHandler {
    return [self initWithSourceProvider:[SRApplicationSourceProvider new]
                         changeHandler:changeHandler];
}

- (instancetype)initWithSourceProvider:(id<SRSourceProvider>)sourceProvider
                        changeHandler:(SRDeviceRegistryChangeHandler)changeHandler {
    return [self initWithDevicesProvider:^NSArray<SRDevice *> *{
        return SROutputDevices();
    } processesProvider:^NSArray<SRAudioProcess *> *{
        return [sourceProvider sources];
    } changeHandler:changeHandler];
}

- (NSArray<SRAudioProcess *> *)discoverSources {
    return [self.processesProvider() copy];
}

- (instancetype)initWithDevicesProvider:(SRDeviceProvider)devicesProvider
                       processesProvider:(SRAudioProcessProvider)processesProvider
                           changeHandler:(SRDeviceRegistryChangeHandler)changeHandler {
    self = [super init];
    if (self) {
        _devicesProvider = [devicesProvider copy];
        _processesProvider = [processesProvider copy];
        _changeHandler = [changeHandler copy];
        _registeredAddresses = @[];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)start {
    if (self.isRunning) {
        return;
    }
    self.running = YES;
    self.refreshGeneration += 1;
    __weak SRDeviceRegistry *weakSelf = self;
    self.listenerBlock = ^(UInt32 addressCount,
                           const AudioObjectPropertyAddress *addresses) {
        SRInventoryChangeKind changes = SRInventoryChangeNone;
        for (UInt32 index = 0; index < addressCount; index++) {
            changes |= SRInventoryChangeKindForSelector(addresses[index].mSelector);
        }
        [weakSelf scheduleRefresh:changes == SRInventoryChangeNone
                                     ? SRInventoryChangeAll
                                     : changes];
    };

    AudioObjectPropertyAddress addresses[] = {
        {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal,
         kAudioObjectPropertyElementMain},
        {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal,
         kAudioObjectPropertyElementMain},
        {kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal,
         kAudioObjectPropertyElementMain},
        {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal,
         kAudioObjectPropertyElementMain},
    };
    NSMutableArray<NSValue *> *registered = [NSMutableArray array];
    for (NSUInteger index = 0; index < sizeof(addresses) / sizeof(addresses[0]); index++) {
        AudioObjectPropertyAddress address = addresses[index];
        OSStatus status = AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,
                                                               &address,
                                                               dispatch_get_main_queue(),
                                                               self.listenerBlock);
        if (status == noErr) {
            [registered addObject:[NSValue valueWithBytes:&address
                                                  objCType:@encode(AudioObjectPropertyAddress)]];
        }
    }
    self.registeredAddresses = registered;
    self.fullyEventDriven = registered.count == sizeof(addresses) / sizeof(addresses[0]);
    [self refreshNow];
}

- (void)startWithoutListenersForTesting {
    if (self.isRunning) {
        return;
    }
    self.running = YES;
    self.fullyEventDriven = YES;
    self.refreshGeneration += 1;
}

- (void)stop {
    if (!self.isRunning && self.registeredAddresses.count == 0) {
        return;
    }
    self.running = NO;
    self.fullyEventDriven = NO;
    self.pendingChanges = SRInventoryChangeNone;
    self.refreshGeneration += 1;
    for (NSValue *value in self.registeredAddresses) {
        AudioObjectPropertyAddress address = {0};
        [value getValue:&address size:sizeof(address)];
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject,
                                                &address,
                                                dispatch_get_main_queue(),
                                                self.listenerBlock);
    }
    self.registeredAddresses = @[];
    self.listenerBlock = nil;
    self.latestDevices = nil;
    self.latestProcesses = nil;
}

- (void)refreshNow {
    if (!self.isRunning) {
        return;
    }
    self.pendingChanges = SRInventoryChangeNone;
    self.refreshGeneration += 1;
    [self deliverChanges:SRInventoryChangeAll];
}

- (void)refreshProcessesNow {
    if (!self.isRunning) {
        return;
    }
    SRInventoryChangeKind changes = self.pendingChanges | SRInventoryChangeProcesses;
    if (self.pendingChanges != SRInventoryChangeNone) {
        self.pendingChanges = SRInventoryChangeNone;
        self.refreshGeneration += 1;
    }
    [self deliverChanges:changes];
}

- (void)scheduleRefresh:(SRInventoryChangeKind)changes {
    if (!self.isRunning || changes == SRInventoryChangeNone) {
        return;
    }
    self.pendingChanges |= changes;
    NSUInteger generation = ++self.refreshGeneration;
    __weak SRDeviceRegistry *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(SRRegistryCoalescingDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SRDeviceRegistry *strongSelf = weakSelf;
        if (strongSelf == nil || !strongSelf.isRunning
            || strongSelf.refreshGeneration != generation) {
            return;
        }
        SRInventoryChangeKind pending = strongSelf.pendingChanges;
        strongSelf.pendingChanges = SRInventoryChangeNone;
        [strongSelf deliverChanges:pending];
    });
}

- (void)deliverChanges:(SRInventoryChangeKind)changes {
    if (!self.isRunning || changes == SRInventoryChangeNone || self.changeHandler == nil) {
        return;
    }
    BOOL needsDevices = self.latestDevices == nil
        || (changes & (SRInventoryChangeDevices | SRInventoryChangeDefaults)) != 0;
    BOOL needsProcesses = self.latestProcesses == nil
        || (changes & SRInventoryChangeProcesses) != 0;
    if (needsDevices) {
        self.latestDevices = self.devicesProvider();
    }
    if (needsProcesses) {
        self.latestProcesses = [self discoverSources];
    }
    self.changeHandler(self.latestDevices ?: @[], self.latestProcesses ?: @[], changes);
}

- (void)simulateChangeForTesting:(SRInventoryChangeKind)changes {
    [self scheduleRefresh:changes];
}

- (void)flushPendingChangeForTesting {
    if (!self.isRunning || self.pendingChanges == SRInventoryChangeNone) {
        return;
    }
    SRInventoryChangeKind changes = self.pendingChanges;
    self.pendingChanges = SRInventoryChangeNone;
    self.refreshGeneration += 1;
    [self deliverChanges:changes];
}

@end

SRInventoryChangeKind SRInventoryChangeKindForSelector(AudioObjectPropertySelector selector) {
    switch (selector) {
        case kAudioHardwarePropertyDevices:
            return SRInventoryChangeDevices;
        case kAudioHardwarePropertyProcessObjectList:
            return SRInventoryChangeProcesses;
        case kAudioHardwarePropertyDefaultOutputDevice:
        case kAudioHardwarePropertyDefaultSystemOutputDevice:
            return SRInventoryChangeDefaults;
        default:
            return SRInventoryChangeNone;
    }
}
