#import "AudioRouter.h"

#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
BOOL SRRoutingBufferSelfTest(NSError **error);
BOOL SROutputLimiterSelfTest(NSError **error);
BOOL SRClockCorrectionSelfTest(NSError **error);
BOOL SRStreamFeedSelfTest(NSError **error);

typedef NS_ENUM(NSUInteger, SRSpectrumTapAction) {
    SRSpectrumTapActionNone = 0,
    SRSpectrumTapActionInstall,
    SRSpectrumTapActionRemove,
};

SRSpectrumTapAction SRSpectrumTapActionForState(BOOL enabled,
                                                 BOOL graphReady,
                                                 BOOL installed);

typedef struct {
    __typeof__(&AudioHardwareCreateProcessTap) createProcessTap;
    __typeof__(&AudioDeviceStop) stopDevice;
    __typeof__(&AudioDeviceDestroyIOProcID) destroyIOProc;
    __typeof__(&AudioHardwareDestroyAggregateDevice) destroyAggregate;
    __typeof__(&AudioHardwareDestroyProcessTap) destroyProcessTap;
} SRSystemSpectrumOperations;

@interface SRSystemSpectrumMonitor (HardeningTests)

- (void)configureTestOperations:(const SRSystemSpectrumOperations *)operations
                          tapID:(AudioObjectID)tapID
                    aggregateID:(AudioObjectID)aggregateID
                       ioProcID:(AudioDeviceIOProcID)ioProcID;
- (BOOL)hasTapID:(AudioObjectID)tapID
     aggregateID:(AudioObjectID)aggregateID
        ioProcID:(AudioDeviceIOProcID)ioProcID;

@end
