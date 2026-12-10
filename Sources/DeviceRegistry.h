#import <Foundation/Foundation.h>

#import "CoreAudioHelpers.h"
#import "SourceProvider.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, SRInventoryChangeKind) {
    SRInventoryChangeNone = 0,
    SRInventoryChangeDevices = 1 << 0,
    SRInventoryChangeProcesses = 1 << 1,
    SRInventoryChangeDefaults = 1 << 2,
    SRInventoryChangeAll = SRInventoryChangeDevices | SRInventoryChangeProcesses
        | SRInventoryChangeDefaults,
};

typedef void (^SRDeviceRegistryChangeHandler)(NSArray<SRDevice *> *devices,
                                               NSArray<SRAudioProcess *> *processes,
                                               SRInventoryChangeKind changes);

@interface SRDeviceRegistry : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isFullyEventDriven) BOOL fullyEventDriven;

- (instancetype)initWithChangeHandler:(SRDeviceRegistryChangeHandler)changeHandler;
- (instancetype)initWithSourceProvider:(id<SRSourceProvider>)sourceProvider
                        changeHandler:(SRDeviceRegistryChangeHandler)changeHandler;
- (NSArray<SRAudioProcess *> *)discoverSources;
- (void)start;
- (void)stop;
- (void)refreshNow;
- (void)refreshProcessesNow;

@end

FOUNDATION_EXPORT SRInventoryChangeKind
SRInventoryChangeKindForSelector(AudioObjectPropertySelector selector);

NS_ASSUME_NONNULL_END
