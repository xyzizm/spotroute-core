#import "DeviceRegistry.h"

NS_ASSUME_NONNULL_BEGIN

typedef NSArray<SRDevice *> * _Nonnull (^SRDeviceProvider)(void);
typedef NSArray<SRAudioProcess *> * _Nonnull (^SRAudioProcessProvider)(void);

@interface SRDeviceRegistry (Testing)
- (instancetype)initWithDevicesProvider:(SRDeviceProvider)devicesProvider
                       processesProvider:(SRAudioProcessProvider)processesProvider
                           changeHandler:(SRDeviceRegistryChangeHandler)changeHandler;
- (void)startWithoutListenersForTesting;
- (void)simulateChangeForTesting:(SRInventoryChangeKind)changes;
- (void)flushPendingChangeForTesting;
@end

NS_ASSUME_NONNULL_END
